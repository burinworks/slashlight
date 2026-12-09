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

    public static func archive(_ folder: URL) throws -> Data {
        var body = Data()
        var central = Data()
        let files = try CatalogRules.files(in: folder)
        var directories = Set<String>()
        for f in files {
            var parts = f.path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                directories.insert(parts.joined(separator: "/") + "/")
                parts = parts.dropLast()
            }
        }
        var entries: [(name: String, content: Data, mode: UInt32)] = directories.sorted().map { ($0, Data(), 0o040755) }
        for f in files {
            let attrs = try FileManager.default.attributesOfItem(atPath: f.url.path)
            let perm = (attrs[.posixPermissions] as? NSNumber)?.uint32Value ?? 0o644
            entries.append((f.path, try Data(contentsOf: f.url), 0o100000 | (perm & 0o111 != 0 ? 0o755 : 0o644)))
        }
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
