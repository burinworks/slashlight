import Foundation
import Testing
@testable import Slashlight

@MainActor
@Suite("Approval store")
struct ApprovalStoreTests {
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("approvals-\(UUID().uuidString).json")

    private func hosts(_ h: String...) -> ExtensionPermissions {
        var p = ExtensionPermissions()
        p.network = .hosts(h)
        return p
    }

    @Test func firstRunAsks() {
        let store = ApprovalStore(url: url)
        #expect(store.decide(id: "x", fingerprint: "f1", requested: hosts("a.com")) == .ask(new: hosts("a.com"), keep: nil, isUpdate: false))
    }

    @Test func sameFilesRun() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        #expect(store.decide(id: "x", fingerprint: "f1", requested: hosts("a.com")) == .run(hosts("a.com")))
    }

    @Test func changedFilesSamePermissionsRunUpdated() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        #expect(store.decide(id: "x", fingerprint: "f2", requested: hosts("a.com")) == .runUpdated(hosts("a.com")))
        #expect(store.approval(for: "x")?.fingerprint == "f2")
        #expect(store.decide(id: "x", fingerprint: "f2", requested: hosts("a.com")) == .run(hosts("a.com")))
    }

    @Test func morePermissionsAskForOnlyTheNewOnes() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        let before = store.approval(for: "x")
        #expect(store.decide(id: "x", fingerprint: "f2", requested: hosts("a.com", "b.com"))
            == .ask(new: hosts("b.com"), keep: hosts("a.com"), isUpdate: true))
        #expect(store.approval(for: "x") == before)
    }

    @Test func replacedFolderKeepsOldGrantUntilAnswered() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        _ = store.decide(id: "x", fingerprint: "f2", requested: hosts("a.com", "b.com"))
        #expect(store.decide(id: "x", fingerprint: "f1", requested: hosts("a.com")) == .run(hosts("a.com")))
    }

    @Test func fewerPermissionsShrinkSilently() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com", "b.com"))
        #expect(store.decide(id: "x", fingerprint: "f2", requested: hosts("a.com")) == .run(hosts("a.com")))
        #expect(store.approval(for: "x")?.permissions == hosts("a.com"))
        #expect(store.approval(for: "x")?.fingerprint == "f2")
    }

    @Test func revokeAsksAgain() {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        store.revoke(id: "x")
        #expect(store.approval(for: "x") == nil)
        #expect(store.decide(id: "x", fingerprint: "f1", requested: hosts("a.com")) == .ask(new: hosts("a.com"), keep: nil, isUpdate: false))
    }

    @Test func reloadsFromDisk() throws {
        let store = ApprovalStore(url: url)
        store.approve(id: "x", fingerprint: "f1", permissions: hosts("a.com"))
        let again = ApprovalStore(url: url)
        #expect(again.approval(for: "x") == store.approval(for: "x"))
        #expect(again.decide(id: "x", fingerprint: "f1", requested: hosts("a.com")) == .run(hosts("a.com")))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func pathIsNextToSettings() {
        #expect(Paths.approvals.lastPathComponent == "permissions.json")
        #expect(Paths.approvals.deletingLastPathComponent() == Paths.support)
    }
}
