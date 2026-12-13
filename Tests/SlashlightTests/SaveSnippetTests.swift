import Testing
import SlashlightKit
@testable import Slashlight

@Suite("Save as Snippet")
@MainActor
struct SaveSnippetTests {
    @Test func saysSoWhenSnippetsIsOff() {
        guard case .hud(let message) = ClipboardExtension.saveSnippet(name: "n", text: "t", to: nil) else {
            Issue.record("expected a HUD"); return
        }
        #expect(message.contains("Snippets is off"))
    }

}
