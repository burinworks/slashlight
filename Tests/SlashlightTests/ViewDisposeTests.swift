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
        #!/bin/sh
        n=0
        while IFS= read -r line; do
          id=${line#*\\"id\\":}; id=${id%%[,\\}]*}
          case "$line" in
            *'"type":"dispose"'*) n=$((n + 1)) ;;
            *'"type":"search"'*) printf '{"type":"results","id":%s,"sections":[{"title":"S","items":[{"id":"push","title":"disposes=%s","actions":[{"id":"open","title":"Open"}]}]}]}\\n' "$id" "$n" ;;
            *'"type":"run"'*) printf '{"type":"outcome","id":%s,"outcome":{"type":"push","view":{"id":"v%s","title":"Sub"}}}\\n' "$id" "$id" ;;
            *) printf '{"type":"error","id":%s,"message":"unexpected"}\\n' "$id" ;;
          esac
        done
        """
        let exe = folder.appendingPathComponent("fake.sh")
        try fake.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let file = ExternalExtension.FileManifest(id: "dispose-test", title: "Fake", triggers: ["command:fake"], exec: ["./fake.sh"])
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
        let ext = try await running()
        let view = try await push(ext)
        ext.closed(view)
        ext.closed(view)
        #expect(try await disposes(ext) == "disposes=1")
        await ext.deactivate()
    }

    @Test func droppingTheLastReferenceDoesNotDispose() async throws {
        let ext = try await running()
        _ = try await push(ext)
        #expect(try await disposes(ext) == "disposes=0")
        await ext.deactivate()
    }

    @Test func stoppingTheProcessMarksPushedScreensStale() async throws {
        let ext = try await running()
        let view = try await push(ext)
        #expect(!ext.isStale(view))
        await ext.deactivate()
        #expect(ext.isStale(view))
        ext.closed(view)
        #expect(!ext.isStale(view))
    }
}
