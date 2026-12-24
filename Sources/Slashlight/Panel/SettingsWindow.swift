import AppKit
import SlashlightKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var model: SettingsModel?
    private var pendingTab: SettingsTab?
    private var pendingFilter: String?

    func show(tab: SettingsTab? = nil, hotkeyFilter: String? = nil) {
        pendingTab = tab
        pendingFilter = hotkeyFilter
        if let tab { model?.tab = tab }
        if let hotkeyFilter { model?.hotkeyFilter = hotkeyFilter }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "\(BuildInfo.name) Settings"
            w.isReleasedWhenClosed = false
            w.delegate = self
            let model = SettingsModel(host: Host.shared)
            if let pending = pendingTab { model.tab = pending }
            if let pendingFilter { model.hotkeyFilter = pendingFilter }
            self.model = model
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func snapshot(to path: String) {
        guard let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        model = nil
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    unowned let host: Host
    @Published var settings: Settings
    @Published var permissions: [Permission: Bool] = [:]
    @Published var automation: Permissions.AutomationState = .notAsked
    @Published var notificationAccess = Notifications.lastAccess
    @Published var loginItem = LoginItem.isEnabled
    @Published var extensionsVersion = 0
    @Published var tab = SettingsTab.general
    @Published var hotkeyFilter = ""
    @Published var spotlightOwnsCommandSpace = SpotlightShortcut.ownsCommandSpace
    private var timer: Timer?

    init(host: Host) {
        self.host = host
        settings = host.settings
        refreshPermissions()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    deinit { timer?.invalidate() }

    func refreshPermissions() {
        var p: [Permission: Bool] = [:]
        for perm in [Permission.accessibility, .screenRecording] { p[perm] = Permissions.isGranted(perm) }
        if p != permissions { permissions = p }
        let a = Permissions.automation
        if a != automation { automation = a }
        Task {
            let n = await Notifications.access()
            if n != notificationAccess { notificationAccess = n }
        }
        let spotlight = SpotlightShortcut.ownsCommandSpace
        if spotlight != spotlightOwnsCommandSpace {
            spotlightOwnsCommandSpace = spotlight
            host.registerHotkeys()
        }
    }

    func update(_ change: @escaping (inout Settings) -> Void) {
        let reload = host.update(change)
        settings = host.settings
        guard let reload else { return }
        Task {
            await reload.value
            extensionsVersion += 1
        }
    }

    var notificationsBinding: Binding<Bool> {
        Binding(get: { Notifications.isOn(setting: self.settings.notifications, access: self.notificationAccess) },
                set: { on in
                    self.update { $0.notifications = on }
                    guard on else { return }
                    Task { self.notificationAccess = await Notifications.request() }
                })
    }

    func binding<T>(_ keyPath: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: keyPath] },
                set: { value in self.update { $0[keyPath: keyPath] = value } })
    }

    func isEnabled(_ id: String) -> Binding<Bool> {
        Binding(get: { !self.settings.disabledExtensions.contains(id) },
                set: { on in self.update { s in
                    s.disabledExtensions.removeAll { $0 == id }
                    if !on { s.disabledExtensions.append(id) }
                } })
    }

    func toggleLoginItem() {
        do { try LoginItem.toggle() } catch { host.showHUD("Launch at login: \(error.localizedDescription)") }
        loginItem = LoginItem.isEnabled
    }

    var hotkeys: [HotkeyBinding] { HotkeyMap.bindings(host: host, settings: settings) }

    func setHotkey(_ binding: HotkeyBinding, _ value: String) {
        guard binding.isEditable else { return }
        update { s in
            if binding.id == "\(HotkeyMap.slashlight)/open" {
                if !value.isEmpty { s.hotkey = value }
            } else if value == (binding.defaultShortcut?.string ?? "") {
                s.hotkeys.removeValue(forKey: binding.id)
            } else {
                s.hotkeys[binding.id] = value
            }
        }
    }

    func resetHotkey(_ binding: HotkeyBinding) { setHotkey(binding, binding.defaultShortcut?.string ?? "") }

    func resetAllHotkeys() {
        update { $0.hotkeys = [:] }
    }

    func reloadExtensions() {
        Task {
            await host.reload()
            extensionsVersion += 1
        }
    }
}

enum SettingsTab: String, CaseIterable {
    case general = "General", hotkeys = "Hotkeys", extensions = "Extensions", permissions = "Permissions", about = "About"

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .hotkeys: return "keyboard"
        case .extensions: return "puzzlepiece.extension"
        case .permissions: return "lock.shield"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    Button { model.tab = tab } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.symbol).font(.system(size: 18))
                            Text(tab.rawValue).font(.system(size: 11))
                        }
                        .frame(width: 84, height: 48)
                        .foregroundStyle(model.tab == tab ? Color.accentColor : .secondary)
                        .background(model.tab == tab ? Color.primary.opacity(0.08) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
            Divider()
            Group {
                switch model.tab {
                case .general: GeneralSettings(model: model)
                case .hotkeys: HotkeysSettings(model: model)
                case .extensions: ExtensionsSettings(model: model)
                case .permissions: PermissionsSettings(model: model)
                case .about: AboutSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 560)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                OpenHotkeyPicker(model: model)
            } header: {
                Text("Open Slashlight")
            } footer: {
                if model.settings.hotkey == "cmd+space" && model.spotlightOwnsCommandSpace {
                    HStack(spacing: 8) {
                        Label("Spotlight still uses ⌘Space. Turn it off in Keyboard Shortcuts → Spotlight.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("Open Keyboard Shortcuts", action: SpotlightShortcut.openKeyboardShortcuts).controlSize(.small)
                    }
                }
            }
            Section("Appearance") {
                Picker("Theme", selection: model.binding(\.appearance)) {
                    Text("Match System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                LabeledContent("Background") {
                    HStack {
                        Text("See-through").font(.caption).foregroundStyle(.secondary)
                        Slider(value: model.binding(\.panelOpacity), in: 0.5...1)
                        Text("Solid").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Blur what's behind the panel", isOn: model.binding(\.panelBlur))
                PanelPreview().frame(maxWidth: .infinity)
            }
            Section {
                Toggle(isOn: model.binding(\.clipboardKeepHistory)) {
                    Text("Keep history after quitting")
                    Text("Encrypted on this Mac with a key in your Keychain. Copies from password managers are never saved.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Forget entries after", selection: model.binding(\.clipboardForgetAfterDays)) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("Never").tag(0)
                }
                LabeledContent("History") {
                    Button("Clear History", role: .destructive) { model.host.builtIn(ClipboardExtension.self)?.clearAll() }
                }
            } header: {
                Text("Clipboard History")
            } footer: {
                Text("Keeps up to 300 entries: text with its formatting, images and files.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle(isOn: Binding(get: { model.loginItem }, set: { _ in model.toggleLoginItem() })) {
                    Text("Launch at login")
                    Text("Works when running the bundled Slashlight.app").font(.caption).foregroundStyle(.secondary)
                }
            }
            UpdateSettings(model: model)
            Section("Notifications") {
                Toggle("Allow notifications", isOn: model.notificationsBinding)
            }
            .disabled(!Notifications.isSupported)
            Section("Files") {
                LabeledContent("Config folder") {
                    Button("Open in Finder") { NSWorkspace.shared.open(Paths.support) }
                }
                LabeledContent("settings.json") {
                    Button("Edit") { NSWorkspace.shared.open(Paths.settings) }
                }
                LabeledContent("Commands") {
                    Button("Edit commands.json") {
                        NSWorkspace.shared.open(Paths.support.appendingPathComponent("commands/commands.json"))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct HotkeyRecorder: View {
    @Binding var value: String
    var placeholder: String?
    var scope: HotkeyBinding.Scope = .global
    var canClear = false
    var showsHint = false
    @State private var recording = false
    @State private var monitor: Any?
    @State private var clickMonitor: Any?
    @State private var anchor = RecorderAnchor()
    @State private var refusal: String?

    var body: some View {
        HStack(spacing: 10) {
            if showsHint {
                RecorderHint(canClear: canClear && !value.isEmpty).opacity(recording ? 1 : 0)
            }
            Button(action: toggle) {
                Text(recording ? "Press keys…" : placeholder ?? Shortcut(string: value)?.display ?? (value.isEmpty ? "Record" : value))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(!recording && value.isEmpty && placeholder == nil ? .secondary : .primary)
                    .frame(minWidth: 92)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            .background(AnchorView(anchor: anchor))
            .popover(isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } }), arrowEdge: .bottom) {
                Label(refusal ?? "", systemImage: "nosign").font(.callout).padding(10)
            }
        }
        .onDisappear(perform: stop)
        .onChange(of: value) { _, _ in stop() }
    }

    private func toggle() {
        if recording { stop() } else { start() }
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = Shortcut.Modifiers(event.modifierFlags)
            let key = KeyCodes.key(for: event)
            if key == "escape" && mods.isEmpty { stop(); return nil }
            if key == "delete" && mods.isEmpty && canClear {
                value = ""
                stop()
                return nil
            }
            let shortcut = Shortcut(key, mods)
            guard HotkeyMap.isAllowed(shortcut, scope: scope) else {
                refuse(scope == .global ? "Add ⌘, ⌥ or ⌃" : "Add ⌘, ⌥ or ⌃, or use Tab or F1–F12")
                return nil
            }
            if let reason = ReservedKeys.reason(shortcut, scope: scope) {
                refuse(reason)
                return nil
            }
            value = shortcut.string
            stop()
            return nil
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [anchor] event in
            let own = RecorderAnchor.lands(on: anchor.view, window: event.window, at: event.locationInWindow)
            stop()
            return own ? nil : event
        }
    }

    private func refuse(_ reason: String) {
        NSSound.beep()
        refusal = reason
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if refusal == reason { refusal = nil } }
    }

    private func stop() {
        refusal = nil
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        monitor = nil
        clickMonitor = nil
        Host.shared.registerHotkeys()
    }
}

final class RecorderAnchor {
    weak var view: NSView?

    static func lands(on view: NSView?, window: NSWindow?, at point: NSPoint) -> Bool {
        guard let view, let window, view.window === window else { return false }
        return view.bounds.contains(view.convert(point, from: nil))
    }
}

private struct AnchorView: NSViewRepresentable {
    let anchor: RecorderAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

private struct RecorderHint: View {
    let canClear: Bool

    private func key(_ k: String) -> some View {
        Text(k)
            .font(.system(size: 9.5, weight: .medium))
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(.secondary.opacity(0.5), lineWidth: 0.75))
    }

    var body: some View {
        HStack(spacing: 3) {
            key("esc")
            Text("cancel")
            if canClear {
                key("⌫").padding(.leading, 5)
                Text("remove")
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .frame(height: 13)
        .fixedSize()
    }
}

private struct OpenHotkeyPicker: View {
    @ObservedObject var model: SettingsModel

    static let presets: [(value: String, name: String)] = [
        ("cmd+space", "Command Space"), ("opt+space", "Option Space"), ("ctrl+space", "Control Space"),
    ]

    private var value: String { model.settings.hotkey }
    private var isCustom: Bool { !Self.presets.contains { $0.value == value } }
    private func set(_ v: String) { model.update { $0.hotkey = v } }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Self.presets, id: \.value) { p in
                ChoiceCard(selected: value == p.value, action: { set(p.value) }) {
                    HStack(spacing: 4) {
                        ForEach(HotkeyLabels.keys(p.value), id: \.self) { BigKey(label: $0, height: 24) }
                    }
                    .frame(height: 30)
                    CardCaption(name: p.name)
                }
            }
            ChoiceCard(selected: isCustom, action: nil) {
                HotkeyRecorder(value: Binding(get: { value }, set: { set($0) }), placeholder: isCustom ? nil : "Record")
                    .controlSize(.small)
                    .frame(height: 30)
                CardCaption(name: "Custom")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CardCaption: View {
    let name: String

    var body: some View {
        Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
    }
}

private struct ChoiceCard<Content: View>: View {
    let selected: Bool
    let action: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let card = VStack(spacing: 8) { content }
            .frame(maxWidth: .infinity, minHeight: 72)
            .padding(.horizontal, 6)
            .background(shape.fill(Color.primary.opacity(hover || selected ? 0.07 : 0.04)))
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(5)
                    .opacity(selected ? 1 : 0)
            }
            .contentShape(shape)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: selected)
            .animation(.easeOut(duration: 0.12), value: hover)
        if let action {
            Button(action: action) { card }.buttonStyle(.plain)
        } else {
            card
        }
    }
}

private struct HotkeysSettings: View {
    @ObservedObject var model: SettingsModel

    private func groups(_ all: [HotkeyBinding]) -> [(group: HotkeyBinding.Group, rows: [HotkeyBinding])] {
        var out: [(group: HotkeyBinding.Group, rows: [HotkeyBinding])] = []
        for b in all where b.isListed && matches(b) {
            if let i = out.firstIndex(where: { $0.group == b.group }) { out[i].rows.append(b) }
            else { out.append((b.group, [b])) }
        }
        return out
    }

    private func matches(_ b: HotkeyBinding) -> Bool {
        let f = model.hotkeyFilter
        return f.isEmpty || Fuzzy.score(f, [b.title, b.ownerTitle, b.group.title, b.shortcut?.display ?? ""]) != nil
    }

    var body: some View {
        let all = model.hotkeys
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Find a hotkey", text: $model.hotkeyFilter, prompt: Text("Find a hotkey"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                    }
                }
                ForEach(groups(all), id: \.group) { group in
                    Section(group.group.title) {
                        if group.group == .windows {
                            Toggle("Use Window Layout's global keys", isOn: model.binding(\.windowManagementHotkeys))
                        }
                        ForEach(group.rows) { b in HotkeyRow(binding: b, all: all, model: model) }
                    }
                }
                Section {
                    LabeledContent("All hotkeys") {
                        Button("Reset to Defaults", role: .destructive, action: model.resetAllHotkeys)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack(spacing: 18) {
                ScopeLegend(scope: .global, text: "anywhere on your Mac")
                ScopeLegend(scope: .system, text: "anywhere in Slashlight")
                ScopeLegend(scope: .local, text: "only in that extension")
            }
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
        }
        .id(model.extensionsVersion)
    }
}

struct ScopeIcon: View {
    let scope: HotkeyBinding.Scope
    var size: CGFloat = 13

    var body: some View {
        Group {
            switch scope {
            case .global: Image(systemName: "globe").font(.system(size: size))
            case .system: SlashlightGlyph(size: size + 1)
            case .local: Image(systemName: "puzzlepiece.extension").font(.system(size: size))
            }
        }
        .foregroundStyle(.secondary)
        .help(scope.help)
    }
}

private struct ScopeLegend: View {
    let scope: HotkeyBinding.Scope
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            ScopeIcon(scope: scope, size: 11)
            Text(text)
        }
    }
}

private struct HotkeyRow: View {
    let binding: HotkeyBinding
    let all: [HotkeyBinding]
    @ObservedObject var model: SettingsModel

    private var clashes: [HotkeyBinding] {
        guard binding.isEditable else { return [] }
        return HotkeyMap.conflicts(of: binding, in: all).filter(\.isEditable)
    }

    private var warning: String? {
        guard binding.isEditable else { return nil }
        if let s = binding.shortcut, let reason = ReservedKeys.reason(s, scope: binding.scope) { return reason }
        let clashes = HotkeyMap.conflicts(of: binding, in: all)
        if !clashes.isEmpty {
            return "Also used by " + clashes.map { $0.group == binding.group ? $0.title : "\($0.title) (\($0.group.title))" }
                .joined(separator: ", ")
        }
        if model.host.failedHotkeys.contains(binding.id) { return "macOS or another app already uses this key" }
        return nil
    }

    var body: some View {
        HStack(spacing: 10) {
            ScopeIcon(scope: binding.scope).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(binding.title).lineLimit(1)
                if let warning {
                    HStack(spacing: 6) {
                        Text(warning).font(.caption).foregroundStyle(.orange).lineLimit(2)
                        if !clashes.isEmpty {
                            Button("Use it here") { for other in clashes { model.setHotkey(other, "") } }
                                .buttonStyle(.link)
                                .font(.caption)
                                .help("Removes the key from " + clashes.map(\.title).joined(separator: ", "))
                        }
                    }
                }
            }
            Spacer(minLength: 12)
            Button { model.resetHotkey(binding) } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Back to \(binding.defaultShortcut?.display ?? "no key")")
            .opacity(binding.isDefault ? 0 : 1)
            .disabled(binding.isDefault)
            HotkeyRecorder(value: Binding(get: { binding.shortcut?.string ?? "" },
                                          set: { model.setHotkey(binding, $0) }),
                           scope: binding.scope, canClear: true, showsHint: true)
                .controlSize(.small)
        }
        .padding(.vertical, 1)
    }
}

func shortSummary(_ p: ExtensionPermissions) -> String {
    var parts: [String] = []
    if p.network != .none { parts.append("Network") }
    if p.defaultSearch { parts.append("Typing") }
    if p.subprocesses { parts.append("Programs") }
    if p.open { parts.append("Open") }
    for name in (p.write + p.read).map(ExtensionPermissions.folderName) where !parts.contains(name) { parts.append(name) }
    if p.background { parts.append("Background") }
    guard !parts.isEmpty else { return "No access" }
    let shown = parts.prefix(3).joined(separator: " · ")
    return parts.count > 3 ? shown + " +\(parts.count - 3)" : shown
}

private struct ExtensionsSettings: View {
    @ObservedObject var model: SettingsModel
    @State private var detail: ExternalExtension?

    private func permissionText(_ ext: ExternalExtension) -> String {
        guard let approval = ApprovalStore.shared.approval(for: ext.manifest.id) else {
            return ext.requested.isEmpty ? "No access" : "Not approved yet"
        }
        return shortSummary(approval.permissions)
    }

    var body: some View {
        Form {
            Section {
                ForEach(model.host.allExtensions.map(\.manifest), id: \.id) { m in
                    let external = model.host.allExtensions.first { $0.manifest.id == m.id } as? ExternalExtension
                    Toggle(isOn: model.isEnabled(m.id)) {
                        HStack(spacing: 10) {
                            IconView(icon: m.icon, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.title)
                                let receipt = CatalogInstaller.shared.receipt(for: m.id)
                                Text([m.subtitle, receipt.map { "From the catalog · v\($0.version)" } ?? (external != nil ? "external · v\(m.version)" : "built-in · v\(m.version)")]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let update = CatalogInstaller.shared.updateAvailable(for: m.id) {
                                    Button("Update to v\(update.version)") {
                                        Task {
                                            do { try await CatalogInstaller.shared.install(update) } catch { Host.shared.showHUD(error.localizedDescription) }
                                            model.reloadExtensions()
                                        }
                                    }
                                    .font(.caption)
                                }
                                if let external {
                                    Button(permissionText(external)) { detail = external }
                                        .buttonStyle(.link).font(.caption)
                                }
                            }
                        }
                    }
                    .disabled(m.id == "apps")
                }
            } header: {
                Text("Installed")
            } footer: {
                Text("Find more with /store. External extensions live in the Extensions folder, one subfolder with a manifest.json each.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Extensions folder") {
                    Button("Open in Finder") {
                        try? FileManager.default.createDirectory(at: Paths.extensions, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Paths.extensions)
                    }
                }
                LabeledContent("After adding or updating one") {
                    Button("Reload Extensions", action: model.reloadExtensions)
                }
            }
        }
        .formStyle(.grouped)
        .id(model.extensionsVersion)
        .sheet(item: Binding(get: { detail.map(ExtensionRef.init) }, set: { detail = $0?.ext })) { ref in
            ExtensionPermissionsDetail(ext: ref.ext) {
                detail = nil
                model.reloadExtensions()
            }
        }
    }
}

private struct ExtensionRef: Identifiable {
    let ext: ExternalExtension
    let id: String

    @MainActor init(_ ext: ExternalExtension) {
        self.ext = ext
        id = ext.manifest.id
    }
}

private struct ExtensionPermissionsDetail: View {
    let ext: ExternalExtension
    let done: () -> Void

    var body: some View {
        let approval = ApprovalStore.shared.approval(for: ext.manifest.id)
        let lines = (approval?.permissions ?? ext.requested).lines
        VStack(alignment: .leading, spacing: 12) {
            Text(ext.manifest.title).font(.headline)
            if lines.isEmpty {
                Text("No access beyond answering searches.").foregroundStyle(.secondary)
            }
            ForEach(lines, id: \.key) { line in
                Label(line.text, systemImage: ConsentView.symbol(line.key))
                    .foregroundStyle(line.risk == .high ? Color.red : Color.primary)
            }
            if let approval {
                Text("Approved \(approval.approvedAt.formatted(date: .long, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Not approved yet. Slashlight asks the next time it runs.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if approval != nil {
                    Button("Revoke", role: .destructive) {
                        ApprovalStore.shared.revoke(id: ext.manifest.id)
                        Task { await ext.deactivate() }
                        done()
                    }
                }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

private struct PermissionsSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach([Permission.accessibility, .screenRecording], id: \.self) { p in
                    let granted = model.permissions[p] ?? false
                    HStack(spacing: 10) {
                        Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(granted ? .green : .orange)
                            .font(.system(size: 18))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Permissions.title(p))
                            Text(Permissions.reason(p)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !granted {
                            Button("Reset") { Permissions.reset(p) }
                                .help(Permissions.staleHint)
                        }
                        Button(granted ? "Open System Settings" : "Grant Access") { Permissions.request(p) }
                    }
                }
                AutomationRow(state: model.automation)
            } footer: {
                Text("Status updates within a second of granting. \(Permissions.staleHint)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AutomationRow: View {
    let state: Permissions.AutomationState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 1) {
                Text(Permissions.title(.automation))
                Text(state == .notAsked ? "macOS asks the first time a command needs Terminal, Finder or System Events"
                                        : Permissions.reason(.automation))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if state != .notAsked {
                Button(state == .granted ? "Open System Settings" : "Grant Access") { Permissions.request(.automation) }
            }
        }
    }

    private var icon: String {
        switch state {
        case .granted: return "checkmark.circle.fill"
        case .denied: return "exclamationmark.circle.fill"
        case .notAsked: return "circle.dashed"
        }
    }

    private var color: Color {
        switch state {
        case .granted: return .green
        case .denied: return .orange
        case .notAsked: return .secondary
        }
    }
}

enum ProjectLinks {
    static let repo = "https://github.com/burinworks/slashlight"
    static let author = "https://github.com/cann1neof"
    static let feedbackEmail = "alex@burinworks.com"
    static let issues = URL(string: repo + "/issues/new/choose")!
    static let discussions = URL(string: repo + "/discussions")!
    static let security = URL(string: repo + "/security/advisories/new")!
    static let license = URL(string: repo + "/blob/main/LICENSE")!
    static let privacy = URL(string: repo + "/blob/main/PRIVACY.md")!

    static var feedback: URL {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = feedbackEmail
        c.queryItems = [URLQueryItem(name: "subject", value: "\(BuildInfo.name) feedback (\(BuildInfo.fullVersion))")]
        return c.url!
    }
}

private struct AboutSettings: View {
    private static let hidesTools = BuildInfo.channel == .beta || BuildInfo.channel == .stable
    @State private var clicks = 0
    @State private var clicksNeeded = Int.random(in: 5...9)
    @State private var showsNotices = false
    private var showsTools: Bool { !Self.hidesTools || clicks >= clicksNeeded }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            Text(BuildInfo.name).font(.title2.weight(.semibold))
            if let tag = BuildInfo.tag { BuildTag(text: tag) }
            Text("Version \(BuildInfo.fullVersion)")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .simultaneousGesture(TapGesture().onEnded {
                    guard !showsTools else { return }
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { clicks += 1 }
                })
            HStack(spacing: 4) {
                Text("Open-source, keyboard-first launcher for macOS. Made by")
                Link("Alexander Ikonnikov", destination: URL(string: ProjectLinks.author)!)
                    .foregroundStyle(.tint)
            }
            .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Link("GitHub", destination: URL(string: ProjectLinks.repo)!)
                Link("Report a Bug", destination: ProjectLinks.issues)
                Link("Ideas & Questions", destination: ProjectLinks.discussions)
                Link("Send Feedback", destination: ProjectLinks.feedback)
                    .help(ProjectLinks.feedbackEmail)
                Link("Security Issue", destination: ProjectLinks.security)
            }
            .padding(.top, 4)
            HStack(spacing: 14) {
                Link("Privacy", destination: ProjectLinks.privacy)
                Link("License", destination: ProjectLinks.license)
                Button("Acknowledgements") { showsNotices = true }.buttonStyle(.link)
            }
            if showsTools {
                VStack(spacing: 10) {
                    HStack {
                        Button("Show Welcome Tour") { OnboardingWindowController.shared.show() }
                        Button("Reset Welcome Tour") { Install.resetOnboarding() }
                            .help("Shows the tour now and on every launch until you finish it")
                    }
                    Button("Uninstall \(BuildInfo.name)…", role: .destructive) { Install.confirmUninstall() }
                }
                .padding(.top, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Button("Quit \(BuildInfo.name)") { NSApp.terminate(nil) }
                .padding(.top, 6)
                .help("Stops Slashlight until you open it again (or log in, if it launches at login)")
            Spacer()
            Text("© 2026 Alexander Ikonnikov · MIT License · Provided as is, without warranty of any kind.")
                .font(.caption).foregroundStyle(.tertiary)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showsNotices) { AcknowledgementsView { showsNotices = false } }
    }
}

private struct AcknowledgementsView: View {
    let close: () -> Void

    private var text: String {
        Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "The notices ship inside Slashlight.app; this copy was not built with scripts/build-app.sh."
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
    }
}

private struct PanelPreview: View {
    @ObservedObject var style = PanelStyle.shared
    private let scale: CGFloat = 0.62

    private static let rows: [PaletteModel.Row] = [
        ("safari", "Safari", Icon.file("/Applications/Safari.app")),
        ("notes", "Notes", Icon.file("/System/Applications/Notes.app")),
        ("clipboard", "Clipboard History", Icon.symbol("doc.on.clipboard")),
    ].enumerated().map { i, r in
        PaletteModel.Row(id: r.0, index: i, item: Item(id: r.0, title: r.1, icon: r.2, primary: Action("Open") { .close }), extensionID: nil)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .light)).foregroundStyle(Theme.text)
                Text("Search…").font(.system(size: 20)).foregroundStyle(Theme.secondary)
                Spacer()
                Keycap(label: "esc")
            }
            .padding(.horizontal, 18)
            .frame(height: 60)
            Rectangle().fill(Theme.divider).frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text("RECENT")
                    .font(.system(size: 11, weight: .medium)).tracking(1.4).foregroundStyle(Theme.secondary)
                    .padding(.leading, 10).padding(.top, 8).padding(.bottom, 4)
                ForEach(Self.rows) { row in ResultRow(row: row, selected: row.index == 0, plain: true) }
            }
            .padding(8)
            HStack(spacing: 14) {
                ForEach([("↵", "Open"), ("⌘K", "Actions"), ("↑↓", "Navigate")], id: \.0) { k, label in
                    HStack(spacing: 6) {
                        Keycap(label: k)
                        Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Theme.footer.opacity(style.opacity))
            .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
        }
        .frame(width: Theme.width)
        .background(PanelBackground(style: style, blending: .withinWindow))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(Theme.border, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<6) { i in
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.75)).frame(width: CGFloat(140 + (i * 53) % 220), height: 9)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 40)
            panel
                .scaleEffect(scale)
                .frame(width: Theme.width * scale, height: 286 * scale)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
