import Foundation
import SlashlightManifest

public enum CatalogLint {
    static let machOMagics: Set<[UInt8]> = [[0xfe, 0xed, 0xfa, 0xce], [0xfe, 0xed, 0xfa, 0xcf], [0xce, 0xfa, 0xed, 0xfe],
                                             [0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca],
                                             [0xca, 0xfe, 0xba, 0xbf], [0xbf, 0xba, 0xfe, 0xca], [0x7f, 0x45, 0x4c, 0x46],
                                             [0x00, 0x61, 0x73, 0x6d]]
    static let packageURL = try! Regex(#"\.package\([^)]*?url:"([^"]*)""#)
    static let peMagic: [UInt8] = [0x4d, 0x5a]

    public static func manifest(_ folder: URL) throws -> FileManifest {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else {
            throw ManifestError("no manifest.json in \(folder.lastPathComponent)")
        }
        do { return try JSONDecoder().decode(FileManifest.self, from: data) } catch {
            throw ManifestError("manifest.json can't be read: \(error.localizedDescription)")
        }
    }

    public static func problems(_ folder: URL) -> [String] {
        var problems: [String] = []
        do {
            let file = try manifest(folder)
            if file.id != folder.lastPathComponent {
                problems.append("folder \"\(folder.lastPathComponent)\" must match the manifest id \"\(file.id)\"")
            }
            if CatalogRules.builtInIDs.contains(file.id) {
                problems.append("\(file.id) is a built-in's id")
            } else {
                _ = try ManifestValidator.validate(file, reservedIDs: [])
            }
        } catch { problems.append(error.localizedDescription) }
        do { _ = try ExtensionMeta.load(folder) } catch { problems.append(error.localizedDescription) }
        for name in CatalogRules.skipped.sorted() where name != ".DS_Store" {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
                problems.append("\(name): build output and tool folders aren't accepted")
            }
        }
        if let package = try? String(contentsOf: folder.appendingPathComponent("Package.swift"), encoding: .utf8) {
            let code = package.filter { !$0.isWhitespace }
            let urls = code.matches(of: Self.packageURL).compactMap { $0.output[1].substring.map(String.init) }
            let packageCalls = code.components(separatedBy: ".package(").count - 1
            if urls.contains(where: { !CatalogRules.allowedPackages.contains($0) }) || urls.count != packageCalls {
                problems.append("Package.swift: remote package dependencies aren't accepted")
            }
            if code.contains(".binaryTarget(") { problems.append("Package.swift: binary targets aren't accepted") }
            if code.contains(".plugin(") || code.contains("plugins:") { problems.append("Package.swift: build plugins aren't accepted") }
        }
        do {
            var total = 0
            for f in try CatalogRules.files(in: folder) {
                let data = try Data(contentsOf: f.url)
                total += data.count
                if CatalogRules.compiledExtensions.contains(f.url.pathExtension.lowercased()) || machOMagics.contains(Array(data.prefix(4)))
                    || Array(data.prefix(2)) == peMagic {
                    problems.append("\(f.path): compiled files aren't accepted")
                }
                if data.count > CatalogRules.maxFileSize { problems.append("\(f.path): files over 1 MB aren't accepted") }
            }
            if total > CatalogRules.maxFolderSize { problems.append("\(folder.lastPathComponent): the folder is over 5 MB") }
        } catch { problems.append(error.localizedDescription) }
        return problems
    }
}

public enum PermissionMarkdown {
    public static func lines(_ block: ExtensionPermissions.FileBlock?) throws -> [String] {
        try ExtensionPermissions(block).lines.map(\.text)
    }

    public static func list(_ lines: [String], why: [String: String] = [:]) -> String {
        lines.isEmpty ? "- No access" : lines.map { "- \(Markdown.escape($0))" }.joined(separator: "\n")
    }
}

public enum CatalogDiff {
    public struct Result {
        public var markdown: String
        public var errors: [String]
    }

    public static func diff(old: URL?, new: URL) throws -> Result {
        let newFile = try CatalogLint.manifest(new)
        let newMeta = try ExtensionMeta.load(new)
        var errors: [String] = []
        var oldLines: [String] = []
        var heading = "### \(newFile.id) \(newMeta.version) (new)"
        if let old {
            let oldMeta = try ExtensionMeta.load(old)
            oldLines = try PermissionMarkdown.lines(CatalogLint.manifest(old).permissions)
            heading = "### \(newFile.id) \(oldMeta.version) → \(newMeta.version)"
            if try contents(old) != contents(new) {
                let ov = SemVer(oldMeta.version), nv = SemVer(newMeta.version)
                if ov == nil || nv == nil || !(nv! > ov!) {
                    errors.append("version not bumped: \(newMeta.version) is not higher than \(oldMeta.version)")
                }
            }
        }
        let newLines = try PermissionMarkdown.lines(newFile.permissions)
        let added = newLines.filter { !oldLines.contains($0) }
        let removed = oldLines.filter { !newLines.contains($0) }
        var md = heading + "\n\n**Permissions**\n\n" + PermissionMarkdown.list(newLines)
        for line in newLines {
            if let key = whyKey(line), let reason = newFile.why?[key] { md += "\n  - why: \(Markdown.escape(reason))" }
        }
        if !added.isEmpty || !removed.isEmpty {
            md += "\n\n**Permission changes**\n\n```diff\n" + (added.map { "+ \($0.replacingOccurrences(of: "`", with: "'"))" } + removed.map { "- \($0.replacingOccurrences(of: "`", with: "'"))" }).joined(separator: "\n") + "\n```"
        } else if old != nil {
            md += "\n\nNo permission changes."
        }
        if !errors.isEmpty { md += "\n\n" + errors.map { "❌ \(Markdown.escape($0))" }.joined(separator: "\n") }
        return Result(markdown: md, errors: errors)
    }

    private static func whyKey(_ line: String) -> String? {
        if line.hasPrefix("Connect to") { return "network" }
        if line.hasPrefix("Read files") { return "files.read" }
        if line.hasPrefix("Change files") { return "files.write" }
        return nil
    }

    private static func contents(_ folder: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for f in try CatalogRules.files(in: folder) { out[f.path] = try Data(contentsOf: f.url) }
        return out
    }
}

public enum CatalogIndexBuilder {
    public static func build(extensions: URL, commit: String, artifactsBase: URL, artifacts: URL, previous: CatalogIndex?,
                             now: Date = Date()) throws -> CatalogIndex {
        let folders = try FileManager.default.contentsOfDirectory(at: extensions, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var entries: [CatalogEntry] = []
        for folder in folders {
            let file = try CatalogLint.manifest(folder)
            let meta = try ExtensionMeta.load(folder)
            let zip = artifacts.appendingPathComponent("\(file.id).zip")
            var entry = CatalogEntry(id: file.id, title: file.title, summary: file.subtitle ?? "", author: meta.author,
                                     source: CatalogRules.source(commit: commit, id: file.id), commit: commit, version: meta.version,
                                     artifact: CatalogRules.artifact(base: artifactsBase, id: file.id, version: meta.version),
                                     sha256: "", size: 0, permissions: file.permissions ?? .init(), why: file.why ?? [:],
                                     minAppVersion: meta.minAppVersion ?? "0.0.0")
            if let data = try? Data(contentsOf: zip) {
                entry.sha256 = CatalogSigning.sha256(data)
                entry.size = data.count
            } else if let old = previous?.entries.first(where: { $0.id == file.id && $0.version == meta.version }) {
                entry.sha256 = old.sha256
                entry.size = old.size
                entry.commit = old.commit
                entry.source = old.source
            } else {
                throw ManifestError("\(file.id) \(meta.version): no artifact and no earlier index entry")
            }
            entries.append(entry)
        }
        return CatalogIndex(generated: now, entries: entries)
    }
}
