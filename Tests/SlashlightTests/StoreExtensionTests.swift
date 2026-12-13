import Foundation
import Testing
@testable import Slashlight
import SlashlightCatalog
import SlashlightKit

@Suite("Extension Store")
@MainActor
final class StoreExtensionTests {
    let f = CatalogFixture()
    var disabled: Set<String> = []
    lazy var approvals = ApprovalStore(url: f.root.appendingPathComponent("permissions.json"))
    lazy var client = f.client()
    lazy var installer = CatalogInstaller(extensions: f.root.appendingPathComponent("Extensions"), data: f.root.appendingPathComponent("ExtensionData"),
                                          receipts: f.root.appendingPathComponent("catalog/installed.json"), approvals: approvals,
                                          client: client, session: StubProtocol.session, reservedIDs: [],
                                          sandboxTemp: f.root.appendingPathComponent("SandboxTemp"),
                                          isDisabled: { [unowned self] in self.disabled.contains($0) }, reload: {})
    lazy var store = StoreExtension(client: client, installer: installer, open: { _ in .stay })

    deinit { f.cleanUp() }

    func entries(_ ids: [String], version: String = "1.0.0") -> [CatalogEntry] {
        ids.map { f.entry(id: $0, version: version, zip: f.zip(id: $0, version: version)) }
    }

    @Test func searchRanksMatchFirst() async throws {
        var list = entries(["weather", "hello", "notes"])
        list[0].title = "Weather"
        list[2].title = "Notes"
        try f.publish(list)
        _ = try await store.search(Query(text: "hel", mode: .scoped))
        await store.pendingRefresh?.value
        #expect(store.sections(query: "hel").flatMap(\.items).first?.id == "hello")
    }

    @Test func newerVersionShowsUpdate() async throws {
        let first = entries(["hello"])
        try f.publish(first)
        await client.refresh(force: true)
        try await installer.install(first[0])
        _ = try await store.search(Query(text: "", mode: .scoped))
        try f.publish(entries(["hello"], version: "1.1.0"), generated: Date(timeIntervalSinceNow: 5))
        await client.refresh(force: true)
        let item = try #require(store.sections(query: "").flatMap(\.items).first { $0.id == "hello" })
        guard case .pill(let text, _) = item.accessories.first else { Issue.record("no pill"); return }
        #expect(text == "Update")
        #expect(item.primary?.title == "Update")
    }

    @Test func installedCurrentShowsOpen() async throws {
        let list = entries(["hello"])
        try f.publish(list)
        await client.refresh(force: true)
        try await installer.install(list[0])
        let item = try #require(store.sections(query: "").flatMap(\.items).first { $0.id == "hello" })
        guard case .pill(let text, _) = item.accessories.first else { Issue.record("no pill"); return }
        #expect(text == "Installed")
        #expect(item.primary?.title == "Open")
    }

    @Test func notInstalledShowsPermissionSummary() async throws {
        try f.publish(entries(["hello"]))
        await client.refresh(force: true)
        let item = try #require(store.sections(query: "").flatMap(\.items).first { $0.id == "hello" })
        guard case .text(let text) = item.accessories.first else { Issue.record("no text"); return }
        #expect(text == "No access")
        #expect(item.primary?.title == "Install")
        #expect(item.secondary?.title == "View Source on GitHub")
    }

    @Test func updatingDisabledExtensionStaysDisabledAndAsks() async throws {
        let first = entries(["hello"])
        try f.publish(first)
        await client.refresh(force: true)
        try await installer.install(first[0])
        approvals.approve(id: "hello", fingerprint: "x", permissions: ExtensionPermissions())
        disabled = ["hello"]
        try f.publish(entries(["hello"], version: "1.1.0"), generated: Date(timeIntervalSinceNow: 5))
        await client.refresh(force: true)
        let item = try #require(store.sections(query: "").flatMap(\.items).first { $0.id == "hello" })
        _ = try await item.primary?.run()
        #expect(installer.receipt(for: "hello")?.version == "1.1.0")
        #expect(disabled == ["hello"])
        guard case .ask = approvals.decide(id: "hello", fingerprint: "y", requested: ExtensionPermissions()) else {
            Issue.record("expected consent to be asked")
            return
        }
    }

    @Test func typingDuringFirstLoadFetchesOnce() async throws {
        try f.publish(entries(["hello"]))
        async let a = store.search(Query(text: "h", mode: .scoped))
        async let b = store.search(Query(text: "he", mode: .scoped))
        _ = try await (a, b)
        await store.pendingRefresh?.value
        #expect(StubProtocol.count(f.indexURL) == 1)
        #expect(store.sections(query: "").flatMap(\.items).contains { $0.id == "hello" })
    }

    @Test func offlineShowsCacheAndRow() async throws {
        try f.publish(entries(["hello"]))
        await client.refresh(force: true)
        StubProtocol.set(f.indexURL, status: 500, Data())
        _ = try await store.search(Query(text: "", mode: .scoped))
        await store.pendingRefresh?.value
        let sections = store.sections(query: "")
        let ids = sections.flatMap(\.items).map(\.id)
        #expect(ids.contains("hello"))
        #expect(sections.flatMap(\.items).contains { $0.title == "Couldn't refresh" })
    }
}
