import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import SlashlightKit

enum FilePreview: Equatable {
    case text(String, markdown: Bool, truncated: Bool)
    case image(NSImage)
    case none

    static let textLimit = 64 * 1024
    static let imageSide: CGFloat = 900

    static func load(_ url: URL) -> FilePreview {
        guard !url.hasDirectoryPath else { return .none }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if let type, type.conforms(to: .image), let image = thumbnail(url) { return .image(image) }
        if let type, type.conforms(to: .pdf) || type.conforms(to: .archive) || type.conforms(to: .audiovisualContent) { return .none }
        return text(url, type: type)
    }

    static func text(_ url: URL, type: UTType?) -> FilePreview {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .none }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: textLimit + 1) else { return .none }
        guard let decoded = decode(data.prefix(textLimit)) else { return .none }
        let markdown = type?.conforms(to: UTType("net.daringfireball.markdown") ?? .plainText) == true
            || ["md", "markdown", "mdown"].contains(url.pathExtension.lowercased())
        return .text(decoded, markdown: markdown, truncated: data.count > textLimit)
    }

    static func decode(_ data: Data) -> String? {
        if data.isEmpty { return "" }
        if data.prefix(8192).contains(0) { return nil }
        if let s = String(data: data, encoding: .utf8) { return s }
        for cut in 1...3 where data.count > cut {
            if let s = String(data: data.dropLast(cut), encoding: .utf8) { return s }
        }
        let control = data.prefix(8192).filter { $0 < 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D && $0 != 0x0C }
        guard control.count * 100 < max(data.prefix(8192).count, 1) else { return nil }
        return String(data: data, encoding: .isoLatin1)
    }

    static func thumbnail(_ url: URL) -> NSImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(thumbnail)
    }

    static func thumbnail(_ source: CGImageSource) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: imageSide,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

struct LoadedPreview {
    let content: FilePreview
    let info: [String]

    static func load(_ preview: ItemPreview) -> LoadedPreview {
        switch preview {
        case .file(let url):
            let content = FilePreview.load(url)
            let i = FileInfo.load(url, preview: content)
            return LoadedPreview(content: content, info: [i.kind, i.dimensions, i.size, i.modified].compactMap { $0 })
        case .text(let text):
            let lines = text.reduce(1) { $1.isNewline ? $0 + 1 : $0 }
            let clipped = String(text.prefix(FilePreview.textLimit))
            return LoadedPreview(content: .text(clipped, markdown: false, truncated: clipped.count < text.count),
                                 info: ["Text", "\(text.count.formatted()) characters", lines == 1 ? "1 line" : "\(lines.formatted()) lines"])
        case .image(let data):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = FilePreview.thumbnail(source) else {
                return LoadedPreview(content: .none, info: ["Image"])
            }
            var info = ["Image"]
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
                info.append("\(w) × \(h)")
            }
            info.append(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
            return LoadedPreview(content: .image(image), info: info)
        }
    }
}

struct FileInfo: Equatable {
    var kind: String
    var size: String?
    var modified: String?
    var dimensions: String?

    static func load(_ url: URL, preview: FilePreview) -> FileInfo {
        let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .contentModificationDateKey])
        var info = FileInfo(kind: values?.localizedTypeDescription ?? (url.hasDirectoryPath ? "Folder" : "Document"))
        if let bytes = values?.fileSize { info.size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
        if url.hasDirectoryPath, let n = try? FileManager.default.contentsOfDirectory(atPath: url.path).count {
            info.size = n == 1 ? "1 item" : "\(n) items"
        }
        if let date = values?.contentModificationDate {
            info.modified = date.formatted(date: .abbreviated, time: .shortened)
        }
        if case .image = preview, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            info.dimensions = "\(w) × \(h)"
        }
        return info
    }
}

struct PreviewPane: View {
    let preview: ItemPreview
    let key: String
    var fit = false

    @State private var loaded: (key: String, preview: LoadedPreview)?

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Theme.divider).frame(height: 1)
            footer
        }
        .background(Theme.detail)
        .task(id: key) {
            let preview = preview
            let result = await Task.detached(priority: .userInitiated) { LoadedPreview.load(preview) }.value
            guard !Task.isCancelled else { return }
            loaded = (key, result)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let loaded, loaded.key == key {
            switch loaded.preview.content {
            case .image(let image):
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(14)
            case .text(let text, let markdown, let truncated):
                TextPreview(text: text, markdown: markdown, truncated: truncated, fit: fit)
                    .id(key)
            case .none:
                placeholder
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if case .file(let url) = preview {
            VStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 96, height: 96)
                Text(url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        } else {
            Text("No preview").font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    private var footer: some View {
        Text((loaded?.key == key ? loaded?.preview.info : nil)?.joined(separator: " · ") ?? "")
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(height: 28)
    }
}

private struct TextPreview: View {
    let text: String
    let markdown: Bool
    let truncated: Bool
    var fit = false

    private var rendered: AttributedString {
        guard markdown else { return AttributedString(text) }
        var out = AttributedString()
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { out += AttributedString("\n") }
            let level = line.prefix { $0 == "#" }.count
            let heading = (1...6).contains(level) && line.dropFirst(level).first == " "
            let body = heading ? String(line.dropFirst(level + 1)) : String(line)
            var part = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(body)
            if heading { part.font = .system(size: [17, 15, 13, 12, 12, 12][level - 1], weight: .semibold) }
            out += part
        }
        return out
    }

    var body: some View {
        if fit {
            text_
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        } else {
            ScrollView { text_ }
        }
    }

    private var text_: some View {
        VStack(alignment: .leading, spacing: 8) {
            if text.isEmpty {
                Text("Empty").foregroundStyle(Theme.secondary)
            } else {
                Text(rendered)
                    .font(markdown ? .system(size: 12) : .system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
            }
            if truncated && !fit {
                Text("Preview shows the first 64 KB").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}
