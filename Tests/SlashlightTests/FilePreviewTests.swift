import AppKit
import Foundation
import Testing
@testable import Slashlight
import SlashlightKit

@Suite("File preview")
struct FilePreviewTests {
    private func write(_ name: String, _ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @Test func markdownIsText() throws {
        let url = try write("notes.md", Data("# Title\n**bold**".utf8))
        #expect(FilePreview.load(url) == .text("# Title\n**bold**", markdown: true, truncated: false))
    }

    @Test func codeWithUnknownExtensionIsText() throws {
        let url = try write("main.zig", Data("const std = @import(\"std\");".utf8))
        guard case .text(_, let markdown, _) = FilePreview.load(url) else { Issue.record("not text"); return }
        #expect(!markdown)
    }

    @Test func binaryHasNoPreview() throws {
        let url = try write("blob.bin", Data([0x00, 0x01, 0x02, 0xFF, 0x00]))
        #expect(FilePreview.load(url) == .none)
    }

    @Test func largeTextIsTruncatedWithoutBreakingUTF8() throws {
        let body = String(repeating: "é", count: FilePreview.textLimit)
        let url = try write("big.txt", Data(body.utf8))
        guard case .text(let text, _, let truncated) = FilePreview.load(url) else { Issue.record("not text"); return }
        #expect(truncated)
        #expect(text.allSatisfy { $0 == "é" })
    }

    @Test func pngIsImage() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let url = try write("pic.png", rep.representation(using: .png, properties: [:])!)
        let preview = FilePreview.load(url)
        guard case .image = preview else { Issue.record("not image"); return }
        #expect(FileInfo.load(url, preview: preview).dimensions == "4 × 3")
    }

    @Test func clipboardTextShowsCounts() {
        let loaded = LoadedPreview.load(.text("one\ntwo\nthree"))
        #expect(loaded.content == .text("one\ntwo\nthree", markdown: false, truncated: false))
        #expect(loaded.info == ["Text", "13 characters", "3 lines"])
    }

    @Test func clipboardImageDataShowsSize() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 5, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let loaded = LoadedPreview.load(.image(rep.representation(using: .png, properties: [:])!))
        guard case .image = loaded.content else { Issue.record("not image"); return }
        #expect(loaded.info.contains("5 × 2"))
    }

    @Test @MainActor func clipboardEntriesPreviewByKind() {
        let text = ClipEntry(date: Date(), kind: .text, text: "hi", items: [], fingerprint: "t")
        let files = ClipEntry(date: Date(), kind: .files, text: "/tmp/a.txt\n/tmp/b.txt", items: [], fingerprint: "f")
        guard case .text("hi") = ClipboardExtension.preview(text) else { Issue.record("text"); return }
        guard case .file(let url) = ClipboardExtension.preview(files) else { Issue.record("file"); return }
        #expect(url.path == "/tmp/a.txt")
    }
}
