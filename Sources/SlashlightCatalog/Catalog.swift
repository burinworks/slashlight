import Foundation
import SlashlightManifest

public enum Build: Codable, Equatable {
    case swiftpm(product: String)
    case files

    private enum Keys: String, CodingKey { case kind, product }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "swiftpm": self = .swiftpm(product: try c.decode(String.self, forKey: .product))
        case "files": self = .files
        case let other: throw ManifestError("build kind \"\(other)\": use \"swiftpm\" or \"files\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .swiftpm(let product):
            try c.encode("swiftpm", forKey: .kind)
            try c.encode(product, forKey: .product)
        case .files: try c.encode("files", forKey: .kind)
        }
    }
}

public struct ExtensionMeta: Codable, Equatable {
    public var version: String
    public var author: String
    public var build: Build
    public var minAppVersion: String?

    public init(version: String, author: String, build: Build, minAppVersion: String? = nil) {
        self.version = version
        self.author = author
        self.build = build
        self.minAppVersion = minAppVersion
    }

    public static func load(_ folder: URL) throws -> ExtensionMeta {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("catalog.json")) else {
            throw ManifestError("no catalog.json in \(folder.lastPathComponent)")
        }
        let meta: ExtensionMeta
        do { meta = try JSONDecoder().decode(ExtensionMeta.self, from: data) } catch let e as ManifestError { throw e } catch {
            throw ManifestError("catalog.json can't be read: \(error.localizedDescription)")
        }
        try TextRules.check(meta.author, "author", max: 80)
        if let min = meta.minAppVersion, SemVer(min) == nil { throw ManifestError("catalog.json: minAppVersion \"\(min)\" isn't x.y.z") }
        guard SemVer(meta.version) != nil else { throw ManifestError("catalog.json: version \"\(meta.version)\" isn't x.y.z") }
        return meta
    }
}

public struct CatalogEntry: Codable, Equatable {
    public var id: String
    public var title: String
    public var summary: String
    public var author: String
    public var source: URL
    public var commit: String
    public var version: String
    public var artifact: URL
    public var sha256: String
    public var size: Int
    public var permissions: ExtensionPermissions.FileBlock
    public var why: [String: String]
    public var minAppVersion: String

    public init(id: String, title: String, summary: String, author: String, source: URL, commit: String, version: String,
                artifact: URL, sha256: String, size: Int, permissions: ExtensionPermissions.FileBlock, why: [String: String],
                minAppVersion: String) {
        self.id = id
        self.title = title
        self.summary = summary
        self.author = author
        self.source = source
        self.commit = commit
        self.version = version
        self.artifact = artifact
        self.sha256 = sha256
        self.size = size
        self.permissions = permissions
        self.why = why
        self.minAppVersion = minAppVersion
    }
}

extension CatalogEntry {
    public func problem(artifactHosts: Set<String>) -> String? {
        guard ManifestValidator.isValidID(id) else { return "bad id" }
        guard SemVer(version) != nil, SemVer(minAppVersion) != nil else { return "bad version" }
        guard sha256.count == 64, sha256.allSatisfy({ "0123456789abcdef".contains($0) }), size > 0 else { return "bad hash" }
        guard artifact.scheme == "https", let host = artifact.host, artifactHosts.contains(host) else { return "artifact isn't on an allowed https host" }
        guard source.scheme == "https", source.host == "github.com", source.path.hasPrefix("/\(CatalogRules.repo)/") else {
            return "source isn't in the catalog repo"
        }
        do {
            try TextRules.check(title, "title", max: 80)
            try TextRules.check(summary, "summary", max: 200)
            try TextRules.check(author, "author", max: 80)
            for (key, reason) in why {
                try TextRules.check(key, "why", max: 40)
                try TextRules.check(reason, "why", max: 500)
            }
            _ = try ExtensionPermissions(permissions)
        } catch { return error.localizedDescription }
        return nil
    }
}

public enum Markdown {
    public static func escape(_ text: String) -> String {
        var out = ""
        for ch in text {
            switch ch {
            case "\n", "\r", "\r\n", "\t": out += " "
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "&": out += "&amp;"
            case "@": out += "&#64;"
            case "\\", "`", "*", "_", "{", "}", "[", "]", "(", ")", "#", "+", "-", "!", "|", "~", ".", ":": out += "\\" + String(ch)
            default: out.append(ch)
            }
        }
        return out
    }
}

public struct CatalogIndex: Codable, Equatable {
    public var format = 1
    public var generated: Date
    public var entries: [CatalogEntry]

    public init(format: Int = 1, generated: Date, entries: [CatalogEntry]) {
        self.format = format
        self.generated = generated
        self.entries = entries
    }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

public struct SemVer: Comparable {
    public let parts: [Int]

    public init?(_ text: String) {
        let p = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(p.count), p.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        parts = p.compactMap { $0 } + Array(repeating: 0, count: 3 - p.count)
    }

    public static func < (a: SemVer, b: SemVer) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

public enum CatalogRules {
    public static let repo = "burinworks/slashlight-extensions"
    public static let builtInIDs: Set<String> = [
        "apps", "calculator", "clipboard", "commands", "emoji", "files", "insights", "script-commands", "scripts", "snippets",
        "store", "system", "terminal", "web-search", "window-management", "window-switcher",
    ]
    public static let allowedPackages: Set<String> = ["https://github.com/burinworks/slashlight", "https://github.com/burinworks/slashlight.git"]
    public static let maxFileSize = 1024 * 1024
    public static let maxFolderSize = 5 * 1024 * 1024
    public static let compiledExtensions: Set<String> = [
        "dylib", "zip", "a", "o", "so", "app", "framework", "bundle", "xcframework", "node", "pyc", "pyo", "wasm", "exe", "dll",
        "class", "jar", "whl", "egg", "tar", "gz", "tgz", "xz", "bz2", "7z", "rar", "dmg", "pkg",
    ]
    public static let skipped: Set<String> = [".DS_Store", ".build", ".git", ".swiftpm"]

    public static func source(commit: String, id: String) -> URL {
        URL(string: "https://github.com/\(repo)/tree/\(commit)/extensions/\(id)")!
    }

    public static func artifact(base: URL, id: String, version: String) -> URL {
        base.appendingPathComponent("\(id)-v\(version)").appendingPathComponent("\(id).zip")
    }

    public static func files(in folder: URL) throws -> [(path: String, url: URL)] {
        let root = folder.standardizedFileURL.path
        var out: [(String, URL)] = []
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
                                                          options: []) else { return [] }
        for case let url as URL in walker {
            if skipped.contains(url.lastPathComponent) {
                walker.skipDescendants()
                continue
            }
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            let path = String(url.standardizedFileURL.path.dropFirst(root.count + 1))
            if values.isSymbolicLink == true { throw ManifestError("\(path): symlinks aren't accepted") }
            if values.isRegularFile == true { out.append((path, url)) }
        }
        return out.sorted { $0.0 < $1.0 }
    }
}
