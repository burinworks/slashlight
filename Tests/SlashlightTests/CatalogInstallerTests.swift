import Foundation
import Testing
@testable import Slashlight
import SlashlightCatalog

@Suite("Catalog installer")
@MainActor
final class CatalogInstallerTests {
    let f = CatalogFixture()
    var reloads = 0
    var disabled: Set<String> = []
    lazy var approvals = ApprovalStore(url: f.root.appendingPathComponent("permissions.json"))
    lazy var client = f.client()

    deinit { f.cleanUp() }

    var extensions: URL { f.root.appendingPathComponent("Extensions") }
    var data: URL { f.root.appendingPathComponent("ExtensionData") }

    var sandboxTemp: URL { f.root.appendingPathComponent("SandboxTemp") }

    func installer(maxUnpackedSize: Int = CatalogInstaller.defaultMaxUnpackedSize) -> CatalogInstaller {
        CatalogInstaller(extensions: extensions, data: data, receipts: f.root.appendingPathComponent("catalog/installed.json"),
                         approvals: approvals, client: client, session: StubProtocol.session, reservedIDs: ["clipboard"],
                         sandboxTemp: sandboxTemp, maxUnpackedSize: maxUnpackedSize,
                         isDisabled: { [unowned self] in self.disabled.contains($0) }, reload: { [unowned self] in self.reloads += 1 })
    }

    func message(_ body: () async throws -> Void) async -> String? {
        do { try await body(); return nil } catch { return error.localizedDescription }
    }

    @Test func happyPath() async throws {
        let e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        try f.publish([e])
        await client.refresh(force: true)
        let i = installer()
        try await i.install(e)
        #expect(FileManager.default.isExecutableFile(atPath: extensions.appendingPathComponent("hello/run.sh").path))
        #expect(i.receipt(for: "hello")?.version == "1.0.0")
        #expect(reloads == 1)
        #expect(i.updateAvailable(for: "hello") == nil)
        let newer = f.entry(id: "hello", version: "1.1.0", zip: f.zip(id: "hello", version: "1.1.0"))
        try f.publish([newer], generated: Date(timeIntervalSinceNow: 5))
        await client.refresh(force: true)
        #expect(i.updateAvailable(for: "hello")?.version == "1.1.0")
        try await i.install(newer)
        #expect(i.receipt(for: "hello")?.version == "1.1.0")
        #expect(i.updateAvailable(for: "hello") == nil)
    }

    @Test func freshInstallClearsLeftoverApproval() async throws {
        approvals.approve(id: "hello", fingerprint: "old", permissions: try ExtensionPermissions(.init(network: .any)))
        try await installer().install(f.entry(id: "hello", zip: f.zip(id: "hello")))
        #expect(approvals.approval(for: "hello") == nil)
    }

    @Test func localHeaderNameMismatchRefused() async throws {
        var zip = f.zip(id: "hello")
        let name = Data("run.sh".utf8)
        var search = zip.startIndex..<zip.endIndex
        var local: Range<Data.Index>?
        while let r = zip.range(of: name, in: search) {
            if r.lowerBound >= 30, zip[(r.lowerBound - 30)..<(r.lowerBound - 26)] == Data([0x50, 0x4b, 3, 4]) { local = r; break }
            search = r.upperBound..<zip.endIndex
        }
        zip.replaceSubrange(try #require(local), with: Data("evl.sh".utf8))
        #expect(await message { try await installer().install(f.entry(id: "hello", zip: zip)) } == "The download has unsafe file paths")
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
    }

    @Test func setuidRefused() async throws {
        let zip = f.zip(id: "hello", extra: [CatalogPack.Entry(name: "su", content: Data("x".utf8), mode: 0o104755)])
        #expect(await message { try await installer().install(f.entry(id: "hello", zip: zip)) } == "The download has unsafe file paths")
    }

    @Test func oversizedUnpackRefused() async throws {
        let zip = f.zip(id: "hello", extra: [CatalogPack.Entry(name: "zeros", content: Data(count: 2 * 1024 * 1024), mode: 0o100644)])
        #expect(await message { try await installer(maxUnpackedSize: 1024 * 1024).install(f.entry(id: "hello", zip: zip)) }
            == "The download is too big")
    }

    @Test func downloadLargerThanListedRefused() async throws {
        var e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        e.size = 10
        #expect(await message { try await installer().install(e) } == "The download doesn't match the catalog")
    }

    @Test func doubleInstallRefused() async throws {
        let e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        let i = installer()
        async let a: String? = message { try await i.install(e) }
        async let b: String? = message { try await i.install(e) }
        let results = await [a, b]
        #expect(results.filter { $0 == nil }.count == 1)
        #expect(results.contains("Hello is already being installed"))
    }

    @Test func hashMismatchRefused() async throws {
        var e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        e.sha256 = String(repeating: "0", count: 64)
        #expect(await message { try await installer().install(e) } == "The download doesn't match the catalog")
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
    }

    @Test func zipSlipRefused() async throws {
        let zip = f.zip(id: "hello", extra: [CatalogPack.Entry(name: "../evil", content: Data("x".utf8), mode: 0o100644)])
        #expect(await message { try await installer().install(f.entry(id: "hello", zip: zip)) } == "The download has unsafe file paths")
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("evil").path))
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
    }

    @Test func symlinkRefused() async throws {
        let zip = f.zip(id: "hello", extra: [CatalogPack.Entry(name: "link", content: Data("/etc".utf8), mode: 0o120777)])
        #expect(await message { try await installer().install(f.entry(id: "hello", zip: zip)) } == "The download has unsafe file paths")
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
    }

    @Test func morePermissionsThanIndexRefused() async throws {
        let e = f.entry(id: "hello", zip: f.zip(id: "hello", network: #""any""#))
        #expect(await message { try await installer().install(e) } == "The extension's permissions don't match the catalog")
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
    }

    @Test func idMismatchRefused() async throws {
        let e = f.entry(id: "hello", zip: f.zip(id: "other"))
        #expect(await message { try await installer().install(e) } == "The extension's id doesn't match the catalog")
    }

    @Test func existingLocalFolderRefused() async throws {
        try FileManager.default.createDirectory(at: extensions.appendingPathComponent("hello"), withIntermediateDirectories: true)
        let e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        #expect(await message { try await installer().install(e) } == "hello is already installed from elsewhere")
    }

    @Test func builtInIDRefused() async throws {
        let e = f.entry(id: "clipboard", zip: f.zip(id: "clipboard"))
        #expect(await message { try await installer().install(e) } == "clipboard is a built-in's id")
    }

    @Test func uninstallRemovesEverything() async throws {
        let e = f.entry(id: "hello", zip: f.zip(id: "hello"))
        let i = installer()
        try await i.install(e)
        try FileManager.default.createDirectory(at: data.appendingPathComponent("hello"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sandboxTemp.appendingPathComponent("hello"), withIntermediateDirectories: true)
        approvals.approve(id: "hello", fingerprint: "x", permissions: ExtensionPermissions())
        try i.uninstall(id: "hello")
        #expect(!FileManager.default.fileExists(atPath: extensions.appendingPathComponent("hello").path))
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("hello").path))
        #expect(!FileManager.default.fileExists(atPath: sandboxTemp.appendingPathComponent("hello").path))
        #expect(i.receipt(for: "hello") == nil)
        #expect(approvals.approval(for: "hello") == nil)
    }

    @Test func updatingDisabledExtensionAsksAgain() async throws {
        let i = installer()
        try await i.install(f.entry(id: "hello", zip: f.zip(id: "hello")))
        approvals.approve(id: "hello", fingerprint: "x", permissions: ExtensionPermissions())
        disabled = ["hello"]
        try await i.install(f.entry(id: "hello", version: "1.1.0", zip: f.zip(id: "hello", version: "1.1.0")))
        #expect(disabled == ["hello"])
        guard case .ask = approvals.decide(id: "hello", fingerprint: "y", requested: ExtensionPermissions()) else {
            Issue.record("expected consent to be asked")
            return
        }
    }
}
