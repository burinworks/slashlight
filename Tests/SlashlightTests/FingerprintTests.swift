import Foundation
import Testing
@testable import Slashlight

@Suite("Extension fingerprint")
struct FingerprintTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try "{\"id\":\"x\"}".write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "echo hi".write(to: folder.appendingPathComponent("lib/run.sh"), atomically: true, encoding: .utf8)
    }

    @Test func fingerprintStableAcrossRuns() throws {
        #expect(try ExtensionFingerprint.of(folder: folder) == ExtensionFingerprint.of(folder: folder))
        #expect(try ExtensionFingerprint.of(folder: folder).count == 64)
    }

    @Test func fingerprintChangesOnEdit() throws {
        let before = try ExtensionFingerprint.of(folder: folder)
        let h = try FileHandle(forWritingTo: folder.appendingPathComponent("lib/run.sh"))
        try h.seekToEnd()
        try h.write(contentsOf: Data([0x21]))
        try h.close()
        #expect(try ExtensionFingerprint.of(folder: folder) != before)
    }

    @Test func fingerprintChangesOnRename() throws {
        let before = try ExtensionFingerprint.of(folder: folder)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("lib/run.sh"), to: folder.appendingPathComponent("lib/go.sh"))
        #expect(try ExtensionFingerprint.of(folder: folder) != before)
    }

    @Test func fingerprintIgnoresDSStore() throws {
        let before = try ExtensionFingerprint.of(folder: folder)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent(".DS_Store"))
        try Data([4]).write(to: folder.appendingPathComponent("lib/.DS_Store"))
        #expect(try ExtensionFingerprint.of(folder: folder) == before)
    }

    @Test func fingerprintDoesNotFollowSymlink() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("fp-target-\(UUID().uuidString)")
        try "one".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: outside)
        let before = try ExtensionFingerprint.of(folder: folder)
        try "two".write(to: outside, atomically: true, encoding: .utf8)
        #expect(try ExtensionFingerprint.of(folder: folder) == before)
    }

    @Test func cachedSkipsHashingUnchangedFiles() throws {
        let first = try ExtensionFingerprint.cached(folder: folder)
        let second = try ExtensionFingerprint.cached(folder: folder)
        #expect(first.hash == (try ExtensionFingerprint.of(folder: folder)))
        #expect(second.hash == first.hash)
        #expect(second.reused)
        let h = try FileHandle(forWritingTo: folder.appendingPathComponent("lib/run.sh"))
        try h.seekToEnd()
        try h.write(contentsOf: Data([0x21]))
        try h.close()
        let third = try ExtensionFingerprint.cached(folder: folder)
        #expect(!third.reused)
        #expect(third.hash == (try ExtensionFingerprint.of(folder: folder)))
        #expect(third.hash != first.hash)
    }
}
