import AppKit
import CryptoKit
import Foundation
import Security

struct ClipEntry: Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case text, link, image, files }

    var id = UUID()
    var date: Date
    var source: String?
    var kind: Kind
    var text: String
    var items: [[String: Data]]
    var fingerprint: String
    var pixels: [Int]?

    var byteCount: Int { items.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    var fileURLs: [URL] {
        kind == .files ? text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } : []
    }

    var imageData: Data? {
        for item in items {
            for type in ClipboardCapture.imageTypes { if let d = item[type] { return d } }
        }
        return nil
    }
}

enum ClipboardCapture {
    static let imageTypes = ["public.png", "public.tiff", "public.jpeg", "public.heic", "com.compuserve.gif"]
    private static let essentialTypes: Set<String> = Set(imageTypes + [
        "public.utf8-plain-text", "public.rtf", "public.html", "public.file-url", "public.url",
    ])
    static let maxBytes = 50 * 1024 * 1024

    static func isSecret(_ pb: NSPasteboard) -> Bool {
        let types = pb.types ?? []
        return types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            || types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }

    static func capture(_ pb: NSPasteboard, source: String?, now: Date = Date()) -> ClipEntry? {
        guard !isSecret(pb), let pbItems = pb.pasteboardItems, !pbItems.isEmpty else { return nil }
        var items: [[String: Data]] = pbItems.map { item in
            var out: [String: Data] = [:]
            for type in item.types where !type.rawValue.contains("promise") {
                if let data = item.data(forType: type) { out[type.rawValue] = data }
            }
            return out
        }
        if total(items) > maxBytes { items = items.map { $0.filter { essentialTypes.contains($0.key) } } }
        guard total(items) <= maxBytes, items.contains(where: { !$0.isEmpty }) else { return nil }

        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let raw = pb.string(forType: .string) ?? plainText(pb) ?? ""
        let string = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = ClipEntry(date: now, source: source, kind: .text, text: "", items: items, fingerprint: "")
        if !files.isEmpty {
            entry.kind = .files
            entry.text = files.map(\.path).joined(separator: "\n")
            entry.fingerprint = "files:" + entry.text
        } else if !string.isEmpty {
            entry.kind = isLink(raw) ? .link : .text
            entry.text = raw
            entry.fingerprint = "text:" + hash(Data(raw.utf8))
        } else if let data = entry.imageData, let rep = NSBitmapImageRep(data: data) {
            entry.kind = .image
            entry.text = "Image"
            entry.pixels = [rep.pixelsWide, rep.pixelsHigh]
            entry.fingerprint = "image:" + hash(data)
        } else {
            return nil
        }
        return entry
    }

    static func restore(_ entry: ClipEntry, to pb: NSPasteboard) {
        pb.clearContents()
        let items: [NSPasteboardItem] = entry.items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        pb.writeObjects(items)
    }

    private static func plainText(_ pb: NSPasteboard) -> String? {
        for (type, kind) in [(NSPasteboard.PasteboardType.rtf, NSAttributedString.DocumentType.rtf), (.html, .html)] {
            if let data = pb.data(forType: type),
               let s = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil) {
                return s.string
            }
        }
        return nil
    }

    static func isLink(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.contains(" ") && (t.hasPrefix("http://") || t.hasPrefix("https://"))
    }

    private static func total(_ items: [[String: Data]]) -> Int { items.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

final class ClipboardVault: @unchecked Sendable {
    let directory: URL
    private let key: SymmetricKey
    private let queue = DispatchQueue(label: "dev.slashlight.clipboard-vault")

    init(directory: URL, key: SymmetricKey) {
        self.directory = directory
        self.key = key
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".clip") }

    func save(_ entry: ClipEntry) {
        queue.async { [self] in
            guard let plain = try? PropertyListEncoder.binary.encode(entry),
                  let sealed = try? AES.GCM.seal(plain, using: key).combined else { return }
            try? sealed.write(to: url(entry.id), options: [.atomic])
        }
    }

    func delete(_ ids: [UUID]) {
        queue.async { [self] in ids.forEach { try? FileManager.default.removeItem(at: url($0)) } }
    }

    func deleteAll() {
        queue.async { [self] in
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "clip" { try? FileManager.default.removeItem(at: f) }
        }
    }

    func loadAll() -> [ClipEntry] {
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "clip" }.compactMap { f -> ClipEntry? in
                guard let data = try? Data(contentsOf: f), let box = try? AES.GCM.SealedBox(combined: data),
                      let plain = try? AES.GCM.open(box, using: key) else { return nil }
                return try? PropertyListDecoder().decode(ClipEntry.self, from: plain)
            }
            .sorted { $0.date > $1.date }
        }
    }

    func flush() { queue.sync {} }

    static let service: String = {
        switch BuildInfo.channel {
        case .beta, .stable: return "dev.slashlight.clipboard"
        case .test, .pr: return "dev.slashlight.clipboard.test"
        case .local: return "dev.slashlight.clipboard.dev"
        }
    }()
    static let folder = "history"
    private static let isolatedKey = SymmetricKey(size: .bits256)

    static func keychainKey() -> SymmetricKey? {
        if DevSuite.isActive { return isolatedKey }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "history-key", kSecReturnData as String: true]
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: "history-key", kSecAttrLabel as String: "Slashlight clipboard history",
                                  kSecValueData as String: data]
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }
}

private extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return e
    }
}
