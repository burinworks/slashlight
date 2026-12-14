import SlashlightKit

enum BuiltIns {
    @MainActor
    static func all() -> [Extension] {
        [CalculatorExtension(), AppsExtension(), FilesExtension(), SystemCommandsExtension(), CommandsExtension(),
         ClipboardExtension(), SnippetsExtension(), EmojiExtension(), WindowManagementExtension(), WindowSwitcherExtension(),
         TerminalExtension(), InsightsExtension(), WebSearchExtension(), StoreExtension()]
    }
}
