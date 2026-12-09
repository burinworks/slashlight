import AppKit
import SlashlightCatalog
import SlashlightKit

final class StoreExtension: Extension {
    private let client: CatalogClient
    private let installer: CatalogInstaller
    private let open: @MainActor (String) -> Outcome
    private var refreshedThisOpen = false
    private(set) var pendingRefresh: Task<Void, Never>?

    @MainActor
    init(client: CatalogClient? = nil, installer: CatalogInstaller? = nil, open: (@MainActor (String) -> Outcome)? = nil) {
        self.client = client ?? .shared
        self.installer = installer ?? .shared
        self.open = open ?? { id in
            guard let ext = Host.shared.extensions.first(where: { $0.manifest.id == id }), let view = ext.rootView() else {
                return .hud("Turn it on in Settings → Extensions")
            }
            return .push(view)
        }
        super.init()
    }

    override var manifest: Manifest {
        Manifest(id: "store", title: "Extension Store", subtitle: "Find and install community extensions", icon: .symbol("bag"))
    }

    override var triggers: [Trigger] { [.command("store")] }

    override func panelWillOpen() { refreshedThisOpen = false }

    override func rootView() -> ListView? {
        ListView(title: manifest.title, icon: manifest.icon, placeholder: "Search extensions…") { [unowned self] q in
            try await self.search(q)
        }
    }

    override func search(_ query: Query) async throws -> [Section] {
        if pendingRefresh == nil {
            let force = !refreshedThisOpen
            refreshedThisOpen = true
            pendingRefresh = Task { [weak self] in
                guard let self else { return }
                await self.client.refresh(force: force)
                self.pendingRefresh = nil
                self.context?.refresh()
            }
        }
        return sections(query: query.text)
    }

    @MainActor
    func sections(query: String) -> [Section] {
        var status: [Item] = []
        if let error = client.lastError {
            status.append(Item(id: "status", title: error, subtitle: client.index == nil ? "No saved catalog yet" : "Showing the saved catalog",
                               icon: .symbol("wifi.exclamationmark"),
                               primary: Action("Try Again") { [unowned self] in
                                   await self.client.refresh(force: true)
                                   self.context?.refresh()
                                   return .stay
                               }))
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        let entries = (client.index?.entries ?? [])
            .compactMap { e -> (Int, CatalogEntry)? in Fuzzy.score(text, [e.title, e.id, e.summary, e.author]).map { ($0, e) } }
            .sorted { text.isEmpty ? $0.1.title.localizedCaseInsensitiveCompare($1.1.title) == .orderedAscending : $0.0 > $1.0 }
            .map { item($0.1) }
        return [Section("Extensions", entries), Section("", status)]
    }

    private static func summary(_ entry: CatalogEntry) -> [String] {
        (try? PermissionMarkdown.lines(entry.permissions)) ?? ["Unreadable permissions"]
    }

    @MainActor
    private func item(_ entry: CatalogEntry) -> Item {
        let installed = installer.receipt(for: entry.id) != nil
        let update = installer.updateAvailable(for: entry.id)
        let lines = Self.summary(entry)
        let accessory: Accessory
        let primary: Action
        if update != nil {
            accessory = .pill("Update", .orange)
            primary = installAction("Update", entry)
        } else if installed {
            accessory = .pill("Installed", .green)
            primary = Action("Open") { [unowned self] in self.open(entry.id) }
        } else {
            accessory = .text(lines.isEmpty ? "No access" : lines.count == 1 ? lines[0] : "\(lines.count) permissions")
            primary = installAction("Install", entry)
        }
        var actions = [primary,
                       Action("Details", icon: .symbol("info.circle")) { [unowned self] in .push(self.details(entry)) },
                       Action("View Source on GitHub", icon: .symbol("chevron.left.forwardslash.chevron.right"), shortcut: Shortcut("return", [.command])) {
                           NSWorkspace.shared.open(entry.source)
                           return .close
                       }]
        if installed {
            actions.append(Action("Uninstall", icon: .symbol("trash"), destructive: true) { [unowned self] in
                try self.installer.uninstall(id: entry.id)
                self.context?.refresh()
                return .hud("\(entry.title) uninstalled")
            })
        }
        var item = Item(id: entry.id, title: entry.title, subtitle: "\(entry.summary) · by \(entry.author)", icon: .symbol("puzzlepiece.extension"),
                        accessories: [accessory], primary: primary)
        item.actions = actions
        return item
    }

    @MainActor
    private func installAction(_ title: String, _ entry: CatalogEntry) -> Action {
        Action(title) { [unowned self] in
            do { try await self.installer.install(entry) } catch { return .hud(error.localizedDescription) }
            self.context?.refresh()
            return .hud(title == "Update" ? "\(entry.title) updated to v\(entry.version)" : "\(entry.title) installed: open it with /\(entry.id)")
        }
    }

    @MainActor
    private func details(_ entry: CatalogEntry) -> ListView {
        ListView(title: entry.title, icon: .symbol("puzzlepiece.extension"), placeholder: "") { [unowned self] _ in
            let lines = (try? ExtensionPermissions(entry.permissions).lines) ?? []
            let why = ConsentRequest.why(entry.why)
            let permissions = lines.isEmpty
                ? [Item(id: "none", title: "No access", subtitle: "Runs in the sandbox without files or network", icon: .symbol("checkmark.shield"),
                        primary: Action("Back") { .pop })]
                : lines.map { line in
                    Item(id: line.key.rawValue, title: line.text, subtitle: why[line.key], icon: .symbol("lock.shield"),
                         primary: Action("Back") { .pop })
                }
            let about = [
                Item(id: "author", title: "By \(entry.author)", subtitle: "Version \(entry.version)", icon: .symbol("person"),
                     primary: Action("Back") { .pop }),
                Item(id: "source", title: "Source code", subtitle: entry.source.absoluteString, icon: .symbol("chevron.left.forwardslash.chevron.right"),
                     primary: Action("View Source on GitHub") {
                         NSWorkspace.shared.open(entry.source)
                         return .close
                     }),
            ]
            return [Section("Permissions", permissions), Section("About", about), Section("", [self.item(entry)])]
        }
    }
}
