import CryptoKit
import Foundation

enum ExtensionFingerprint {
    static func of(folder: URL) throws -> String {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey], options: []) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        var lines: [String] = []
        for case let url as URL in walker {
            guard url.lastPathComponent != ".DS_Store" else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            if values.isSymbolicLink == true {
                let target = try fm.destinationOfSymbolicLink(atPath: url.path)
                lines.append(relative + "\0link:" + target)
                walker.skipDescendants()
            } else if values.isRegularFile == true {
                let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
                lines.append(relative + "\0" + hex(digest))
            }
        }
        return hex(SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8)))
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: [String: (signature: String, hash: String)] = [:]

    static func cached(folder: URL) throws -> (hash: String, reused: Bool) {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let signature = try self.signature(root)
        if let hit = lock.withLock({ memo[root.path] }), hit.signature == signature { return (hit.hash, true) }
        let hash = try of(folder: root)
        lock.withLock { memo[root.path] = (signature, hash) }
        return (hash, false)
    }

    private static func signature(_ root: URL) throws -> String {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .attributeModificationDateKey, .fileResourceIdentifierKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: []) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        var lines: [String] = []
        for case let url as URL in walker {
            let v = try url.resourceValues(forKeys: Set(keys))
            if v.isSymbolicLink == true { walker.skipDescendants() }
            let id = v.fileResourceIdentifier.map { "\($0)" } ?? ""
            lines.append([url.path, "\(v.fileSize ?? -1)", "\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)",
                          "\(v.attributeModificationDate?.timeIntervalSince1970 ?? 0)", id].joined(separator: "\0"))
        }
        return lines.sorted().joined(separator: "\n")
    }

    static func of(file: URL) throws -> String {
        hex(SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
