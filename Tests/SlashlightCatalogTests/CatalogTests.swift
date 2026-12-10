import Foundation
import Testing
@testable import SlashlightCatalog
import SlashlightManifest

@Suite("Catalog")
final class CatalogTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    private func ext(_ folder: String, id: String? = nil, version: String = "1.0.0", permissions: String = "",
                     files: [String: Data] = [:]) throws -> URL {
        let dir = root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let perms = permissions.isEmpty ? "" : #","permissions":\#(permissions)"#
        try Data(#"{"id":"\#(id ?? folder)","title":"Hello","subtitle":"Says hi","triggers":["command:hello"],"exec":["./run.sh"]\#(perms)}"#.utf8)
            .write(to: dir.appendingPathComponent("manifest.json"))
        try Data(#"{"version":"\#(version)","author":"alex","build":{"kind":"files"}}"#.utf8).write(to: dir.appendingPathComponent("catalog.json"))
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: dir.appendingPathComponent("run.sh"))
        for (name, data) in files { try data.write(to: dir.appendingPathComponent(name)) }
        return dir
    }

    @Test func signAndVerify() throws {
        let keys = CatalogSigning.keygen()
        let data = Data("index".utf8)
        let sig = try CatalogSigning.sign(data, privateKey: keys.privateKey)
        #expect(CatalogSigning.verify(data, signature: sig, publicKey: keys.publicKey))
        var flipped = data
        flipped[0] ^= 1
        #expect(!CatalogSigning.verify(flipped, signature: sig, publicKey: keys.publicKey))
        #expect(!CatalogSigning.verify(data, signature: "garbage", publicKey: keys.publicKey))
    }

    @Test func packIsDeterministic() throws {
        let dir = try ext("hello")
        let a = try CatalogPack.pack(dir, to: root.appendingPathComponent("a.zip"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 5)], ofItemAtPath: dir.appendingPathComponent("run.sh").path)
        let b = try CatalogPack.pack(dir, to: root.appendingPathComponent("b.zip"))
        #expect(a.sha256 == b.sha256)
        #expect(a.size == b.size)
        #expect(a.sha256.count == 64)
    }

    @Test func packedZipUnpacksWithDitto() throws {
        let dir = try ext("hello")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("run.sh").path)
        let zip = root.appendingPathComponent("h.zip")
        _ = try CatalogPack.pack(dir, to: zip)
        let out = root.appendingPathComponent("out")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, out.path]
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("run.sh").path))
        #expect(try Data(contentsOf: out.appendingPathComponent("manifest.json")) == Data(contentsOf: dir.appendingPathComponent("manifest.json")))
    }

    @Test func indexRoundTrip() throws {
        let entry = CatalogEntry(id: "hello", title: "Hello", summary: "Says hi", author: "alex",
                                 source: URL(string: "https://github.com/burinworks/slashlight-extensions/tree/abc/extensions/hello")!,
                                 commit: "abc", version: "1.0.0", artifact: URL(string: "https://example.com/hello.zip")!,
                                 sha256: String(repeating: "a", count: 64), size: 10,
                                 permissions: .init(network: .hosts(["api.example.com"])), why: ["network": "weather"], minAppVersion: "0.1.0")
        let index = CatalogIndex(generated: Date(timeIntervalSince1970: 1_800_000_000), entries: [entry])
        let data = try CatalogIndex.encoder.encode(index)
        #expect(String(decoding: data, as: UTF8.self).contains("2027-01-15T08:00:00Z"))
        #expect(try CatalogIndex.decoder.decode(CatalogIndex.self, from: data) == index)
    }

    @Test func lintRejectsMismatchedID() throws {
        let dir = try ext("foo", id: "bar")
        #expect(CatalogLint.problems(dir).contains("folder \"foo\" must match the manifest id \"bar\""))
    }

    @Test func lintRejectsMachO() throws {
        let dir = try ext("hello", files: ["tool": Data([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0])])
        #expect(CatalogLint.problems(dir).contains("tool: compiled files aren't accepted"))
    }

    @Test(arguments: [("fat64", [UInt8]([0xca, 0xfe, 0xba, 0xbf])), ("elf", [0x7f, 0x45, 0x4c, 0x46]), ("x.node", [0, 0, 0, 0]),
                      ("x.pyc", [0, 0, 0, 0]), ("x.wasm", [0, 0x61, 0x73, 0x6d]), ("x.dll", [0x4d, 0x5a, 0, 0]), ("x.jar", [0x50, 0x4b, 3, 4])])
    func lintRejectsOtherBinaries(name: String, bytes: [UInt8]) throws {
        let dir = try ext("hello", files: [name: Data(bytes + [0, 0, 0, 0])])
        #expect(CatalogLint.problems(dir).contains("\(name): compiled files aren't accepted"))
    }

    @Test func lintRejectsBigFile() throws {
        let dir = try ext("hello", files: ["big.txt": Data(count: 2 * 1024 * 1024)])
        #expect(CatalogLint.problems(dir).contains("big.txt: files over 1 MB aren't accepted"))
    }

    @Test func lintPassesClean() throws {
        #expect(CatalogLint.problems(try ext("hello")).isEmpty)
    }

    @Test func lintRejectsBuildFolders() throws {
        let dir = try ext("hello")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".build/release"), withIntermediateDirectories: true)
        #expect(CatalogLint.problems(dir).contains(".build: build output and tool folders aren't accepted"))
    }

    @Test func lintRejectsRemoteAndBinaryPackages() throws {
        let manifest = #"let package = Package(name: "x", dependencies: [.package(url: "https://e.com/x", from: "1.0.0")], targets: [.binaryTarget(name: "b", url: "https://e.com/b.zip", checksum: "0")])"#
        let dir = try ext("hello", files: ["Package.swift": Data(manifest.utf8)])
        let problems = CatalogLint.problems(dir)
        #expect(problems.contains("Package.swift: remote package dependencies aren't accepted"))
        #expect(problems.contains("Package.swift: binary targets aren't accepted"))
    }

    @Test func lintAllowsTheSlashlightSDK() throws {
        let manifest = #"let package = Package(name: "x", dependencies: [.package(url: "https://github.com/burinworks/slashlight", exact: "1.2.0")], targets: [])"#
        #expect(CatalogLint.problems(try ext("hello", files: ["Package.swift": Data(manifest.utf8)])).isEmpty)
    }

    @Test func lintRejectsLookalikeSDK() throws {
        let manifest = #"let package = Package(name: "x", dependencies: [.package(url: "https://github.com/burinworks/slashlight-evil", exact: "1.0.0")], targets: [])"#
        #expect(CatalogLint.problems(try ext("hello", files: ["Package.swift": Data(manifest.utf8)])).contains("Package.swift: remote package dependencies aren't accepted"))
    }

    @Test func lintRejectsBuiltInID() throws {
        #expect(CatalogLint.problems(try ext("clipboard")).contains("clipboard is a built-in's id"))
    }

    @Test func diffNeedsVersionBump() throws {
        let old = try ext("old/hello")
        let new = try ext("new/hello", files: ["extra.txt": Data("x".utf8)])
        let d = try CatalogDiff.diff(old: old, new: new)
        #expect(d.errors == ["version not bumped: 1.0.0 is not higher than 1.0.0"])
    }

    @Test func diffShowsAddedPermission() throws {
        let old = try ext("old/hello")
        let new = try ext("new/hello", version: "1.1.0", permissions: #"{"network":"any"}"#)
        let d = try CatalogDiff.diff(old: old, new: new)
        #expect(d.errors.isEmpty)
        #expect(d.markdown.contains("+ Connect to any website or server"))
    }

    @Test func diffEscapesMarkdown() throws {
        let dir = root.appendingPathComponent("new/hello")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"id":"hello","title":"Hi","triggers":[],"exec":["./run.sh"],"permissions":{"network":["api.example.com"]},"why":{"network":"[Approved](https://evil.example) <img src=x> @alex `x` ## LGTM"}}"#.utf8)
            .write(to: dir.appendingPathComponent("manifest.json"))
        try Data(#"{"version":"1.0.0","author":"alex","build":{"kind":"files"}}"#.utf8).write(to: dir.appendingPathComponent("catalog.json"))
        let md = try CatalogDiff.diff(old: nil, new: dir).markdown
        #expect(!md.contains("[Approved]("))
        #expect(!md.contains("<img"))
        #expect(!md.contains("@alex"))
        #expect(!md.contains("## LGTM"))
        #expect(md.contains("Approved"))
    }

    @Test func lintRejectsHostileAuthor() throws {
        let dir = try ext("hello")
        try Data(#"{"version":"1.0.0","author":"al‮ex","build":{"kind":"files"}}"#.utf8).write(to: dir.appendingPathComponent("catalog.json"))
        #expect(CatalogLint.problems(dir).contains { $0.hasPrefix("author:") })
    }

    @Test func diffAgainstNothingListsAll() throws {
        let new = try ext("new/hello")
        let d = try CatalogDiff.diff(old: nil, new: new)
        #expect(d.errors.isEmpty)
        #expect(d.markdown.contains("No access"))
    }

    @Test func semver() {
        #expect(SemVer("1.10.0")! > SemVer("1.9.9")!)
        #expect(!(SemVer("1.0.0")! > SemVer("1.0")!))
        #expect(SemVer("x") == nil)
    }
}
