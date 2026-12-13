import Compression
import Foundation
import SlashlightManifest

public enum CatalogPack {
    public struct Packed: Equatable {
        public let sha256: String
        public let size: Int
    }

    @discardableResult
    public static func pack(_ folder: URL, to zip: URL) throws -> Packed {
        let data = try archive(folder)
        try data.write(to: zip, options: .atomic)
        return Packed(sha256: CatalogSigning.sha256(data), size: data.count)
    }

    public struct Entry: Equatable {
        public let name: String
        public let content: Data
        public let mode: UInt32

        public init(name: String, content: Data, mode: UInt32) {
            self.name = name
            self.content = content
            self.mode = mode
        }
    }

    public static func archive(_ folder: URL) throws -> Data {
        let files = try CatalogRules.files(in: folder)
        var directories = Set<String>()
        for f in files {
            var parts = f.path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                directories.insert(parts.joined(separator: "/") + "/")
                parts = parts.dropLast()
            }
        }
        var entries = directories.sorted().map { Entry(name: $0, content: Data(), mode: 0o040755) }
        for f in files {
            let attrs = try FileManager.default.attributesOfItem(atPath: f.url.path)
            let perm = (attrs[.posixPermissions] as? NSNumber)?.uint32Value ?? 0o644
            entries.append(Entry(name: f.path, content: try Data(contentsOf: f.url), mode: 0o100000 | (perm & 0o111 != 0 ? 0o755 : 0o644)))
        }
        return archive(entries: entries)
    }

    public static func archive(entries: [Entry]) -> Data {
        var body = Data()
        var central = Data()
        for e in entries {
            let name = Data(e.name.utf8)
            let crc = crc32(e.content)
            let deflated = deflate(e.content)
            let (method, stored): (UInt16, Data) = deflated.map { $0.count < e.content.count ? (8, $0) : (0, e.content) } ?? (0, e.content)
            let offset = UInt32(body.count)
            var local = Data()
            local.append(le32: 0x04034b50)
            local.append(le16: 20)
            local.append(le16: 0x0800)
            local.append(le16: method)
            local.append(le16: 0)
            local.append(le16: 0x0021)
            local.append(le32: crc)
            local.append(le32: UInt32(stored.count))
            local.append(le32: UInt32(e.content.count))
            local.append(le16: UInt16(name.count))
            local.append(le16: 0)
            body.append(local)
            body.append(name)
            body.append(stored)
            central.append(le32: 0x02014b50)
            central.append(le16: 0x031E)
            central.append(le16: 20)
            central.append(le16: 0x0800)
            central.append(le16: method)
            central.append(le16: 0)
            central.append(le16: 0x0021)
            central.append(le32: crc)
            central.append(le32: UInt32(stored.count))
            central.append(le32: UInt32(e.content.count))
            central.append(le16: UInt16(name.count))
            central.append(le16: 0)
            central.append(le16: 0)
            central.append(le16: 0)
            central.append(le16: 0)
            central.append(le32: e.mode << 16)
            central.append(le32: offset)
            central.append(name)
        }
        let centralOffset = UInt32(body.count)
        body.append(central)
        body.append(le32: 0x06054b50)
        body.append(le16: 0)
        body.append(le16: 0)
        body.append(le16: UInt16(entries.count))
        body.append(le16: UInt16(entries.count))
        body.append(le32: UInt32(central.count))
        body.append(le32: centralOffset)
        body.append(le16: 0)
        return body
    }

    public struct Listed: Equatable {
        public let name: String
        public let mode: UInt32
        public let size: Int
    }

    public static func listing(_ zip: Data) throws -> [Listed] {
        let bytes = [UInt8](zip)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        let bad = ManifestError("not a zip file")
        guard bytes.count >= 22 else { throw bad }
        var end = bytes.count - 22
        while end >= max(0, bytes.count - 22 - 65535), u32(end) != 0x06054b50 { end -= 1 }
        guard end >= 0, u32(end) == 0x06054b50 else { throw bad }
        let count = u16(end + 10)
        guard u16(end + 8) == count, u16(end + 4) == 0, u16(end + 6) == 0 else { throw bad }
        var at = u32(end + 16)
        var out: [Listed] = []
        for _ in 0..<count {
            guard at + 46 <= bytes.count, u32(at) == 0x02014b50 else { throw bad }
            let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32)
            guard at + 46 + nameLength <= bytes.count else { throw bad }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            let local = u32(at + 42)
            guard local + 30 <= bytes.count, u32(local) == 0x04034b50 else { throw bad }
            let localNameLength = u16(local + 26)
            guard local + 30 + localNameLength <= bytes.count,
                  Array(bytes[(local + 30)..<(local + 30 + localNameLength)]) == Array(bytes[(at + 46)..<(at + 46 + nameLength)]) else { throw bad }
            out.append(Listed(name: name, mode: UInt32(u32(at + 38)) >> 16, size: u32(at + 24)))
            at += 46 + nameLength + extra + comment
        }
        return out
    }

    private static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 1024
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == 0 ? nil : out.prefix(written)
    }

    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}

extension Data {
    mutating func append(le16 v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func append(le32 v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
