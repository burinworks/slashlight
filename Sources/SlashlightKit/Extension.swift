import AppKit

@MainActor
open class Extension {
    public init() {}

    public private(set) var context: ExtensionContext!

    open var manifest: Manifest { fatalError("\(type(of: self)) must override `manifest`") }

    open var triggers: [Trigger] { [] }

    open var permissions: [Permission] { [] }

    open var hotkeys: [HotkeyAction] { [] }

    public final func start(context: ExtensionContext) async {
        self.context = context
        await activate(context: context)
    }

    open func activate(context: ExtensionContext) async {}
    open func deactivate() async {}

    open func panelWillOpen() {}

    open func search(_ query: Query) async throws -> [Section] { [] }

    open func rootView() -> ListView? {
        ListView(title: manifest.title, icon: manifest.icon, placeholder: "Search \(manifest.title)…") { [unowned self] query in
            try await self.search(query)
        }
    }

    open func recentItem(id: String, title: String) async -> Item? {
        for text in [title, ""] {
            let sections = (try? await search(Query(text: text, mode: .scoped))) ?? []
            if let item = sections.lazy.flatMap(\.items).first(where: { $0.id == id }) { return item }
        }
        return nil
    }
}

public struct Manifest {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var icon: Icon
    public var version: String
    public var author: String?
    public var recents: RecentsMode

    public init(id: String, title: String, subtitle: String? = nil, icon: Icon, version: String = "1.0", author: String? = nil,
                recents: RecentsMode = .wholeExtension) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.version = version
        self.author = author
        self.recents = recents
    }
}

public enum RecentsMode: String, Sendable {
    case actions
    case wholeExtension = "extension"
    case hidden = "none"
}

public enum Trigger: Equatable {
    case defaultSearch
    case prefix(String)
    case command(String)
    case commands
}

public enum Permission: String, CaseIterable {
    case accessibility
    case screenRecording
    case automation
}

public struct HotkeyAction {
    public enum Scope: String, Sendable, CaseIterable {
        case global
        case local
    }

    public var id: String
    public var title: String
    public var scope: Scope
    public var defaultShortcut: Shortcut?
    public var icon: Icon?
    public var run: @MainActor (Shortcut) async throws -> Outcome
    public private(set) var itemActionID: String?

    public init(id: String, title: String, scope: Scope, default shortcut: Shortcut? = nil, icon: Icon? = nil,
                run: @escaping @MainActor (Shortcut) async throws -> Outcome) {
        self.icon = icon
        self.id = id
        self.title = title
        self.scope = scope
        self.defaultShortcut = shortcut
        self.run = run
    }

    public static func itemAction(_ id: String, title: String, default shortcut: Shortcut?) -> HotkeyAction {
        var a = HotkeyAction(id: "item:\(id)", title: title, scope: .local, default: shortcut) { _ in .stay }
        a.itemActionID = id
        return a
    }
}
