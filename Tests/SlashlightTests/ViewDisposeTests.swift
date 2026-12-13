import Foundation
import SlashlightKit
import Testing
@testable import Slashlight

@MainActor
@Suite("Pushed screen disposal", .serialized)
struct ViewDisposeTests {
    private let folder: URL
    private let store: ApprovalStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dispose-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = """
        import json, sys
        n = 0
        for line in sys.stdin:
            r = json.loads(line)
            t = r.get("type")
            if t == "dispose":
                n += 1
                continue
            out = {"id": r["id"]}
            if t == "search":
                out.update(type="results", sections=[{"title": "S", "items": [
                    {"id": "push", "title": "disposes=%d" % n, "actions": [{"id": "open", "title": "Open"}]}]}])
            elif t == "run":
                out.update(type="outcome", outcome={"type": "push", "view": {"id": "v%d" % r["id"], "title": "Sub"}})
            else:
                out.update(type="error", message="unexpected")
            print(json.dumps(out), flush=True)
        """
        try fake.write(to: folder.appendingPathComponent("fake.py"), atomically: true, encoding: .utf8)
        let file = ExternalExtension.FileManifest(id: "dispose-test", title: "Fake", triggers: ["command:fake"],
                                                  exec: ["/usr/bin/python3", "-I", "fake.py"])
        try JSONEncoder().encode(file).write(to: folder.appendingPathComponent("manifest.json"))
        store = ApprovalStore(url: folder.appendingPathComponent("approvals.json"))
    }

    private func running() async throws -> ExternalExtension {
        let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        let ext = try ExternalExtension(file: JSONDecoder().decode(ExternalExtension.FileManifest.self, from: data), directory: folder,
                                        approvals: store, onDeny: { _ in }, notify: { _ in })
        _ = try await ext.search(Query(text: "", mode: .scoped))
        ext.allow()
        return ext
    }

    private func disposes(_ ext: ExternalExtension) async throws -> String {
        try await Task.sleep(nanoseconds: 200_000_000)
        return try await ext.search(Query(text: "", mode: .scoped)).first?.items.first?.title ?? ""
    }

    private func push(_ ext: ExternalExtension) async throws -> ListView {
        let item = try #require(try await ext.search(Query(text: "", mode: .scoped)).first?.items.first)
        guard case .push(let view) = try await item.primary!.run() else { throw CancellationError() }
        return view
    }

    @Test func closingAScreenDisposesItOnce() async throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return }
        let ext = try await running()
        let view = try await push(ext)
        ext.closed(view)
        ext.closed(view)
        #expect(try await disposes(ext) == "disposes=1")
        await ext.deactivate()
    }

    @Test func droppingTheLastReferenceDoesNotDispose() async throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return }
        let ext = try await running()
        _ = try await push(ext)
        #expect(try await disposes(ext) == "disposes=0")
        await ext.deactivate()
    }
}
