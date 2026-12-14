import Foundation
import SlashlightCatalog

@MainActor
final class CatalogClient {
    static let shared = CatalogClient(indexURL: CatalogKeys.indexURL, publicKey: CatalogKeys.publicKey, cache: Paths.catalog)

    static let refreshInterval: TimeInterval = 6 * 60 * 60

    private let indexURL: URL
    private let publicKey: String
    private let cache: URL
    private let session: URLSession
    private var lastAttempt: Date?
    private(set) var index: CatalogIndex?
    private(set) var lastError: String?

    let artifactHosts: Set<String>

    init(indexURL: URL, publicKey: String, cache: URL, session: URLSession = .shared, artifactHosts: Set<String> = ["github.com"]) {
        self.artifactHosts = artifactHosts
        self.indexURL = indexURL
        self.publicKey = publicKey
        self.cache = cache
        self.session = session
        if let data = try? Data(contentsOf: cache.appendingPathComponent("index.json")),
           let sig = try? String(contentsOf: cache.appendingPathComponent("index.json.sig"), encoding: .utf8) {
            index = verified(data, signature: sig)
        }
        lastAttempt = (try? cache.appendingPathComponent("index.json").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private var sigURL: URL { indexURL.deletingLastPathComponent().appendingPathComponent("index.json.sig") }

    private func verified(_ data: Data, signature: String) -> CatalogIndex? {
        guard CatalogSigning.verify(data, signature: signature, publicKey: publicKey),
              let index = try? CatalogIndex.decoder.decode(CatalogIndex.self, from: data) else { return nil }
        return cleaned(index)
    }

    private func cleaned(_ index: CatalogIndex) -> CatalogIndex {
        var seen = Set<String>()
        var out = index
        out.entries = index.entries.filter { e in
            guard e.problem(artifactHosts: artifactHosts) == nil, !seen.contains(e.id) else { return false }
            seen.insert(e.id)
            return true
        }
        return out
    }

    private func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    func refresh(force: Bool) async {
        if !force, let lastAttempt, Date().timeIntervalSince(lastAttempt) < Self.refreshInterval { return }
        let data = await fetch(indexURL)
        let sigData = data == nil ? nil : await fetch(sigURL)
        if Task.isCancelled { return }
        lastAttempt = Date()
        guard let data, let sigData else {
            lastError = "Couldn't refresh"
            return
        }
        let signature = String(decoding: sigData, as: UTF8.self)
        guard Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)) != nil else {
            lastError = "Couldn't refresh"
            return
        }
        guard CatalogSigning.verify(data, signature: signature, publicKey: publicKey) else {
            lastError = "Couldn't verify the catalog"
            return
        }
        guard let fresh = try? CatalogIndex.decoder.decode(CatalogIndex.self, from: data), fresh.format == 1 else {
            lastError = "Couldn't refresh"
            return
        }
        if let index, fresh.generated < index.generated {
            lastError = "Couldn't verify the catalog"
            return
        }
        index = cleaned(fresh)
        lastError = nil
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? data.write(to: cache.appendingPathComponent("index.json"), options: .atomic)
        try? sigData.write(to: cache.appendingPathComponent("index.json.sig"), options: .atomic)
    }
}
