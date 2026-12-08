import Foundation
import Network

final class HostFilterProxy: @unchecked Sendable {
    private(set) var port: UInt16 = 0
    private let listener: NWListener
    private let patterns: [String]
    private let resolve: (String) -> String
    private let queue = DispatchQueue(label: "dev.slashlight.host-filter-proxy")

    struct StartError: LocalizedError {
        var errorDescription: String? { "The network filter for this extension couldn't start" }
    }

    convenience init(hosts: [String]) throws {
        try self.init(hosts: hosts, resolve: { $0 })
    }

    init(hosts: [String], resolve: @escaping (String) -> String) throws {
        patterns = hosts.map { $0.lowercased() }
        self.resolve = resolve
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        var failed = false
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed, .cancelled:
                failed = true
                ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] client in self?.accept(client) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 2) == .success, !failed, let port = listener.port?.rawValue, port != 0 else {
            listener.cancel()
            throw StartError()
        }
        listener.stateUpdateHandler = nil
        self.port = port
    }

    func stop() { listener.cancel() }

    static func allows(_ host: String, _ patterns: [String]) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return false }
        return patterns.contains { raw in
            let p = raw.lowercased()
            if p.hasPrefix("*.") { return h.hasSuffix("." + p.dropFirst(2)) }
            return h == p
        }
    }

    private static let headEnd = Data("\r\n\r\n".utf8)
    private static let maxHead = 16 * 1024

    private func accept(_ client: NWConnection) {
        client.start(queue: queue)
        readHead(client, Data())
    }

    private func readHead(_ client: NWConnection, _ soFar: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self else { return client.cancel() }
            var buffer = soFar
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Self.headEnd) {
                self.route(client, buffer: buffer, headLength: end.upperBound - buffer.startIndex)
            } else if done || error != nil || buffer.count > Self.maxHead {
                self.reject(client)
            } else {
                self.readHead(client, buffer)
            }
        }
    }

    private func route(_ client: NWConnection, buffer: Data, headLength: Int) {
        let head = String(decoding: buffer.prefix(headLength), as: UTF8.self)
        let parts = (head.components(separatedBy: "\r\n").first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return reject(client) }
        if parts[0] == "CONNECT" {
            guard let (host, port) = Self.authority(String(parts[1])) else { return reject(client) }
            tunnel(client, host: host, port: port, replyEstablished: true, forward: buffer.dropFirst(headLength))
        } else if let url = URLComponents(string: String(parts[1])), url.scheme?.lowercased() == "http", let host = url.host, !host.isEmpty {
            let port = url.port ?? 80
            guard (1...65535).contains(port) else { return reject(client) }
            tunnel(client, host: host, port: UInt16(port), replyEstablished: false, forward: buffer)
        } else {
            reject(client)
        }
    }

    static func authority(_ text: String) -> (String, UInt16)? {
        guard let colon = text.lastIndex(of: ":") else { return nil }
        var host = String(text[..<colon])
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        guard !host.isEmpty, let port = UInt16(text[text.index(after: colon)...]), port != 0 else { return nil }
        return (host, port)
    }

    private func tunnel(_ client: NWConnection, host: String, port: UInt16, replyEstablished: Bool, forward: Data) {
        guard Self.allows(host, patterns), let nwPort = NWEndpoint.Port(rawValue: port) else { return reject(client) }
        let upstream = NWConnection(host: NWEndpoint.Host(resolve(host)), port: nwPort, using: .tcp)
        var settled = false
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self, !settled else { return }
            switch state {
            case .ready:
                settled = true
                if replyEstablished {
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                if !forward.isEmpty { upstream.send(content: forward, completion: .contentProcessed { _ in }) }
                self.pipe(client, to: upstream)
                self.pipe(upstream, to: client)
            case .failed, .waiting, .cancelled:
                settled = true
                upstream.cancel()
                self.respond(client, "502 Bad Gateway")
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private func pipe(_ from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            if let data, !data.isEmpty { to.send(content: data, completion: .contentProcessed { _ in }) }
            if done || error != nil {
                to.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    from.cancel()
                    to.cancel()
                })
            } else {
                self?.pipe(from, to: to)
            }
        }
    }

    private func reject(_ client: NWConnection) { respond(client, "403 Forbidden") }

    private func respond(_ client: NWConnection, _ status: String) {
        let reply = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        client.send(content: Data(reply.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            client.cancel()
        })
    }
}
