import AppKit

@MainActor
enum EditMenu {
    static let menu: NSMenu = {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())
        let emoji = menu.addItem(withTitle: "Emoji & Symbols", action: #selector(NSApplication.orderFrontCharacterPalette(_:)), keyEquivalent: " ")
        emoji.keyEquivalentModifierMask = [.control, .command]
        return menu
    }()

    static func perform(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let chars = event.charactersIgnoringModifiers ?? ""
        menu.update()
        guard let index = menu.items.firstIndex(where: { item in
            guard !item.keyEquivalent.isEmpty, item.isEnabled else { return false }
            let shifted = item.keyEquivalent != item.keyEquivalent.lowercased()
            return item.keyEquivalentModifierMask.intersection([.command, .control, .option]) == flags
                && item.keyEquivalent.lowercased() == chars.lowercased()
                && shifted == event.modifierFlags.contains(.shift)
        }) else { return false }
        menu.performActionForItem(at: index)
        return true
    }
}
