import Foundation
import Network

final class HostFilterProxy: @unchecked Sendable {
    private(set) var port: UInt16 = 0
    private let listener: NWListener
    private let patterns: [String]
    private let resolve: (String) -> String
    private let allowPrivateAddresses: Bool
    private let queue = DispatchQueue(label: "dev.slashlight.host-filter-proxy")
    private let headTimeout: TimeInterval
    private let maxConnections: Int
    private var live: [ObjectIdentifier: NWConnection] = [:]
    private var clients: Set<ObjectIdentifier> = []
    private var waitingForHead: Set<ObjectIdentifier> = []
    private var stopped = false

    struct StartError: LocalizedError {
        var errorDescription: String? { "The network filter for this extension couldn't start" }
    }

    init(hosts: [String], resolve: ((String) -> String)? = nil, allowPrivateAddresses: Bool = false,
         headTimeout: TimeInterval = 10, maxConnections: Int = 64) throws {
        self.headTimeout = headTimeout
        self.maxConnections = maxConnections
        patterns = hosts.map { $0.lowercased() }
        self.resolve = resolve ?? { $0 }
        self.allowPrivateAddresses = allowPrivateAddresses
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

    func stop() {
        listener.cancel()
        queue.async {
            self.stopped = true
            let all = Array(self.live.values)
            self.live.removeAll()
            self.clients.removeAll()
            all.forEach { $0.cancel() }
        }
    }

    private func track(_ c: NWConnection) { live[ObjectIdentifier(c)] = c }

    private func close(_ c: NWConnection) {
        let id = ObjectIdentifier(c)
        live[id] = nil
        clients.remove(id)
        waitingForHead.remove(id)
        c.cancel()
    }

    static func isDNSName(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            guard (1...63).contains(label.utf8.count), label.first != "-", label.last != "-" else { return false }
            return label.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }
        }
    }

    static func allows(_ host: String, _ patterns: [String]) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        guard isDNSName(h) else { return false }
        return patterns.contains { raw in
            let p = raw.lowercased()
            if p.hasPrefix("*.") { return h.hasSuffix("." + p.dropFirst(2)) }
            return h == p
        }
    }

    static func isPublic(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return isPublicV4(UInt32(bigEndian: v4.s_addr)) }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let b = withUnsafeBytes(of: v6) { Array($0) }
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {
            return isPublicV4(UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15]))
        }
        if b[0..<15].allSatisfy({ $0 == 0 }) { return false }
        if b[0] == 0xFF || b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) { return false }
        return true
    }

    private static func isPublicV4(_ a: UInt32) -> Bool {
        let blocked: [(UInt32, UInt32)] = [
            (0x00000000, 8), (0x0A000000, 8), (0x64400000, 10), (0x7F000000, 8), (0xA9FE0000, 16),
            (0xAC100000, 12), (0xC0A80000, 16), (0xC0000000, 24), (0xC6120000, 15), (0xE0000000, 3),
        ]
        return !blocked.contains { net, bits in a >> (32 - bits) == net >> (32 - bits) }
    }

    static func isIPLiteral(_ text: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }

    static func addresses(_ name: String) -> [String] {
        if isIPLiteral(name) { return [name] }
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var out: [String] = []
        var cursor = list
        while let info = cursor?.pointee {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let addr = info.ai_addr,
               getnameinfo(addr, info.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buffer))
            }
            cursor = info.ai_next
        }
        return out
    }

    private static let headEnd = Data("\r\n\r\n".utf8)
    private static let maxHead = 16 * 1024

    private func accept(_ client: NWConnection) {
        guard !stopped else { return client.cancel() }
        client.start(queue: queue)
        guard clients.count < maxConnections else { return respond(client, "503 Service Unavailable") }
        let id = ObjectIdentifier(client)
        track(client)
        clients.insert(id)
        waitingForHead.insert(id)
        queue.asyncAfter(deadline: .now() + headTimeout) { [weak self] in
            guard let self, self.waitingForHead.contains(id) else { return }
            self.respond(client, "408 Request Timeout")
        }
        readHead(client, Data())
    }

    private func readHead(_ client: NWConnection, _ soFar: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self else { return client.cancel() }
            guard self.waitingForHead.contains(ObjectIdentifier(client)) else { return }
            var buffer = soFar
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Self.headEnd) {
                self.waitingForHead.remove(ObjectIdentifier(client))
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
        let explicitIP = Self.isIPLiteral(host) && patterns.contains(host.lowercased())
        let target = resolve(host)
        let allowPrivate = allowPrivateAddresses || explicitIP
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let address = Self.addresses(target).first { allowPrivate || Self.isPublic($0) }
            self?.queue.async {
                guard let self, !self.stopped else { return client.cancel() }
                guard let address else { return self.respond(client, "502 Bad Gateway") }
                self.connect(client, address: address, port: nwPort, replyEstablished: replyEstablished, forward: forward)
            }
        }
    }

    private func connect(_ client: NWConnection, address: String, port nwPort: NWEndpoint.Port, replyEstablished: Bool, forward: Data) {
        let upstream = NWConnection(host: NWEndpoint.Host(address), port: nwPort, using: .tcp)
        track(upstream)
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
                self.close(upstream)
                self.respond(client, "502 Bad Gateway")
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private func pipe(_ from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            let finish = {
                to.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    self.queue.async {
                        self.close(from)
                        self.close(to)
                    }
                })
            }
            guard let data, !data.isEmpty else { return done || error != nil ? finish() : self.pipe(from, to: to) }
            to.send(content: data, completion: .contentProcessed { sendError in
                self.queue.async {
                    if done || error != nil || sendError != nil { finish() } else { self.pipe(from, to: to) }
                }
            })
        }
    }

    private func reject(_ client: NWConnection) { respond(client, "403 Forbidden") }

    private func respond(_ client: NWConnection, _ status: String) {
        let reply = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        waitingForHead.remove(ObjectIdentifier(client))
        client.send(content: Data(reply.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let self else { return client.cancel() }
            self.queue.async { self.close(client) }
        })
    }
}
