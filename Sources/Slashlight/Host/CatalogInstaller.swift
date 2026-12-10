import Foundation
import SlashlightCatalog

struct InstallReceipt: Codable, Equatable {
    let id: String
    let version: String
    let commit: String
    let installedAt: Date
}

@MainActor
final class CatalogInstaller {
    static let shared = CatalogInstaller(
        extensions: Paths.extensions, data: Paths.extensionData, receipts: Paths.catalog.appendingPathComponent("installed.json"),
        approvals: .shared, client: .shared, session: .shared,
        reservedIDs: CatalogRules.builtInIDs,
        isDisabled: { Host.shared.settings.disabledExtensions.contains($0) },
        reload: { Task { await Host.shared.reload() } })

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private let extensions: URL
    private let data: URL
    private let receiptsURL: URL
    private let approvals: ApprovalStore
    private let client: CatalogClient
    private let session: URLSession
    private let sandboxTemp: URL
    private let maxUnpackedSize: Int
    private var installing: Set<String> = []
    private let reservedIDs: Set<String>
    private let isDisabled: @MainActor (String) -> Bool
    private let reload: @MainActor () -> Void
    private var receipts: [String: InstallReceipt]
    static let defaultMaxUnpackedSize = 200 * 1024 * 1024

    init(extensions: URL, data: URL, receipts: URL, approvals: ApprovalStore, client: CatalogClient, session: URLSession,
         reservedIDs: Set<String>,
         sandboxTemp: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("Slashlight Extensions", isDirectory: true),
         maxUnpackedSize: Int = CatalogInstaller.defaultMaxUnpackedSize, isDisabled: @escaping @MainActor (String) -> Bool, reload: @escaping @MainActor () -> Void) {
        self.extensions = extensions
        self.data = data
        self.receiptsURL = receipts
        self.approvals = approvals
        self.client = client
        self.session = session
        self.sandboxTemp = sandboxTemp
        self.maxUnpackedSize = maxUnpackedSize
        self.reservedIDs = reservedIDs
        self.isDisabled = isDisabled
        self.reload = reload
        self.receipts = (try? Data(contentsOf: receipts)).flatMap { try? CatalogIndex.decoder.decode([String: InstallReceipt].self, from: $0) } ?? [:]
    }

    func receipt(for id: String) -> InstallReceipt? { receipts[id] }

    func updateAvailable(for id: String) -> CatalogEntry? {
        guard let receipt = receipts[id], let entry = client.index?.entries.first(where: { $0.id == id }),
              let have = SemVer(receipt.version), let offered = SemVer(entry.version), offered > have else { return nil }
        return entry
    }

    func install(_ entry: CatalogEntry) async throws {
        guard !installing.contains(entry.id) else { throw Failure("\(entry.title) is already being installed") }
        installing.insert(entry.id)
        defer { installing.remove(entry.id) }
        guard ManifestValidator.isValidID(entry.id) else { throw Failure("\(entry.id) isn't a valid extension id") }
        if let problem = entry.problem(artifactHosts: client.artifactHosts) { throw Failure("The catalog entry is broken: \(problem)") }
        guard !reservedIDs.contains(entry.id) else { throw Failure("\(entry.id) is a built-in's id") }
        let destination = extensions.appendingPathComponent(entry.id, isDirectory: true)
        if receipts[entry.id] == nil, FileManager.default.fileExists(atPath: destination.path) {
            throw Failure("\(entry.id) is already installed from elsewhere")
        }
        if let min = SemVer(entry.minAppVersion), let app = SemVer(BuildInfo.version), app < min {
            throw Failure("\(entry.title) needs Slashlight \(entry.minAppVersion) or later")
        }
        let zip = try await download(entry)
        try FileManager.default.createDirectory(at: extensions, withIntermediateDirectories: true)
        let staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: extensions, create: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let unpacked = try await Task.detached { [maxUnpackedSize] in
            try Self.unpack(zip, entry: entry, into: staging, maxUnpackedSize: maxUnpackedSize)
        }.value
        let validated: ValidatedManifest
        do { validated = try ManifestValidator.validate(directory: unpacked, reservedIDs: reservedIDs) } catch {
            throw Failure("\(entry.title) has a broken manifest: \(error.localizedDescription)")
        }
        guard validated.manifest.id == entry.id else { throw Failure("The extension's id doesn't match the catalog") }
        guard let listed = try? ExtensionPermissions(entry.permissions), listed == validated.permissions else {
            throw Failure("The extension's permissions don't match the catalog")
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: unpacked)
        } else {
            try FileManager.default.moveItem(at: unpacked, to: destination)
        }
        if receipts[entry.id] == nil || isDisabled(entry.id) { approvals.revoke(id: entry.id) }
        receipts[entry.id] = InstallReceipt(id: entry.id, version: entry.version, commit: entry.commit,
                                            installedAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        saveReceipts()
        reload()
    }

    private func download(_ entry: CatalogEntry) async throws -> Data {
        var request = URLRequest(url: entry.artifact)
        request.timeoutInterval = 60
        var zip = Data()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("") }
            if response.expectedContentLength > entry.size { throw Failure("The download doesn't match the catalog") }
            zip.reserveCapacity(entry.size)
            for try await byte in bytes {
                zip.append(byte)
                if zip.count > entry.size { throw Failure("The download doesn't match the catalog") }
            }
        } catch let failure as Failure where !(failure.errorDescription ?? "").isEmpty {
            throw failure
        } catch { throw Failure("Couldn't download \(entry.title)") }
        let sha = await Task.detached { CatalogSigning.sha256(zip) }.value
        guard zip.count == entry.size, sha == entry.sha256 else { throw Failure("The download doesn't match the catalog") }
        return zip
    }

    nonisolated private static func unpack(_ zip: Data, entry: CatalogEntry, into staging: URL, maxUnpackedSize: Int) throws -> URL {
        let unsafe = Failure("The download has unsafe file paths")
        guard let listing = try? CatalogPack.listing(zip), listing.allSatisfy({ isSafe($0.name, mode: $0.mode) }) else { throw unsafe }
        guard listing.reduce(0, { $0 + $1.size }) <= maxUnpackedSize, listing.count <= 10_000 else { throw Failure("The download is too big") }
        let unpacked = staging.appendingPathComponent(entry.id, isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let zipFile = staging.appendingPathComponent("artifact.zip")
        try zip.write(to: zipFile)
        guard ditto(zipFile, unpacked), let tree = plainTree(unpacked) else { throw unsafe }
        let expected = Set(listing.map { $0.name.hasSuffix("/") ? String($0.name.dropLast()) : $0.name })
        guard tree == expected else { throw unsafe }
        return unpacked
    }

    func uninstall(id: String) throws {
        guard receipts[id] != nil else { throw Failure("\(id) wasn't installed from the catalog") }
        let folder = extensions.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try? FileManager.default.removeItem(at: data.appendingPathComponent(id, isDirectory: true))
        try? FileManager.default.removeItem(at: sandboxTemp.appendingPathComponent(id, isDirectory: true))
        receipts[id] = nil
        saveReceipts()
        approvals.revoke(id: id)
        reload()
    }

    nonisolated static func isSafe(_ name: String, mode: UInt32) -> Bool {
        guard mode & 0o7000 == 0 else { return false }
        let type = mode & 0o170000
        guard type == 0 || type == 0o100000 || type == 0o040000 else { return false }
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\") else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains { $0 == ".." }
    }

    nonisolated private static func ditto(_ zip: URL, _ into: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", "--norsrc", "--noextattr", "--noqtn", zip.path, into.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    nonisolated private static func plainTree(_ folder: URL) -> Set<String>? {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
        else { return nil }
        var out = Set<String>()
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]),
                  v.isSymbolicLink != true, v.isRegularFile == true || v.isDirectory == true else { return nil }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(root + "/") else { return nil }
            out.insert(String(path.dropFirst(root.count + 1)))
        }
        return out
    }

    private func saveReceipts() {
        guard let encoded = try? CatalogIndex.encoder.encode(receipts) else { return }
        try? FileManager.default.createDirectory(at: receiptsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoded.write(to: receiptsURL, options: .atomic)
    }
}
