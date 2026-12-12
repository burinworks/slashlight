import Foundation

public struct ExtensionPermissions: Equatable, Codable {
    public enum Network: Equatable, Codable {
        case none
        case any
        case hosts([String])
    }

    public var network: Network = .none
    public var read: [URL] = []
    public var write: [URL] = []
    public var defaultSearch = false
    public var background = false
    public var subprocesses = false
    public var open = false

    public struct Invalid: LocalizedError, Equatable {
        public let errorDescription: String?
        public init(_ message: String) { errorDescription = message }
    }

    public static let neverAllowed = [
        "Library", ".ssh", ".gnupg", ".aws", ".azure", ".config/gh", ".config/gcloud", ".docker", ".kube",
        ".netrc", ".git-credentials", ".npmrc", ".pypirc", ".password-store", ".zsh_history", ".bash_history",
        ".local/share/keyrings",
    ]

    public static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL }

    public static func folder(_ raw: String) throws -> URL {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard TextRules.isPlain(raw) else { throw Invalid("\(raw.debugDescription): remove line breaks and invisible or direction-changing characters") }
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

    public struct FileBlock: Codable, Equatable {
        public struct Files: Codable, Equatable {
            public var read: [String]?
            public var write: [String]?

            public init(read: [String]? = nil, write: [String]? = nil) {
                self.read = read
                self.write = write
            }
        }

        public enum NetworkValue: Codable, Equatable {
            case any
            case hosts([String])

            public init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let s = try? c.decode(String.self) {
                    guard s == "any" else { throw Invalid("network: use \"any\" or a list of hosts") }
                    self = .any
                } else {
                    self = .hosts(try c.decode([String].self))
                }
            }

            public func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                switch self {
                case .any: try c.encode("any")
                case .hosts(let h): try c.encode(h)
                }
            }
        }

        public var network: NetworkValue?
        public var files: Files?
        public var defaultSearch: Bool?
        public var background: Bool?
        public var subprocesses: Bool?
        public var open: Bool?

        public init(network: NetworkValue? = nil, files: Files? = nil, defaultSearch: Bool? = nil, background: Bool? = nil,
                    subprocesses: Bool? = nil, open: Bool? = nil) {
            self.network = network
            self.files = files
            self.defaultSearch = defaultSearch
            self.background = background
            self.subprocesses = subprocesses
            self.open = open
        }
    }

    public init() {}

    public init(_ block: FileBlock?) throws {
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

    public static func host(_ raw: String) throws -> String {
        let h = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let bare = h.hasPrefix("*.") ? String(h.dropFirst(2)) : h
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        let labels = bare.split(separator: ".", omittingEmptySubsequences: false)
        let ok = bare.count <= 253 && labels.count >= 2
            && labels.allSatisfy { l in (1...63).contains(l.count) && l.allSatisfy(allowed.contains) && l.first != "-" && l.last != "-" }
            && labels.last!.allSatisfy(\.isLetter)
        guard ok else { throw Invalid("network: \(raw.debugDescription) isn't a host name (use plain ASCII like api.example.com)") }
        return h
    }

    public init(scriptHeaders meta: [String: String]) throws {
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

    public static func scriptHeaders(_ source: String) -> [String: String] {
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

    public var summary: [String] { lines.map(\.text) }

    public var lines: [PermissionLine] {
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

    public static let standardFolders: Set<String> = ["Downloads", "Documents", "Desktop", "Pictures", "Movies", "Music"]

    public static func folderName(_ url: URL) -> String {
        let relative = url.path.hasPrefix(home.path + "/") ? String(url.path.dropFirst(home.path.count + 1)) : url.path
        if standardFolders.contains(relative) { return relative }
        return url.path.hasPrefix(home.path + "/") ? "~/" + relative : url.path
    }

    public static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    public var isEmpty: Bool { self == ExtensionPermissions() }

    public func adding(beyond old: ExtensionPermissions) -> ExtensionPermissions {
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

    public func isSubset(of other: ExtensionPermissions) -> Bool { adding(beyond: other).isEmpty }
}

public enum Risk: Equatable { case high, medium, low }

public struct PermissionLine: Equatable {
    public enum Key: String, Equatable, CaseIterable { case networkAny, defaultSearch, subprocesses, open, write, networkHosts, read, background }
    public let key: Key
    public let text: String
    public let risk: Risk

    public init(key: Key, text: String, risk: Risk) {
        self.key = key
        self.text = text
        self.risk = risk
    }
}
