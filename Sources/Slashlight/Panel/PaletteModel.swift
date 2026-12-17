import AppKit
import SlashlightKit

@MainActor
final class PaletteModel: ObservableObject {
    struct Screen {
        var view: ListView?
        var extensionID: String?
        var text = ""
        var selection = 0
        var filterIndex = 0
    }

    struct Row: Identifiable {
        let id: String
        let index: Int
        let item: Item
        let extensionID: String?
    }

    struct RenderedSection: Identifiable {
        let id: String
        let title: String
        var rows: [Row]
    }

    struct Hint: Identifiable {
        var id: String { keys + label }
        let keys: String
        let label: String
    }

    unowned let host: Host

    @Published private(set) var text = ""
    @Published private(set) var stack: [Screen] = [Screen()]
    @Published private(set) var sections: [RenderedSection] = []
    @Published var selection = 0
    @Published private(set) var filterIndex = 0
    @Published private(set) var isLoading = false
    @Published private(set) var rootFilters: [String] = []
    @Published var previewOn = true

    var holdModifier: Shortcut.Modifiers?

    private(set) var rows: [Row] = []
    private var unfiltered: [(String?, Section)] = []
    private var tasks: [Task<Void, Never>] = []
    private(set) var generation = 0
    private var lastMouse: NSPoint = .zero

    init(host: Host) { self.host = host }

    var current: Screen { stack[stack.count - 1] }
    var currentView: ListView? { current.view }
    var isGrid: Bool { if case .grid = currentView?.layout { return true } else { return false } }
    var gridColumns: Int { if case .grid(let c) = currentView?.layout { return c } else { return 1 } }
    var selectedRow: Row? { rows.indices.contains(selection) ? rows[selection] : nil }

    var showsPreview: Bool {
        guard embedded == nil, !isGrid else { return false }
        return currentView?.preview != nil || previewOn && rows.contains { $0.item.preview != nil }
    }
    var shownPreview: (key: String, content: ItemPreview, fit: Bool)? {
        guard showsPreview else { return nil }
        if let p = currentView?.preview { return (p.key, p.content, true) }
        guard let row = selectedRow, let p = row.item.preview else { return nil }
        return (row.id, p, false)
    }

    var filters: [String] { currentView?.filters ?? rootFilters }
    var activeFilter: String? {
        if let v = currentView { return v.filters.isEmpty ? nil : v.filters[filterIndex % v.filters.count] }
        return filterIndex == 0 || rootFilters.isEmpty ? nil : rootFilters[filterIndex % rootFilters.count]
    }

    var placeholder: String { currentView?.placeholder ?? "Search apps and files, / for commands, > for terminal" }

    private func dropped<S: Sequence>(_ screens: S) where S.Element == Screen {
        for screen in screens {
            if let view = screen.view, let ext = host.ext(screen.extensionID) as? ExternalExtension { ext.closed(view) }
        }
    }

    func reset() {
        cancelTasks()
        dropped(stack)
        stack = [Screen()]
        filterIndex = 0
        holdModifier = nil
        lastMouse = NSEvent.mouseLocation
        text = ""
        selection = 0
        search()
    }

    func resume() {
        cancelTasks()
        holdModifier = nil
        lastMouse = NSEvent.mouseLocation
        guard let i = stack.indices.first(where: { isStale(stack[$0]) }) else { return refresh() }
        dropped(stack[i...])
        stack.removeSubrange(i...)
        filterIndex = current.filterIndex
        text = current.text
        search(selecting: current.selection)
    }

    private func isStale(_ screen: Screen) -> Bool {
        guard let view = screen.view, let ext = host.ext(screen.extensionID) as? ExternalExtension else { return false }
        return ext.isStale(view)
    }

    func open(_ ext: Extension) {
        guard let view = ext.rootView() else { return }
        Recents.record(ext: ext.manifest.id, item: nil, mode: ext.manifest.recents)
        push(view, extensionID: ext.manifest.id)
    }

    func push(_ view: ListView, extensionID: String?) {
        stack[stack.count - 1].text = text
        stack[stack.count - 1].selection = selection
        stack[stack.count - 1].filterIndex = filterIndex
        stack.append(Screen(view: view, extensionID: extensionID))
        filterIndex = 0
        text = view.initialText
        search(selecting: view.initialSelection)
    }

    func showTerminal(_ session: TerminalSession) {
        TerminalManager.shared.shown(session)
        let isTerminal = EmbeddedScreen.of(currentView).map { e in TerminalManager.shared.sessions.contains { $0.embedded === e } } ?? false
        if isTerminal || EmbeddedScreen.of(currentView) != nil && current.extensionID == "terminal" {
            dropped([current])
            stack[stack.count - 1] = Screen(view: session.screen, extensionID: "terminal")
            text = ""
            search()
        } else {
            push(session.screen, extensionID: "terminal")
        }
    }

    var embedded: EmbeddedScreen? { EmbeddedScreen.of(currentView) }

    func pop() {
        guard stack.count > 1 else { return }
        dropped([stack.removeLast()])
        filterIndex = current.filterIndex
        text = current.text
        search(selecting: current.selection)
    }

    func back() {
        if stack.count > 1 { pop() } else { host.hide() }
    }

    func goHome() {
        dropped(stack)
        stack = [Screen()]
        filterIndex = 0
        text = ""
        search()
    }

    func openSettings() {
        host.hide()
        SettingsWindowController.shared.show()
    }

    func setText(_ value: String) {
        guard value != text else { return }
        text = value
        selection = 0
        search()
    }

    func refresh() { search(selecting: selection) }

    func search(selecting keep: Int = 0) {
        cancelTasks()
        generation += 1
        ranksRoot = false
        let gen = generation
        let text = self.text

        if let view = currentView {
            let ext = host.ext(current.extensionID)
            let filter = activeFilter
            isLoading = true
            tasks.append(Task {
                let results = (try? await view.search(Query(text: text, mode: .scoped, filter: filter))) ?? []
                guard gen == self.generation else { return }
                var parts: [(String?, Section)] = results.map { (ext?.manifest.id, $0) }
                if let ext { parts = self.permissionSections(for: ext) + parts }
                self.isLoading = false
                self.publish(parts, selecting: keep)
            })
            return
        }

        if text.isEmpty {
            publish(home(), selecting: keep)
            resolveRecents(gen: gen)
            return
        }

        if text.hasPrefix("/") {
            let cmd = String(text.dropFirst())
            let providers = host.extensions.filter { $0.triggers.contains(.commands) }
            if cmd.trimmingCharacters(in: .whitespaces).isEmpty {
                listCommands(providers, gen: gen, keep: keep)
                return
            }
            let query = Query(text: cmd, mode: .command)
            let entries = Self.slashMatches(cmd, in: host.extensions).map { ($0.manifest.id, Section("Extensions", [entryItem($0)])) }
            let ordered = providers.filter { $0.manifest.id == "commands" } + providers.filter { $0.manifest.id != "commands" }
            stream([], fixed: entries, after: ordered.map { Job(ext: $0, query: query) }, gen: gen, keep: keep)
            return
        }

        for ext in host.extensions {
            for case .prefix(let p) in ext.triggers where text.hasPrefix(p) {
                let rest = String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                stream(providers: [ext], query: Query(text: rest, mode: .prefix(p)), gen: gen, keep: keep)
                return
            }
        }

        let late: Set<String> = ["files", "web-search"]
        let defaults = host.extensions.filter { $0.triggers.contains(.defaultSearch) }
        let query = Query(text: text, mode: .default)
        let commandQuery = Query(text: text, mode: .command)
        let commandProviders = host.extensions.filter { $0.triggers.contains(.commands) && !$0.triggers.contains(.defaultSearch) }
        ranksRoot = true
        let entries: [(String?, Section)] = host.extensions
            .compactMap { ext -> (Int, Extension)? in
                guard ext.rootView() != nil,
                      let score = Fuzzy.score(text, [commandName(ext) ?? "", ext.manifest.title]), score >= Self.nameMatch else { return nil }
                return (score, ext)
            }
            .sorted { $0.0 > $1.0 }
            .map { (_, ext) in (ext.manifest.id, Section("Extensions", [entryItem(ext)])) }
            + Self.slashlightResults(text)
        stream(defaults.filter { !late.contains($0.manifest.id) }.map { Job(ext: $0, query: query) },
               fixed: entries,
               after: (text.count >= 2 ? commandProviders.map { Job(ext: $0, query: commandQuery, nameMatchesOnly: 3) } : [])
                   + defaults.filter { late.contains($0.manifest.id) }.map { Job(ext: $0, query: query) },
               gen: gen, keep: keep)
    }

    static func slashlightResults(_ text: String) -> [(String?, Section)] {
        guard text.trimmingCharacters(in: .whitespaces).count >= 3,
              let score = Fuzzy.score(text, ["\(BuildInfo.name) Settings", "Slashlight Settings", "Settings", "Preferences"]), score >= Self.nameMatch
        else { return [] }
        return [(nil, Section("Slashlight", [
            Item(id: "slashlight-settings", title: "\(BuildInfo.name) Settings", icon: .symbol("gearshape"),
                 primary: Action("Open Settings") { SettingsWindowController.shared.show(); return .close }),
        ]))]
    }

    private func listCommands(_ providers: [Extension], gen: Int, keep: Int) {
        isLoading = true
        tasks.append(Task {
            var all: [(ext: String, item: Item)] = []
            for ext in providers {
                let sections = (try? await ext.search(Query(text: "", mode: .command))) ?? []
                guard gen == self.generation, !Task.isCancelled else { return }
                all += sections.flatMap(\.items).map { (ext.manifest.id, $0) }
            }
            let recents = Recents.list
            let ordered = all.enumerated().sorted { a, b in
                let da = recents.lastUsed(ext: a.element.ext, item: a.element.item.id)
                let db = recents.lastUsed(ext: b.element.ext, item: b.element.item.id)
                switch (da, db) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.offset < b.offset
                }
            }
            self.isLoading = false
            self.publish(ordered.map { ($0.element.ext, Section("Commands", [$0.element.item])) }, selecting: keep)
        })
    }

    private static let nameMatch = 400

    private struct Job {
        let ext: Extension
        let query: Query
        var nameMatchesOnly: Int?
    }

    private func stream(providers: [Extension], query: Query, fixedAfter: [(String?, Section)] = [],
                        more: [Extension] = [], gen: Int, keep: Int) {
        stream(providers.map { Job(ext: $0, query: query) }, fixed: fixedAfter,
               after: more.map { Job(ext: $0, query: query) }, gen: gen, keep: keep)
    }

    private func stream(_ before: [Job], fixed: [(String?, Section)], after: [Job], gen: Int, keep: Int) {
        let all = before + after
        var parts = [[(String?, Section)]?](repeating: nil, count: all.count)
        let assemble = { () -> [(String?, Section)] in
            let head = parts.prefix(before.count).compactMap { $0 }.flatMap { $0 }
            let tail = parts.suffix(after.count).compactMap { $0 }.flatMap { $0 }
            return head + fixed + tail
        }
        publish(fixed, selecting: keep)
        isLoading = !all.isEmpty
        var remaining = all.count
        for (i, job) in all.enumerated() {
            tasks.append(Task {
                var results = (try? await job.ext.search(job.query)) ?? []
                guard gen == self.generation, !Task.isCancelled else { return }
                if let limit = job.nameMatchesOnly {
                    results = results.map { section in
                        var s = section
                        s.items = Array(section.items.filter { (Fuzzy.score(job.query.text, $0.title) ?? 0) >= Self.nameMatch }.prefix(limit))
                        return s
                    }
                }
                parts[i] = results.map { (job.ext.manifest.id, $0) }
                remaining -= 1
                self.isLoading = remaining > 0
                self.publish(assemble(), selecting: keep)
            })
        }
    }

    private var ranksRoot = false

    private func publish(_ parts: [(String?, Section)], selecting keep: Int) {
        var parts = parts
        if ranksRoot && currentView == nil && !text.isEmpty {
            let query = text
            parts = RootRanking.rank(parts, query: query, topHit: activeFilter == nil) {
                SearchMemory.shared.boost(query: query, key: $0)
            }
        }
        unfiltered = parts
        if currentView == nil && text.isEmpty { rootFilters = []; filterIndex = 0 }
        if currentView == nil && !text.isEmpty {
            var titles: [String] = []
            for (_, s) in parts where !s.items.isEmpty && !titles.contains(s.title) && s.title != RootRanking.topHit {
                titles.append(s.title)
            }
            let newFilters = titles.count > 1 ? ["All"] + titles : []
            if newFilters != rootFilters {
                let active = activeFilter
                rootFilters = newFilters
                filterIndex = active.flatMap { newFilters.firstIndex(of: $0) } ?? 0
            }
        }
        render(selecting: keep)
    }

    private func render(selecting keep: Int) {
        let rootFilter = currentView == nil ? activeFilter : nil
        var out: [RenderedSection] = []
        var flat: [Row] = []
        var seen = Set<String>()
        for (extID, section) in unfiltered where !section.items.isEmpty {
            if let rootFilter, section.title != rootFilter { continue }
            let rows: [Row] = section.items.map { item in
                var id = "\(extID ?? "-")|\(section.title)|\(item.id)"
                while seen.contains(id) { id += "'" }
                seen.insert(id)
                let row = Row(id: id, index: flat.count, item: item, extensionID: extID)
                flat.append(row)
                return row
            }
            if let last = out.last, last.title == section.title {
                out[out.count - 1].rows += rows
            } else {
                out.append(RenderedSection(id: "\(out.count)|\(section.title)", title: section.title, rows: rows))
            }
        }
        rows = flat
        sections = out
        selection = min(max(keep, 0), max(flat.count - 1, 0))
    }

    private func cancelTasks() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        isLoading = false
    }

    private func commandName(_ ext: Extension) -> String? { Self.commandName(ext) }

    static func commandName(_ ext: Extension) -> String? {
        for case .command(let name) in ext.triggers { return name }
        return nil
    }

    static func slashMatches(_ text: String, in extensions: [Extension]) -> [Extension] {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !word.isEmpty, !word.contains(" ") else { return [] }
        return extensions
            .compactMap { ext -> (String, Extension)? in
                guard let name = commandName(ext)?.lowercased(), name.hasPrefix(word), ext.rootView() != nil else { return nil }
                return (name, ext)
            }
            .sorted { ($0.0 == word ? 0 : 1, $0.0.count) < ($1.0 == word ? 0 : 1, $1.0.count) }
            .map(\.1)
    }

    private func entryItem(_ ext: Extension, idPrefix: String = "") -> Item {
        let m = ext.manifest
        return Item(id: "\(idPrefix)open-\(m.id)", title: m.title, icon: m.icon,
                    primary: Action("Open", icon: .symbol("arrow.right")) { [weak ext] in
                        guard let view = ext?.rootView() else { return .stay }
                        return .push(view)
                    })
    }

    private var recentItems: [String: Item] = [:]
    private static let recentLimit = 5

    private func recentPicks() -> [RecentsList.Pick] {
        Recents.list.home(limit: Self.recentLimit) { id in
            guard let ext = self.host.ext(id) else { return nil }
            if ext.manifest.recents == .wholeExtension && ext.rootView() == nil { return nil }
            return ext.manifest.recents
        }
    }

    private func home() -> [(String?, Section)] {
        var parts: [(String?, Section)] = recentPicks().compactMap { pick in
            switch pick {
            case .wholeExtension(let id):
                return host.ext(id).map { (id, Section("Recent", [entryItem($0, idPrefix: "recent-")])) }
            case .item(let ext, let id, _):
                return recentItems["\(ext)|\(id)"].map { (ext, Section("Recent", [$0])) }
            }
        }
        let openable = host.extensions.filter { $0.rootView() != nil }
        parts += openable
            .sorted { $0.manifest.title.localizedCaseInsensitiveCompare($1.manifest.title) == .orderedAscending }
            .map { ($0.manifest.id, Section("All Extensions", [entryItem($0)])) }
        parts.append((nil, Section("Slashlight", [
            Item(id: "settings", title: "Settings", subtitle: "Permissions, hotkeys, extensions folder",
                 icon: .symbol("gearshape"), accessories: [.keycap(Shortcut(",", .command))],
                 primary: Action("Open Settings") { SettingsWindowController.shared.show(); return .close }),
        ])))
        return parts
    }

    private func resolveRecents(gen: Int) {
        let wanted = recentPicks().compactMap { pick -> (String, String, String)? in
            if case .item(let ext, let id, let title) = pick { return (ext, id, title) }
            return nil
        }
        guard !wanted.isEmpty else { return }
        tasks.append(Task {
            var fresh: [String: Item] = [:]
            for (ext, id, title) in wanted {
                if let item = await self.host.ext(ext)?.recentItem(id: id, title: title) { fresh["\(ext)|\(id)"] = item }
                guard gen == self.generation, !Task.isCancelled else { return }
            }
            self.recentItems = fresh
            self.publish(self.home(), selecting: self.selection)
        })
    }

    private func permissionSections(for ext: Extension) -> [(String?, Section)] {
        let missing = ext.permissions.filter { !Permissions.isGranted($0) }
        guard !missing.isEmpty else { return [] }
        return [(ext.manifest.id, Section("Permissions needed", missing.map { p in
            Item(id: "perm-\(p.rawValue)", title: "Allow \(Permissions.title(p))", subtitle: Permissions.reason(p),
                 icon: .symbol("lock.open"), accessories: [.pill("Missing", .orange)],
                 primary: Action("Open System Settings") { Permissions.request(p); return .close })
        }))]
    }

    private var pendingInput: UsageEvent.Input?
    private weak var actionsMenu: ListView?
    private var actionsMenuItem: String?

    func run(_ action: Action, from row: Row?) {
        let extensionID = row?.extensionID ?? current.extensionID
        let fromMenu = actionsMenu != nil && actionsMenu === currentView
        if let id = extensionID, let ext = host.ext(id) {
            let item = row.flatMap { $0.item.id.hasSuffix("open-\(id)") || fromMenu ? nil : ($0.item.id, $0.item.title) }
            Recents.record(ext: id, item: item, mode: ext.manifest.recents)
        }
        if currentView == nil, !fromMenu, let row, !text.trimmingCharacters(in: .whitespaces).isEmpty, !text.hasPrefix("/") {
            SearchMemory.shared.record(query: text, key: RootRanking.key(row.extensionID, row.item))
        }
        UsageStore.shared.actionRan(extensionID: extensionID, item: fromMenu ? actionsMenuItem : row?.item.title,
                                    action: action.title, rank: fromMenu ? nil : row?.index,
                                    queryLength: text.count, input: fromMenu ? .shortcut : pendingInput ?? .key)
        pendingInput = nil
        Task {
            do {
                handle(try await action.run(), extensionID: row?.extensionID)
            } catch {
                host.showHUD("⚠︎ \(error.localizedDescription)")
            }
        }
    }

    func apply(_ outcome: Outcome, extensionID: String?) { handle(outcome, extensionID: extensionID) }

    private func handle(_ outcome: Outcome, extensionID: String?) {
        switch outcome {
        case .close: host.hide()
        case .stay: search(selecting: selection)
        case .push(let view): push(view, extensionID: extensionID ?? current.extensionID)
        case .pop: pop()
        case .hud(let message):
            host.hide()
            host.showHUD(message)
        case .paste(let text): host.paste(text)
        }
    }

    func runPrimary(_ index: Int? = nil) {
        let row = index.flatMap { rows.indices.contains($0) ? rows[$0] : nil } ?? selectedRow
        guard let row, let action = row.item.primary else { return }
        run(action, from: row)
    }

    func runSecondary() {
        guard let row = selectedRow else { return }
        if let action = row.item.secondary { run(action, from: row) } else { runPrimary() }
    }

    func showActions() {
        guard let row = selectedRow, !row.item.actions.isEmpty else { return }
        let item = row.item
        let view = ListView(title: "Actions", icon: .symbol("command"), placeholder: "Actions for \(item.title)…") { q in
            [Section(item.title, item.actions.enumerated().compactMap { i, a in
                guard Fuzzy.score(q.text, a.title) != nil else { return nil }
                let key: Shortcut? = i == 0 ? .primary : i == 1 ? .secondary : self.host.itemActionKey(a, extensionID: row.extensionID)
                return Item(id: "\(i)-\(a.id)", title: a.title, icon: a.icon ?? .symbol(a.isDestructive ? "trash" : "bolt"),
                            accessories: key.map { [.keycap($0)] } ?? [],
                            primary: Action(a.title) {
                                let outcome = try await a.run()
                                if case .stay = outcome { return .pop }
                                return outcome
                            })
            })]
        }
        if let p = item.actionsPreview ?? item.preview { view.preview = ("menu-\(row.id)", p) }
        actionsMenu = view
        actionsMenuItem = item.title
        push(view, extensionID: row.extensionID)
    }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selection = (selection + delta + rows.count) % rows.count
    }

    func cycleFilter(_ delta: Int) {
        let count = filters.count
        guard count > 0 else { return }
        filterIndex = (filterIndex + delta + count) % count
        if currentView == nil { render(selecting: 0) } else { search() }
    }

    func hover(_ index: Int) {
        let loc = NSEvent.mouseLocation
        guard loc != lastMouse else { return }
        lastMouse = loc
        selection = index
    }

    func click(_ index: Int) {
        selection = index
        pendingInput = .click
        if NSEvent.modifierFlags.contains(.command) { runSecondary() } else { runPrimary(index) }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let mods = Shortcut.Modifiers(event.modifierFlags)
        let key = KeyCodes.key(for: event)
        let plain = mods.subtracting(.shift).isEmpty
        if let embedded { return embedded.handleKey(event, self) || EditMenu.perform(event) }
        if EditMenu.perform(event) { return true }

        let pressed = Shortcut(key, mods)
        if text.hasPrefix(">"), pressed == TerminalExtension.key("new-tab") {
            showTerminal(TerminalManager.shared.start(command: nil))
            return true
        }
        if let hotkey = host.panelHotkey(pressed, extensionID: current.extensionID) {
            hotkey.run(pressed)
            return true
        }

        switch (key, mods) {
        case ("up", _):
            move(isGrid ? -gridColumns : -1)
        case ("down", _):
            move(isGrid ? gridColumns : 1)
        case ("left", []) where isGrid:
            move(-1)
        case ("right", []) where isGrid:
            move(1)
        case ("return", []), ("enter", []):
            runPrimary()
        case ("y", [.command]) where rows.contains(where: { $0.item.preview != nil }):
            previewOn.toggle()
        case ("tab", []):
            if holdModifier != nil || filters.isEmpty { move(1) } else { cycleFilter(1) }
        case ("tab", [.shift]):
            if holdModifier != nil || filters.isEmpty { move(-1) } else { cycleFilter(-1) }
        case (let k, [.command]) where Int(k).map({ (1...9).contains($0) }) == true:
            pendingInput = .number
            runPrimary(Int(k)! - 1)
        default:
            if plain { return false }
            guard let row = selectedRow,
                  let action = row.item.actions.first(where: {
                      host.itemActionKey($0, extensionID: row.extensionID) == Shortcut(key, mods)
                  }) else { return false }
            pendingInput = .shortcut
            run(action, from: row)
        }
        return true
    }

    func handleFlagsChanged(_ event: NSEvent) {
        guard let hold = holdModifier else { return }
        if Shortcut.Modifiers(event.modifierFlags).isDisjoint(with: hold) {
            holdModifier = nil
            pendingInput = .hold
            runPrimary()
        }
    }

    var backKey: String { host.hotkeyBindings.first { $0.id == "slashlight/back" }?.shortcut?.display ?? "esc" }

    var hints: [Hint] {
        if let embedded { return embedded.hints() }
        var out: [Hint] = []
        if let item = selectedRow?.item {
            if let p = item.primary { out.append(Hint(keys: "↵", label: p.title)) }
            if let s = item.secondary { out.append(Hint(keys: "⌘↵", label: s.title)) }
            if item.actions.count > 2 { out.append(Hint(keys: "⌘K", label: "Actions")) }
            if item.preview != nil { out.append(Hint(keys: "⌘Y", label: previewOn ? "Hide Preview" : "Preview")) }
        }
        out.append(Hint(keys: isGrid ? "←→" : "↑↓", label: "Navigate"))
        if let f = activeFilter ?? filters.first { out.append(Hint(keys: "tab", label: f)) }
        if stack.count > 1 { out.append(Hint(keys: backKey, label: "Back")) }
        return Array(out.prefix(6))
    }
}
