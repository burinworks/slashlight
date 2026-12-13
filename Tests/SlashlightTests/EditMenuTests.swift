import AppKit
import Testing
@testable import Slashlight

@Suite("Edit menu")
@MainActor
struct EditMenuTests {
    @Test(arguments: [("z", "undo:"), ("Z", "redo:"), ("x", "cut:"), ("c", "copy:"), ("v", "paste:"), ("a", "selectAll:")])
    func standardKeysReachTheResponderChain(key: String, action: String) throws {
        let item = try #require(EditMenu.menu.items.first { $0.keyEquivalent == key })
        #expect(item.action == Selector((action)))
        #expect(item.target == nil)
        #expect(item.keyEquivalentModifierMask == .command)
    }

    @Test func emojiPickerIsThere() {
        #expect(EditMenu.menu.items.contains { $0.action == #selector(NSApplication.orderFrontCharacterPalette(_:)) })
    }
}

@Suite("Edit menu routing")
@MainActor
struct EditMenuRoutingTests {
    private func key(_ chars: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
    }

    @Test func nothingToEditLetsTheKeyThrough() {
        #expect(!EditMenu.perform(key("c")))
    }

    @Test func otherKeysAreNotEditing() {
        #expect(!EditMenu.perform(key("k")))
    }
}
