import Foundation
@testable import Slashlight
import SlashlightCatalog

final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, Data)] = [:]
    nonisolated(unsafe) static var hits: [String: Int] = [:]

    static func count(_ url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return hits[url.absoluteString] ?? 0
    }
    static let lock = NSLock()

    static func set(_ url: URL, status: Int = 200, _ data: Data) {
        lock.lock()
        routes[url.absoluteString] = (status, data)
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let route = Self.routes[request.url!.absoluteString]
        Self.hits[request.url!.absoluteString, default: 0] += 1
        Self.lock.unlock()
        guard let (status, data) = route else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }
}

struct CatalogFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-app-\(UUID().uuidString)")
    let host = "https://\(UUID().uuidString.lowercased()).test"
    var sourceBase: String { "https://github.com/\(CatalogRules.repo)/tree/" }
    let keys = CatalogSigning.keygen()

    var indexURL: URL { URL(string: "\(host)/index.json")! }

    func manifest(id: String, version: String = "1.0.0", network: String? = nil) -> Data {
        let perms = network.map { #","permissions":{"network":\#($0)}"# } ?? ""
        return Data(#"{"id":"\#(id)","title":"Hello","subtitle":"Says hi","version":"\#(version)","triggers":["command:hello"],"exec":["./run.sh"]\#(perms)}"#.utf8)
    }

    func zip(id: String, version: String = "1.0.0", network: String? = nil, extra: [CatalogPack.Entry] = []) -> Data {
        CatalogPack.archive(entries: [CatalogPack.Entry(name: "manifest.json", content: manifest(id: id, version: version, network: network), mode: 0o100644),
                                      CatalogPack.Entry(name: "run.sh", content: Data("#!/bin/sh\n".utf8), mode: 0o100755)] + extra)
    }

    func entry(id: String, version: String = "1.0.0", zip: Data, permissions: ExtensionPermissions.FileBlock = .init()) -> CatalogEntry {
        let url = URL(string: "\(host)/\(id)-v\(version)/\(id).zip")!
        StubProtocol.set(url, zip)
        return CatalogEntry(id: id, title: "Hello", summary: "Says hi", author: "alex",
                            source: CatalogRules.source(commit: "abc", id: id), commit: "abc", version: version, artifact: url,
                            sha256: CatalogSigning.sha256(zip), size: zip.count, permissions: permissions, why: [:], minAppVersion: "0.0.0")
    }

    func publish(_ entries: [CatalogEntry], generated: Date = Date(), signature: String? = nil) throws {
        let data = try CatalogIndex.encoder.encode(CatalogIndex(generated: generated, entries: entries))
        StubProtocol.set(indexURL, data)
        StubProtocol.set(URL(string: "\(host)/index.json.sig")!, Data((try signature ?? CatalogSigning.sign(data, privateKey: keys.privateKey)).utf8))
    }

    @MainActor
    func client(artifactHosts: Set<String>? = nil) -> CatalogClient {
        CatalogClient(indexURL: indexURL, publicKey: keys.publicKey, cache: root.appendingPathComponent("catalog"), session: StubProtocol.session,
                      artifactHosts: artifactHosts ?? [URL(string: host)!.host!])
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}
