import Foundation

struct Sandbox {
    var permissions: ExtensionPermissions
    var ownFolder: URL?
    var scriptFolder: URL?
    var dataFolder: URL
    var tempFolder: URL
    var proxyPort: UInt16?

    static let executable = URL(fileURLWithPath: "/usr/bin/sandbox-exec")

    static let privacyFolders = ["Documents", "Desktop", "Downloads"]

    var needsSlashlightsFolderAccess: Bool {
        let home = ExtensionPermissions.home.path
        return (permissions.read + permissions.write).contains { url in
            Self.privacyFolders.contains { url.path == home + "/" + $0 || url.path.hasPrefix(home + "/" + $0 + "/") }
        }
    }

    static var userDarwinFolder: URL {
        URL(fileURLWithPath: realPath(NSTemporaryDirectory())).deletingLastPathComponent()
    }

    static func realPath(_ path: String) -> String {
        if let r = realpath(path, nil) {
            defer { free(r) }
            return String(cString: r)
        }
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent().path
        guard parent != path, parent != "/" else { return path }
        return (realPath(parent) as NSString).appendingPathComponent(url.lastPathComponent)
    }

    var profile: String {
        func path(_ url: URL) -> String { Self.quote(Self.realPath(url.path)) }
        func subpaths(_ urls: [URL]) -> String { urls.map { "(subpath \(path($0)))" }.joined(separator: " ") }
        let home = ExtensionPermissions.home
        var p = [
            "(version 1)",
            "(allow default)",
            "(deny file-read-data file-write* (subpath \(path(home))) (subpath \(path(Self.userDarwinFolder))))",
            "(deny file-write* (subpath \"/\"))",
            "(allow file-write* (subpath \"/dev\") (subpath \"/private/tmp\") (subpath \"/private/var/tmp\"))",
        ]
        let readable = permissions.read + permissions.write
        if !readable.isEmpty { p.append("(allow file-read-data \(subpaths(readable)))") }
        if !permissions.write.isEmpty { p.append("(allow file-write* \(subpaths(permissions.write)))") }
        let never = ExtensionPermissions.neverAllowed.map { home.appendingPathComponent($0) }
        p.append("(deny file-read-data file-write* \(subpaths(never)))")
        p.append("(allow file-read-data file-write* \(subpaths([dataFolder, tempFolder])))")
        let readOnly = [ownFolder, scriptFolder].compactMap { $0 }
        if !readOnly.isEmpty { p.append("(allow file-read-data \(subpaths(readOnly)))") }

        switch permissions.network {
        case .none: p.append("(deny network*)")
        case .any: break
        case .hosts:
            if let proxyPort {
                p.append("(deny network*)")
                p.append("(allow network-outbound (remote tcp \"localhost:\(proxyPort)\"))")
            } else {
                p.append("(deny network*)")
            }
        }
        if !permissions.subprocesses { p.append("(deny process-fork)") }
        let services = ["com.apple.pasteboard.1", "com.apple.SecurityServer", "com.apple.securityd.xpc",
                        "com.apple.coreservices.appleevents", "com.apple.windowserver.active", "com.apple.windowserver",
                        "com.apple.tccd", "com.apple.replayd"]
        p.append("(deny mach-lookup " + services.map { "(global-name \(Self.quote($0)))" }.joined(separator: " ")
                 + " (global-name-regex #\"^com\\.apple\\.screencapture\") (local-name \"com.apple.axserver\"))")
        p.append("(deny device-camera)")
        p.append("(deny device-microphone)")
        if !permissions.open { p.append("(deny lsopen)") }
        p.append("(deny appleevent-send)")
        p.append("(deny job-creation)")
        return p.joined(separator: "\n")
    }

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func prepare() {
        for url in [dataFolder, tempFolder] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static func folders(extensionID id: String) -> (data: URL, temp: URL) {
        let safe = id.replacingOccurrences(of: "/", with: "-")
        return (Paths.support.appendingPathComponent("ExtensionData", isDirectory: true).appendingPathComponent(safe, isDirectory: true),
                URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                    .appendingPathComponent("Slashlight Extensions", isDirectory: true).appendingPathComponent(safe, isDirectory: true))
    }
}
