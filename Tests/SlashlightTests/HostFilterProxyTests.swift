import Darwin
import Foundation
import Network
import Testing
@testable import Slashlight

@Suite("Host filter proxy", .serialized)
struct HostFilterProxyTests {
    @Test func allows() {
        let patterns = ["api.example.com", "*.cdn.example"]
        for host in ["api.example.com", "API.Example.com", "api.example.com.", "a.cdn.example", "x.y.cdn.example"] {
            #expect(HostFilterProxy.allows(host, patterns), "\(host) should pass")
        }
        for host in ["example.com", "evil-example.com", "api.example.com.evil.net", "cdn.example", "1.1.1.1", "", "xcdn.example"] {
            #expect(!HostFilterProxy.allows(host, patterns), "\(host) should be blocked")
        }
    }

    @Test func malformedHostsNeverMatch() {
        let patterns = ["*.cdn.example", "api.example.com"]
        for host in ["127.0.0.1\0.cdn.example", "::1%.cdn.example", "1.1.1.1%.cdn.example", "a/b.cdn.example",
                     "a..cdn.example", "-a.cdn.example", String(repeating: "a", count: 64) + ".cdn.example", "api.example.com\0"] {
            #expect(!HostFilterProxy.allows(host, patterns), "\(host.debugDescription) should be blocked")
        }
    }

    @Test func nulHostTunnelIs403() throws {
        let origin = try EchoServer()
        defer { origin.stop() }
        let proxy = try HostFilterProxy(hosts: ["*.cdn.example"])
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT 127.0.0.1\0.cdn.example:\(origin.port) HTTP/1.1\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 403"))
    }

    @Test func privateAddressesAreRefused() {
        for ip in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.1", "169.254.169.254", "0.0.0.0", "100.64.0.1", "::1", "fe80::1", "fd00::1", "::ffff:127.0.0.1"] {
            #expect(!HostFilterProxy.isPublic(ip), "\(ip) should be refused")
        }
        for ip in ["1.1.1.1", "140.82.112.5", "2606:4700:4700::1111"] {
            #expect(HostFilterProxy.isPublic(ip), "\(ip) should be allowed")
        }
    }

    @Test func declaredNameResolvingToLoopbackIs502() throws {
        let origin = try EchoServer()
        defer { origin.stop() }
        let proxy = try HostFilterProxy(hosts: ["localhost.test"], resolve: { _ in "127.0.0.1" }, allowPrivateAddresses: false)
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT localhost.test:\(origin.port) HTTP/1.1\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 502"))
    }

    @Test func slowHeadIsDropped() throws {
        let proxy = try HostFilterProxy(hosts: ["a.example"], headTimeout: 0.5)
        defer { proxy.stop() }
        let start = Date()
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT a.exa")
        #expect(Date().timeIntervalSince(start) < 2.5)
        #expect(reply.isEmpty || reply.hasPrefix("HTTP/1.1 408"))
    }

    @Test func connectionsAreCapped() throws {
        let proxy = try HostFilterProxy(hosts: ["a.example"], maxConnections: 2)
        defer { proxy.stop() }
        let held = try (0..<2).map { _ in try Self.openIdle(port: proxy.port) }
        defer { held.forEach { close($0) } }
        usleep(200_000)
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT a.example:443 HTTP/1.1\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 503"))
    }

    @Test func stopClosesOpenTunnels() throws {
        let origin = try EchoServer()
        defer { origin.stop() }
        let proxy = try HostFilterProxy(hosts: ["origin.test"], resolve: { _ in "127.0.0.1" }, allowPrivateAddresses: true)
        let fd = try Self.openIdle(port: proxy.port)
        defer { close(fd) }
        let request = Array("CONNECT origin.test:\(origin.port) HTTP/1.1\r\n\r\n".utf8)
        _ = request.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var buffer = [UInt8](repeating: 0, count: 256)
        #expect(read(fd, &buffer, buffer.count) > 0)
        proxy.stop()
        let start = Date()
        let n = read(fd, &buffer, buffer.count)
        #expect(n == 0)
        #expect(Date().timeIntervalSince(start) < 2)
    }

    static func openIdle(port: UInt16) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { close(fd); throw POSIXError(.ECONNREFUSED) }
        return fd
    }

    @Test func connectToUndeclaredIs403() throws {
        let proxy = try HostFilterProxy(hosts: ["a.example"])
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT b.example:443 HTTP/1.1\r\nHost: b.example:443\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 403"))
    }

    @Test func garbageIs403() throws {
        let proxy = try HostFilterProxy(hosts: ["a.example"])
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "HELLO\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 403"))
    }

    @Test func connectToDeclaredTunnels() throws {
        let origin = try EchoServer()
        defer { origin.stop() }
        let proxy = try HostFilterProxy(hosts: ["origin.test"], resolve: { _ in "127.0.0.1" }, allowPrivateAddresses: true)
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "CONNECT origin.test:\(origin.port) HTTP/1.1\r\n\r\n", then: "ping", until: "ping")
        #expect(reply.hasPrefix("HTTP/1.1 200"))
        #expect(reply.hasSuffix("ping"))
    }

    @Test func plainHTTPToDeclaredHostIsForwarded() throws {
        let origin = try EchoServer()
        defer { origin.stop() }
        let proxy = try HostFilterProxy(hosts: ["origin.test"], resolve: { _ in "127.0.0.1" }, allowPrivateAddresses: true)
        defer { proxy.stop() }
        let request = "GET http://origin.test:\(origin.port)/x HTTP/1.1\r\nHost: origin.test\r\n\r\n"
        let reply = try Self.exchange(port: proxy.port, send: request, until: "\r\n\r\n")
        #expect(reply == request)
    }

    @Test func plainHTTPToUndeclaredIs403() throws {
        let proxy = try HostFilterProxy(hosts: ["a.example"])
        defer { proxy.stop() }
        let reply = try Self.exchange(port: proxy.port, send: "GET http://b.example/ HTTP/1.1\r\nHost: b.example\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 403"))
    }

    static func exchange(port: UInt16, send first: String, then second: String? = nil, until marker: String? = nil) throws -> String {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { throw POSIXError(.ECONNREFUSED) }
        let bytes = Array(first.utf8)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var out = ""
        var sentSecond = second == nil
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            out += String(decoding: buffer[0..<n], as: UTF8.self)
            if !sentSecond, out.contains("\r\n\r\n") {
                sentSecond = true
                let more = Array(second!.utf8)
                _ = more.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                continue
            }
            if sentSecond, let marker, out.hasSuffix(marker), second == nil || out.contains("\r\n\r\n" + second!) { break }
        }
        return out
    }
}

final class EchoServer {
    private let listener: NWListener
    let port: UInt16

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            func pump() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
                    if let data, !data.isEmpty { c.send(content: data, completion: .contentProcessed { _ in }) }
                    if done || error != nil { c.cancel() } else { pump() }
                }
            }
            pump()
        }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 2)
        port = listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }
}
