import Foundation
import SlashlightCatalog
import SlashlightManifest

let usage = """
usage: slashlight-catalog <command>
  keygen
  lint <extension-dir>
  build <extension-dir> <out-dir>
  pack <built-dir> <out.zip>
  validate <out.zip>
  diff <old-extension-dir|-> <new-extension-dir>
  index <extensions-dir> <commit> <artifacts-base-url> <artifacts-dir> <out-dir> [previous-index.json]
  verify <index.json> <index.json.sig> <public-key>
  reserved-ids
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func url(_ path: String) -> URL { URL(fileURLWithPath: path).standardizedFileURL }

@discardableResult
func run(_ tool: String, _ args: [String], in dir: URL? = nil) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    if let dir { p.currentDirectoryURL = dir }
    let pipe = Pipe()
    p.standardOutput = pipe
    do { try p.run() } catch { fail("can't run \(tool): \(error.localizedDescription)") }
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { fail("\(tool) \(args.joined(separator: " ")) failed (\(p.terminationStatus))") }
    return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func copy(_ from: URL, _ to: URL) throws {
    try? FileManager.default.removeItem(at: to)
    try FileManager.default.copyItem(at: from, to: to)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch (args.first, args.count) {
    case ("keygen", 1):
        let keys = CatalogSigning.keygen()
        print("private key (repo secret CATALOG_SIGNING_KEY): \(keys.privateKey)")
        print("public key (CatalogKeys.swift): \(keys.publicKey)")
    case ("lint", 2):
        let problems = CatalogLint.problems(url(args[1]))
        problems.forEach { print("error: \($0)") }
        if !problems.isEmpty { exit(1) }
        print("lint OK")
    case ("build", 3):
        let dir = url(args[1]), out = url(args[2])
        let file = try CatalogLint.manifest(dir)
        let meta = try ExtensionMeta.load(dir)
        let target = out.appendingPathComponent(file.id)
        try? FileManager.default.removeItem(at: target)
        switch meta.build {
        case .files:
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for f in try CatalogRules.files(in: dir) where f.path != "catalog.json" {
                let dest = target.appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try copy(f.url, dest)
            }
        case .swiftpm(let product):
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("slashlight-build-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: scratch) }
            let arch = ProcessInfo.processInfo.environment["SLASHLIGHT_CATALOG_ARCHS"].map { $0.split(separator: " ").flatMap { ["--arch", String($0)] } }
                ?? ["--arch", "arm64", "--arch", "x86_64"]
            let flags = ["build", "-c", "release"] + arch + ["--product", product, "--package-path", dir.path, "--scratch-path", scratch.path]
            run("/usr/bin/swift", flags)
            let bin = url(run("/usr/bin/swift", flags + ["--show-bin-path"]))
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try copy(dir.appendingPathComponent("manifest.json"), target.appendingPathComponent("manifest.json"))
            try copy(bin.appendingPathComponent(product), target.appendingPathComponent(product))
        }
        print(target.path)
    case ("pack", 3):
        let packed = try CatalogPack.pack(url(args[1]), to: url(args[2]))
        print("sha256 \(packed.sha256)")
        print("size \(packed.size)")
    case ("validate", 2):
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("slashlight-catalog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        run("/usr/bin/ditto", ["-x", "-k", url(args[1]).path, temp.path])
        let v = try ManifestValidator.validate(directory: temp, reservedIDs: CatalogRules.builtInIDs)
        print("**\(Markdown.escape(v.manifest.title))** (\(Markdown.escape(v.manifest.id)))\n")
        print(PermissionMarkdown.list(v.permissions.lines.map(\.text)))
    case ("diff", 3):
        let result = try CatalogDiff.diff(old: args[1] == "-" ? nil : url(args[1]), new: url(args[2]))
        print(result.markdown)
        if !result.errors.isEmpty { exit(1) }
    case ("index", 6), ("index", 7):
        guard let key = ProcessInfo.processInfo.environment["CATALOG_SIGNING_KEY"], !key.isEmpty else { fail("CATALOG_SIGNING_KEY isn't set") }
        guard let base = URL(string: args[3]) else { fail("bad artifacts base URL") }
        let previous = args.count == 7 ? try? CatalogIndex.decoder.decode(CatalogIndex.self, from: Data(contentsOf: url(args[6]))) : nil
        let index = try CatalogIndexBuilder.build(extensions: url(args[1]), commit: args[2], artifactsBase: base,
                                                  artifacts: url(args[4]), previous: previous)
        let out = url(args[5])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let data = try CatalogIndex.encoder.encode(index)
        try data.write(to: out.appendingPathComponent("index.json"))
        try Data(try CatalogSigning.sign(data, privateKey: key).utf8).write(to: out.appendingPathComponent("index.json.sig"))
        print("index: \(index.entries.count) extensions")
    case ("verify", 4):
        let data = try Data(contentsOf: url(args[1]))
        let sig = try String(contentsOf: url(args[2]), encoding: .utf8)
        guard CatalogSigning.verify(data, signature: sig, publicKey: args[3]) else { fail("signature BAD") }
        print("signature OK")
    case ("reserved-ids", 1):
        CatalogRules.builtInIDs.sorted().forEach { print($0) }
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error.localizedDescription)")
}
