import Testing
import SlashlightKit
@testable import Slashlight

@Suite("Window switcher thumbnails")
@MainActor
struct WindowSwitcherTests {
    @Test func searchNeverStartsCaptures() async throws {
        let ext = WindowSwitcherExtension()
        var captures = 0
        ext.capture = { _ in captures += 1 }
        _ = try await ext.search(Query(text: "", mode: .scoped))
        _ = try await ext.search(Query(text: "a", mode: .scoped))
        #expect(captures == 0)
    }
}
