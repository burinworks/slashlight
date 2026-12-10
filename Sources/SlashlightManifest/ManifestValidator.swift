import Foundation

public struct FileManifest: Codable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var icon: String?
    public var version: String?
    public var author: String?
    public var triggers: [String]
    public var recents: String?
    public var exec: [String]
    public var permissions: ExtensionPermissions.FileBlock?
    public var why: [String: String]?
    public var hotkeys: [FileHotkey]?

    public init(id: String, title: String, subtitle: String? = nil, icon: String? = nil, version: String? = nil, author: String? = nil,
                triggers: [String], recents: String? = nil, exec: [String], permissions: ExtensionPermissions.FileBlock? = nil,
                why: [String: String]? = nil, hotkeys: [FileHotkey]? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.version = version
        self.author = author
        self.triggers = triggers
        self.recents = recents
        self.exec = exec
        self.permissions = permissions
        self.why = why
        self.hotkeys = hotkeys
    }
}

public struct FileHotkey: Codable, Equatable {
    public var id: String
    public var title: String
    public var scope: String
    public var `default`: String?

    public init(id: String, title: String, scope: String, default: String? = nil) {
        self.id = id
        self.title = title
        self.scope = scope
        self.default = `default`
    }
}

public struct ValidatedManifest {
    public let manifest: FileManifest
    public let permissions: ExtensionPermissions
}

public struct ManifestError: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum ManifestValidator {
    public static let idCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-_.")

    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { idCharacters.contains($0) } && !id.hasPrefix(".")
    }

    public static func validate(_ file: FileManifest, reservedIDs: Set<String>) throws -> ExtensionPermissions {
        guard isValidID(file.id) else {
            throw ManifestError("id \"\(file.id)\": use lowercase letters, digits, - _ and .")
        }
        guard !reservedIDs.contains(file.id), file.id != "scripts" else {
            throw ManifestError("id \"\(file.id)\" is a built-in's id")
        }
        try TextRules.check(file.title, "title", max: 80)
        try file.subtitle.map { try TextRules.check($0, "subtitle", max: 200) }
        try file.author.map { try TextRules.check($0, "author", max: 80) }
        for (key, reason) in file.why ?? [:] {
            try TextRules.check(key, "why", max: 40)
            try TextRules.check(reason, "why.\(key)", max: 500)
        }
        for hk in file.hotkeys ?? [] { try TextRules.check(hk.title, "hotkey \(hk.id) title", max: 80) }
        let permissions = try ExtensionPermissions(file.permissions)
        if file.triggers.contains("default") && !permissions.defaultSearch {
            throw ManifestError("uses the default trigger without \"defaultSearch\": true in permissions")
        }
        return permissions
    }

    public static func validate(directory: URL, reservedIDs: Set<String>) throws -> ValidatedManifest {
        let data: Data
        do { data = try Data(contentsOf: directory.appendingPathComponent("manifest.json")) } catch {
            throw ManifestError("no manifest.json in \(directory.lastPathComponent)")
        }
        let file: FileManifest
        do { file = try JSONDecoder().decode(FileManifest.self, from: data) } catch {
            throw ManifestError("manifest.json can't be read: \(error.localizedDescription)")
        }
        let permissions = try validate(file, reservedIDs: reservedIDs)
        guard let exe = file.exec.first else { throw ManifestError("manifest has empty exec") }
        if !exe.hasPrefix("/") {
            let root = directory.standardizedFileURL.resolvingSymlinksInPath().path
            let target = directory.appendingPathComponent(exe).standardizedFileURL.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard target.path.hasPrefix(root + "/"), FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue else {
                throw ManifestError("exec \"\(exe)\" must be a file inside the extension's folder")
            }
        }
        return ValidatedManifest(manifest: file, permissions: permissions)
    }
}
