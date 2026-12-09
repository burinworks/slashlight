import Foundation
import SlashlightKit
import Testing
@testable import Slashlight

@MainActor
@Suite("Consent flow", .serialized)
struct ConsentFlowTests {
    private let folder: URL
    private let store: ApprovalStore
    private var denied: [String] = []

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("consent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          id=${line#*\\"id\\":}; id=${id%%[,\\}]*}
          printf '{"type":"results","id":%s,"sections":[]}\\n' "$id"
        done
        """
        let exe = folder.appendingPathComponent("ext.sh")
        try script.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        store = ApprovalStore(url: folder.appendingPathComponent("approvals.json"))
        try manifest(hosts: ["a.example"])
    }

    private func manifest(hosts: [String], why: [String: String]? = nil, background: Bool? = nil) throws {
        let file = ExternalExtension.FileManifest(id: "consent-test", title: "Vault", triggers: ["command:vault"], exec: ["./ext.sh"],
                                                  permissions: .init(network: .hosts(hosts), background: background), why: why)
        try JSONEncoder().encode(file).write(to: folder.appendingPathComponent("manifest.json"))
    }

    private func load(onDeny: @escaping (String) -> Void = { _ in }) throws -> ExternalExtension {
        let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        return try ExternalExtension(file: JSONDecoder().decode(ExternalExtension.FileManifest.self, from: data), directory: folder,
                                     approvals: store, onDeny: onDeny, notify: { _ in })
    }

    private func hosts(_ h: String...) -> ExtensionPermissions {
        var p = ExtensionPermissions()
        p.network = .hosts(h)
        return p
    }

    @Test func firstRunDoesNotLaunch() async throws {
        let ext = try load()
        let sections = try await ext.search(Query(text: "", mode: .scoped))
        #expect(sections.first?.items.first?.id == "consent")
        #expect(ext.pendingConsent != nil)
        #expect(!ext.isRunning)
        #expect(ext.rootView().map { EmbeddedScreen.of($0) != nil } == true)
    }

    @Test func allowLaunchesWithApproved() async throws {
        let ext = try load()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        ext.allow()
        #expect(store.approval(for: "consent-test")?.permissions == hosts("a.example"))
        _ = try await ext.search(Query(text: "", mode: .scoped))
        #expect(ext.isRunning)
        #expect(ext.granted == hosts("a.example"))
        await ext.deactivate()
    }

    @Test func denyDisables() async throws {
        var disabled: [String] = []
        let ext = try load { disabled.append($0) }
        _ = try await ext.search(Query(text: "", mode: .scoped))
        ext.deny()
        #expect(disabled == ["consent-test"])
        #expect(store.approval(for: "consent-test") == nil)
        #expect(!ext.isRunning)
    }

    @Test func escapeLeavesPending() async throws {
        let ext = try load()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        await ext.deactivate()
        #expect(store.approval(for: "consent-test") == nil)
        let again = try await ext.search(Query(text: "", mode: .scoped))
        #expect(again.first?.items.first?.id == "consent")
        #expect(!ext.isRunning)
    }

    @Test func updateAsksOnlyNew() async throws {
        let first = try load()
        _ = try await first.search(Query(text: "", mode: .scoped))
        first.allow()
        await first.deactivate()
        try manifest(hosts: ["a.example", "b.example"])
        let ext = try load()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        let request = try #require(ext.pendingConsent)
        #expect(request.lines.map(\.text) == ["Connect to b.example"])
        #expect(request.header == "Vault now also wants to:")
        try ext.launchIfNeeded()
        #expect(ext.isRunning)
        #expect(ext.granted == hosts("a.example"))
        await ext.deactivate()
    }

    @Test func allowAfterUpdateRestartsWithNewGrant() async throws {
        let first = try load()
        _ = try await first.search(Query(text: "", mode: .scoped))
        first.allow()
        await first.deactivate()
        try manifest(hosts: ["a.example", "b.example"])
        let ext = try load()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        try ext.launchIfNeeded()
        ext.allow()
        #expect(!ext.isRunning)
        _ = try await ext.search(Query(text: "", mode: .scoped))
        #expect(ext.granted == hosts("a.example", "b.example"))
        await ext.deactivate()
    }

    @Test func whyShownOrPlaceholder() async throws {
        try manifest(hosts: ["a.example"], why: ["network": "Syncs your vault."])
        var request = try #require(try load().consentRequest())
        #expect(request.reason(for: request.lines[0]) == "Syncs your vault.")
        try manifest(hosts: ["a.example"])
        request = try #require(try load().consentRequest())
        #expect(request.reason(for: request.lines[0]) == "No reason given")
        #expect(request.header == "wants to:")
        #expect(ConsentRequest.cantDo == "It can’t see your screen, type for you, read your clipboard, or read your other files.")
    }

    @Test func undeclaredScriptCopy() {
        var p = ExtensionPermissions()
        p.subprocesses = true
        let r = ConsentRequest(id: "scripts/x", title: "x", source: "/tmp/x.sh", lines: p.lines, why: [:], isUpdate: false, isUndeclaredScript: true)
        #expect(r.note == "This script didn’t say what it needs. It can’t use the internet or read your files.")
    }

    private func approvedAndRunning() async throws -> ExternalExtension {
        let ext = try load()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        ext.allow()
        _ = try await ext.search(Query(text: "", mode: .scoped))
        #expect(ext.isRunning)
        return ext
    }

    @Test func stopsOnHide() async throws {
        let ext = try await approvedAndRunning()
        await ext.suspendForeground()
        #expect(!ext.isRunning)
        _ = try await ext.search(Query(text: "", mode: .scoped))
        #expect(ext.isRunning)
        await ext.deactivate()
    }

    @Test func keepsRunningWithBackground() async throws {
        try manifest(hosts: ["a.example"], background: true)
        let ext = try await approvedAndRunning()
        await ext.suspendForeground()
        #expect(ext.isRunning)
        await ext.deactivate()
    }

    @Test func returnNeedsAFreshPressAfterAPause() {
        let shown = Date()
        let gate = ConsentKeyGate(shownAt: shown)
        #expect(!gate.accepts(isRepeat: false, at: shown.addingTimeInterval(0.1)))
        #expect(!gate.accepts(isRepeat: true, at: shown.addingTimeInterval(2)))
        #expect(gate.accepts(isRepeat: false, at: shown.addingTimeInterval(0.6)))
    }
}

@MainActor
@Suite("Consent keys")
struct ConsentKeyTests {
    private let gate = ConsentKeyGate(shownAt: Date(timeIntervalSinceNow: -1))

    @Test func escapeGoesBackWithoutDenying() {
        #expect(ConsentScreen.action(for: "escape", isRepeat: false, gate: gate) == .back)
    }

    @Test func returnAllowsOnlyThroughTheGate() {
        #expect(ConsentScreen.action(for: "return", isRepeat: false, gate: gate) == .allow)
        #expect(ConsentScreen.action(for: "return", isRepeat: true, gate: gate) == .ignore)
        #expect(ConsentScreen.action(for: "return", isRepeat: false, gate: ConsentKeyGate(shownAt: Date())) == .ignore)
    }

    @Test func otherKeysPassThrough() {
        #expect(ConsentScreen.action(for: "a", isRepeat: false, gate: gate) == nil)
    }
}
