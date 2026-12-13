import AppKit
import Testing
@testable import Slashlight

@Suite("Hotkey recorder clicks")
@MainActor
struct RecorderClickTests {
    @Test func aClickOnTheRecorderIsItsOwn() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true)
        let recorder = NSView(frame: NSRect(x: 50, y: 50, width: 100, height: 30))
        window.contentView?.addSubview(recorder)
        #expect(RecorderAnchor.lands(on: recorder, window: window, at: NSPoint(x: 60, y: 60)))
        #expect(!RecorderAnchor.lands(on: recorder, window: window, at: NSPoint(x: 10, y: 10)))
        #expect(!RecorderAnchor.lands(on: recorder, window: NSWindow(), at: NSPoint(x: 60, y: 60)))
        #expect(!RecorderAnchor.lands(on: nil, window: window, at: NSPoint(x: 60, y: 60)))
    }
}
