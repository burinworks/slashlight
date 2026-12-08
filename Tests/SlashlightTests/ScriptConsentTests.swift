import Foundation
import Testing
@testable import Slashlight

@MainActor
@Suite("Script consent")
struct ScriptConsentTests {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("script-consent-\(UUID().uuidString)")
    private let script: URL
    private let store: ApprovalStore

    init() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        script = dir.appendingPathComponent("hello.sh")
        try "#!/bin/sh\n# @raycast.title Hello\necho hi\n".write(to: script, atomically: true, encoding: .utf8)
        store = ApprovalStore(url: dir.appendingPathComponent("approvals.json"))
    }

    private var headers: ExtensionPermissions { get throws { try ExtensionPermissions(scriptHeaders: [:]) } }

    private func gate() -> ScriptConsent { ScriptConsent(store: store) }

    @Test func undeclaredScriptAsks() throws {
        let r = gate().check(id: "scripts/hello", title: "Hello", url: script, headers: try headers, declared: false)
        #expect(r.granted == nil)
        let request = try #require(r.request)
        #expect(request.isUndeclaredScript)
        #expect(request.lines.map(\.key) == [.subprocesses])
    }

    @Test func approvedScriptRuns() throws {
        gate().approve(id: "scripts/hello", url: script, permissions: try headers)
        let r = gate().check(id: "scripts/hello", title: "Hello", url: script, headers: try headers, declared: false)
        #expect(r.granted == (try headers))
        #expect(r.request == nil)
    }

    @Test func editedScriptWithMoreAsks() throws {
        gate().approve(id: "scripts/hello", url: script, permissions: try headers)
        try "#!/bin/sh\n# @raycast.title Hello\n# @slashlight.network api.github.com\ncurl x\n".write(to: script, atomically: true, encoding: .utf8)
        var more = try headers
        more.network = .hosts(["api.github.com"])
        let r = gate().check(id: "scripts/hello", title: "Hello", url: script, headers: more, declared: true)
        #expect(r.granted == nil)
        #expect(r.request?.lines.map(\.text) == ["Connect to api.github.com"])
        #expect(r.request?.isUpdate == true)
    }

    @Test func allowNetworkSticks() throws {
        gate().approve(id: "scripts/hello", url: script, permissions: try headers)
        let ask = try #require(gate().networkRequest(id: "scripts/hello", title: "Hello", url: script, headers: try headers))
        #expect(ask.lines.map(\.key) == [.networkAny])
        #expect(ask.header == "Hello now also wants to:")
        gate().allowNetwork(id: "scripts/hello", url: script, headers: try headers)
        let again = ScriptConsent(store: ApprovalStore(url: dir.appendingPathComponent("approvals.json")))
        let r = again.check(id: "scripts/hello", title: "Hello", url: script, headers: try headers, declared: false)
        #expect(r.granted?.network == .any)
        #expect(again.check(id: "scripts/hello", title: "Hello", url: script, headers: try headers, declared: false).granted?.network == .any)
    }

    @Test func revokeForgetsNetwork() throws {
        gate().allowNetwork(id: "scripts/hello", url: script, headers: try headers)
        store.revoke(id: "scripts/hello")
        #expect(!store.isNetworkAllowed(id: "scripts/hello"))
    }

    @Test func fileFingerprintChangesOnEdit() throws {
        let before = try ExtensionFingerprint.of(file: script)
        try "#!/bin/sh\necho bye\n".write(to: script, atomically: true, encoding: .utf8)
        #expect(try ExtensionFingerprint.of(file: script) != before)
    }
}
