import Foundation
import Testing
@testable import SlashlightManifest

@Suite("Manifest validator")
final class ManifestValidatorTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    private func folder(_ json: String, files: [String] = []) throws -> URL {
        let dir = root.appendingPathComponent("ext")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: dir.appendingPathComponent("manifest.json"))
        for f in files { try Data("x".utf8).write(to: dir.appendingPathComponent(f)) }
        return dir
    }

    private func message(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return error.localizedDescription }
    }

    @Test func helloPasses() throws {
        let dir = try folder(#"{"id":"hello","title":"Hello","triggers":["command:hello"],"exec":["./hello"]}"#, files: ["hello"])
        let v = try ManifestValidator.validate(directory: dir, reservedIDs: ["clipboard"])
        #expect(v.manifest.id == "hello")
        #expect(v.permissions.isEmpty)
    }

    @Test func reservedIDFails() throws {
        let dir = try folder(#"{"id":"clipboard","title":"C","triggers":[],"exec":["./c"]}"#, files: ["c"])
        #expect(message { _ = try ManifestValidator.validate(directory: dir, reservedIDs: ["clipboard"]) } == "id \"clipboard\" is a built-in's id")
    }

    @Test func defaultTriggerNeedsDefaultSearch() throws {
        let dir = try folder(#"{"id":"d","title":"D","triggers":["default"],"exec":["./d"]}"#, files: ["d"])
        #expect(message { _ = try ManifestValidator.validate(directory: dir, reservedIDs: []) }
            == "uses the default trigger without \"defaultSearch\": true in permissions")
    }

    @Test func execOutsideFolderFails() throws {
        let dir = try folder(#"{"id":"e","title":"E","triggers":[],"exec":["../x"]}"#)
        try Data("x".utf8).write(to: root.appendingPathComponent("x"))
        #expect(message { _ = try ManifestValidator.validate(directory: dir, reservedIDs: []) } == "exec \"../x\" must be a file inside the extension's folder")
    }

    @Test func missingExecFails() throws {
        let dir = try folder(#"{"id":"e","title":"E","triggers":[],"exec":["./gone"]}"#)
        #expect(message { _ = try ManifestValidator.validate(directory: dir, reservedIDs: []) } == "exec \"./gone\" must be a file inside the extension's folder")
    }

    @Test func absoluteInterpreterPasses() throws {
        let dir = try folder(#"{"id":"py","title":"Py","triggers":[],"exec":["/usr/bin/env","python3","x.py"]}"#)
        #expect(try ManifestValidator.validate(directory: dir, reservedIDs: []).manifest.id == "py")
    }
}
