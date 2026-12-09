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
    private let reservedIDs: Set<String>
    private let isDisabled: @MainActor (String) -> Bool
    private let reload: @MainActor () -> Void
    private var receipts: [String: InstallReceipt]

    init(extensions: URL, data: URL, receipts: URL, approvals: ApprovalStore, client: CatalogClient, session: URLSession,
         reservedIDs: Set<String>, isDisabled: @escaping @MainActor (String) -> Bool, reload: @escaping @MainActor () -> Void) {
        self.extensions = extensions
        self.data = data
        self.receiptsURL = receipts
        self.approvals = approvals
        self.client = client
        self.session = session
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
        guard ManifestValidator.isValidID(entry.id) else { throw Failure("\(entry.id) isn't a valid extension id") }
        guard !reservedIDs.contains(entry.id) else { throw Failure("\(entry.id) is a built-in's id") }
        let destination = extensions.appendingPathComponent(entry.id, isDirectory: true)
        if receipts[entry.id] == nil, FileManager.default.fileExists(atPath: destination.path) {
            throw Failure("\(entry.id) is already installed from elsewhere")
        }
        if let min = SemVer(entry.minAppVersion), let app = SemVer(BuildInfo.version), app < min {
            throw Failure("\(entry.title) needs Slashlight \(entry.minAppVersion) or later")
        }
        var request = URLRequest(url: entry.artifact)
        request.timeoutInterval = 60
        let zip: Data
        do {
            let (body, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("") }
            zip = body
        } catch { throw Failure("Couldn't download \(entry.title)") }
        guard zip.count == entry.size, CatalogSigning.sha256(zip) == entry.sha256 else {
            throw Failure("The download doesn't match the catalog")
        }
        guard let listing = try? CatalogPack.listing(zip), listing.allSatisfy({ Self.isSafe($0.name, mode: $0.mode) }) else {
            throw Failure("The download has unsafe file paths")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("slashlight-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let unpacked = temp.appendingPathComponent(entry.id, isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let zipFile = temp.appendingPathComponent("artifact.zip")
        try zip.write(to: zipFile)
        guard Self.ditto(zipFile, unpacked), Self.hasOnlyPlainFiles(unpacked) else { throw Failure("The download has unsafe file paths") }
        let validated: ValidatedManifest
        do { validated = try ManifestValidator.validate(directory: unpacked, reservedIDs: reservedIDs) } catch {
            throw Failure("\(entry.title) has a broken manifest: \(error.localizedDescription)")
        }
        guard validated.manifest.id == entry.id else { throw Failure("The extension's id doesn't match the catalog") }
        guard let listed = try? ExtensionPermissions(entry.permissions), listed == validated.permissions else {
            throw Failure("The extension's permissions don't match the catalog")
        }
        try FileManager.default.createDirectory(at: extensions, withIntermediateDirectories: true)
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

    func uninstall(id: String) throws {
        guard receipts[id] != nil else { throw Failure("\(id) wasn't installed from the catalog") }
        let folder = extensions.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try? FileManager.default.removeItem(at: data.appendingPathComponent(id, isDirectory: true))
        receipts[id] = nil
        saveReceipts()
        approvals.revoke(id: id)
        reload()
    }

    static func isSafe(_ name: String, mode: UInt32) -> Bool {
        let type = mode & 0o170000
        guard type == 0 || type == 0o100000 || type == 0o040000 else { return false }
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\") else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains { $0 == ".." }
    }

    private static func ditto(_ zip: URL, _ into: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", "--norsrc", "--noextattr", "--noqtn", zip.path, into.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static func hasOnlyPlainFiles(_ folder: URL) -> Bool {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return false }
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            return false
        }
        return true
    }

    private func saveReceipts() {
        guard let encoded = try? CatalogIndex.encoder.encode(receipts) else { return }
        try? FileManager.default.createDirectory(at: receiptsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoded.write(to: receiptsURL, options: .atomic)
    }
}
