import Foundation

/// What an extension or script command says it needs (`permissions` in manifest.json, `@slashlight.*` header lines
/// in a script). Anything not listed here is blocked by the sandbox. See docs/extension-permissions.md.
struct ExtensionPermissions: Equatable, Codable {
    enum Network: Equatable, Codable {
        case none
        case any
        /// Until the filtering proxy ships, a host list lets the extension connect anywhere (rollout step 4).
        case hosts([String])
    }

    var network: Network = .none
    /// Absolute, validated folders.
    var read: [URL] = []
    var write: [URL] = []
    var defaultSearch = false
    var background = false
    var subprocesses = false
    /// Open apps, files and websites through Launch Services (`open`). An opened app runs outside the sandbox.
    var open = false

    struct Invalid: LocalizedError, Equatable {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Folders no permission can reach. Checked when a manifest is read, and denied again in the sandbox profile.
    static let neverAllowed = [
        "Library", ".ssh", ".gnupg", ".aws", ".azure", ".config/gh", ".config/gcloud", ".docker", ".kube",
        ".netrc", ".git-credentials", ".npmrc", ".pypirc", ".password-store", ".zsh_history", ".bash_history",
        ".local/share/keyrings",
    ]

    static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL }

    /// `~/Documents` → absolute URL, or why the folder can't be granted.
    static func folder(_ raw: String) throws -> URL {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.contains("*"), !text.contains("?") else { throw Invalid("\(raw): wildcards aren't allowed; name the folder") }
        let expanded = (text as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { throw Invalid("\(raw): use a path starting with ~/") }
        guard !expanded.split(separator: "/").contains("..") else { throw Invalid("\(raw): \"..\" isn't allowed") }
        let url = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        let home = home.path
        guard url.path.hasPrefix(home + "/") else {
            throw Invalid(url.path == home ? "\(raw): the whole home folder can't be granted" : "\(raw): only folders in your home folder can be granted")
        }
        let relative = String(url.path.dropFirst(home.count + 1))
        if let blocked = neverAllowed.first(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
            throw Invalid("\(raw): ~/\(blocked) is never shared with extensions")
        }
        return url
    }

    // MARK: manifest.json

    struct FileBlock: Codable, Equatable {
        struct Files: Codable, Equatable {
            var read: [String]?
            var write: [String]?
        }

        enum NetworkValue: Codable, Equatable {
            case any
            case hosts([String])

            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let s = try? c.decode(String.self) {
                    guard s == "any" else { throw Invalid("network: use \"any\" or a list of hosts") }
                    self = .any
                } else {
                    self = .hosts(try c.decode([String].self))
                }
            }

            func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                switch self {
                case .any: try c.encode("any")
                case .hosts(let h): try c.encode(h)
                }
            }
        }

        var network: NetworkValue?
        var files: Files?
        var defaultSearch: Bool?
        var background: Bool?
        var subprocesses: Bool?
        var open: Bool?
    }

    init() {}

    init(_ block: FileBlock?) throws {
        guard let block else { return }
        switch block.network {
        case nil: network = .none
        case .any: network = .any
        case .hosts(let hosts):
            let cleaned = try hosts.map(Self.host)
            network = cleaned.isEmpty ? .none : .hosts(cleaned)
        }
        write = try (block.files?.write ?? []).map(Self.folder)
        read = try (block.files?.read ?? []).map(Self.folder)
        defaultSearch = block.defaultSearch ?? false
        background = block.background ?? false
        subprocesses = block.subprocesses ?? false
        open = block.open ?? false
    }

    /// `api.example.com` or `*.example.com`.
    static func host(_ raw: String) throws -> String {
        let h = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let bare = h.hasPrefix("*.") ? String(h.dropFirst(2)) : h
        let ok = !bare.isEmpty && bare.contains(".") && !bare.contains("*")
            && bare.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        guard ok else { throw Invalid("network: \(raw) isn't a host name") }
        return h
    }

    // MARK: Script headers

    /// Raycast script commands have no manifest. `# @slashlight.network api.github.com`,
    /// `# @slashlight.files.read ~/Documents`, `# @slashlight.files.write ~/Notes`, `# @slashlight.open true`.
    /// A script always gets `subprocesses`, since a shell script runs other programs.
    init(scriptHeaders meta: [String: String]) throws {
        func list(_ key: String) -> [String] {
            (meta[key] ?? "").split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        }
        let net = list("network")
        if net == ["any"] { network = .any } else if !net.isEmpty { network = .hosts(try net.map(Self.host)) }
        write = try list("files.write").map(Self.folder)
        read = try list("files.read").map(Self.folder)
        open = meta["open"] == "true"
        subprocesses = true
    }

    /// `# @slashlight.network any` → ["network": "any"]
    static func scriptHeaders(_ source: String) -> [String: String] {
        var meta: [String: String] = [:]
        for raw in source.split(whereSeparator: \.isNewline).prefix(120) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") || line.hasPrefix("--") { line.removeFirst(2) } else if line.hasPrefix("#") { line.removeFirst() } else { continue }
            line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("@slashlight.") else { continue }
            let rest = line.dropFirst("@slashlight.".count)
            guard let space = rest.firstIndex(where: \.isWhitespace) else { continue }
            let key = String(rest[..<space])
            let value = rest[space...].trimmingCharacters(in: .whitespaces)
            meta[key] = meta[key].map { $0 + " " + value } ?? value
        }
        return meta
    }

    var summary: [String] { lines.map(\.text) }

    var lines: [PermissionLine] {
        var lines: [PermissionLine] = []
        if network == .any { lines.append(.init(key: .networkAny, text: "Connect to any website or server", risk: .high)) }
        if defaultSearch { lines.append(.init(key: .defaultSearch, text: "See everything you type in the search bar", risk: .high)) }
        if subprocesses { lines.append(.init(key: .subprocesses, text: "Run other programs on your Mac", risk: .high)) }
        if open { lines.append(.init(key: .open, text: "Open apps, files and websites (an app it opens runs outside the sandbox)", risk: .high)) }
        if !write.isEmpty { lines.append(.init(key: .write, text: "Change files in " + Self.list(write.map(Self.folderName)), risk: .medium)) }
        if case .hosts(let h) = network, !h.isEmpty { lines.append(.init(key: .networkHosts, text: "Connect to " + Self.list(h), risk: .medium)) }
        if !read.isEmpty { lines.append(.init(key: .read, text: "Read files in " + Self.list(read.map(Self.folderName)), risk: .medium)) }
        if background { lines.append(.init(key: .background, text: "Keep running when Slashlight is closed", risk: .low)) }
        return lines
    }

    static let standardFolders: Set<String> = ["Downloads", "Documents", "Desktop", "Pictures", "Movies", "Music"]

    static func folderName(_ url: URL) -> String {
        let relative = url.path.hasPrefix(home.path + "/") ? String(url.path.dropFirst(home.path.count + 1)) : url.path
        if standardFolders.contains(relative) { return relative }
        return url.path.hasPrefix(home.path + "/") ? "~/" + relative : url.path
    }

    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    var isEmpty: Bool { self == ExtensionPermissions() }

    func adding(beyond old: ExtensionPermissions) -> ExtensionPermissions {
        var extra = ExtensionPermissions()
        switch (network, old.network) {
        case (.any, .any), (.none, _): extra.network = .none
        case (.any, _): extra.network = .any
        case (.hosts, .any): extra.network = .none
        case (.hosts(let new), .hosts(let had)):
            let added = new.filter { !had.contains($0) }
            extra.network = added.isEmpty ? .none : .hosts(added)
        case (.hosts(let new), .none): extra.network = new.isEmpty ? .none : .hosts(new)
        }
        extra.read = read.filter { !old.read.contains($0) }
        extra.write = write.filter { !old.write.contains($0) }
        extra.defaultSearch = defaultSearch && !old.defaultSearch
        extra.background = background && !old.background
        extra.subprocesses = subprocesses && !old.subprocesses
        extra.open = open && !old.open
        return extra
    }

    func isSubset(of other: ExtensionPermissions) -> Bool { adding(beyond: other).isEmpty }
}

enum Risk: Equatable { case high, medium, low }

struct PermissionLine: Equatable {
    enum Key: String, Equatable, CaseIterable { case networkAny, defaultSearch, subprocesses, open, write, networkHosts, read, background }
    let key: Key
    let text: String
    let risk: Risk
}
