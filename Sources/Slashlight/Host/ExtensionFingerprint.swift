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

    static func of(file: URL) throws -> String {
        hex(SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
