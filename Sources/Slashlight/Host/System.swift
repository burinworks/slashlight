import AppKit
import ApplicationServices
import ServiceManagement
import SlashlightKit

enum Paths {
    static let support: URL = {
        if let home = DevSuite.home {
            let url = home.appendingPathComponent(BuildInfo.name, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent(BuildInfo.name, isDirectory: true)
        let old = base.appendingPathComponent("MySpotlight", isDirectory: true)
        if BuildInfo.name == "Slashlight", !FileManager.default.fileExists(atPath: url.path), FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.moveItem(at: old, to: url)
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var extensions: URL { support.appendingPathComponent("Extensions", isDirectory: true) }
    static var settings: URL { support.appendingPathComponent("settings.json") }
    static var recentExtensions: URL { support.appendingPathComponent("recent-extensions.json") }
    static var recents: URL { support.appendingPathComponent("recents.json") }
    static var approvals: URL { support.appendingPathComponent("permissions.json") }
    static var catalog: URL { support.appendingPathComponent("catalog", isDirectory: true) }
    static var extensionData: URL { support.appendingPathComponent("ExtensionData", isDirectory: true) }
}

struct RecentsList: Equatable {
    struct Entry: Codable, Equatable {
        var ext: String
        var item: String?
        var title: String?
        var date: Date
    }

    enum Pick: Equatable {
        case wholeExtension(String)
        case item(ext: String, id: String, title: String)
    }

    static let limit = 60
    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) { self.entries = entries }

    mutating func record(_ entry: Entry) {
        entries.removeAll { $0.ext == entry.ext && $0.item == entry.item }
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    func lastUsed(ext: String, item: String) -> Date? {
        entries.first { $0.ext == ext && $0.item == item }?.date
    }

    func home(limit: Int, mode: (String) -> RecentsMode?) -> [Pick] {
        var out: [Pick] = []
        for e in entries where out.count < limit {
            switch mode(e.ext) {
            case .wholeExtension?:
                let pick = Pick.wholeExtension(e.ext)
                if !out.contains(pick) { out.append(pick) }
            case .actions?:
                if let id = e.item { out.append(.item(ext: e.ext, id: id, title: e.title ?? id)) }
            case .hidden?, nil:
                continue
            }
        }
        return out
    }
}

@MainActor
enum Recents {
    private(set) static var list: RecentsList = load()

    static func record(ext: String, item: (id: String, title: String)?, mode: RecentsMode) {
        guard mode != .hidden else { return }
        let keep = mode == .actions ? item : nil
        list.record(.init(ext: ext, item: keep?.id, title: keep?.title, date: Date()))
        try? JSONEncoder().encode(list.entries).write(to: Paths.recents, options: .atomic)
    }

    private static func load() -> RecentsList {
        if let data = try? Data(contentsOf: Paths.recents), let entries = try? JSONDecoder().decode([RecentsList.Entry].self, from: data) {
            return RecentsList(entries: entries)
        }
        let ids = (try? Data(contentsOf: Paths.recentExtensions)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let now = Date()
        return RecentsList(entries: ids.enumerated().map { .init(ext: $1, date: now.addingTimeInterval(-Double($0))) })
    }
}

enum Permissions {
    static func isGranted(_ p: Permission) -> Bool {
        switch p {
        case .accessibility: return AXIsProcessTrusted()
        case .screenRecording: return CGPreflightScreenCaptureAccess() || canReadOtherWindowTitles()
        case .automation: return automation != .denied
        }
    }

    enum AutomationState: Equatable { case granted, denied, notAsked }

    static let automationTargets = ["com.apple.Terminal", "com.apple.systemevents", "com.apple.finder"]

    static var automation: AutomationState { combine(automationTargets.map(automationState)) }

    static func combine(_ states: [AutomationState?]) -> AutomationState {
        if states.contains(.denied) { return .denied }
        if states.contains(.granted) { return .granted }
        return .notAsked
    }

    static func automationState(_ bundleID: String) -> AutomationState? {
        var target = AEAddressDesc()
        let id = Data(bundleID.utf8)
        let made = id.withUnsafeBytes { AECreateDesc(typeApplicationBundleID, $0.baseAddress, id.count, &target) }
        guard made == noErr else { return nil }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return nil
        }
    }

    private static func canReadOtherWindowTitles() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let owner = w[kCGWindowOwnerName as String] as? String, !["Window Server", "Dock"].contains(owner),
                  let name = w[kCGWindowName as String] as? String else { return false }
            return !name.isEmpty
        }
    }

    static func reset(_ p: Permission) {
        let service: String
        switch p {
        case .accessibility: service = "Accessibility"
        case .screenRecording: service = "ScreenCapture"
        case .automation: service = "AppleEvents"
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", service, Bundle.main.bundleIdentifier ?? "dev.slashlight.app"]
        try? task.run()
        task.waitUntilExit()
        request(p)
    }

    static let staleHint = "Already on in System Settings? That switch can belong to an earlier copy of Slashlight. Reset removes it and asks again for this copy."

    static func request(_ p: Permission) {
        switch p {
        case .accessibility:
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            openPane("Privacy_Accessibility")
        case .screenRecording:
            if !CGRequestScreenCaptureAccess() { openPane("Privacy_ScreenCapture") }
        case .automation:
            openPane("Privacy_Automation")
        }
    }

    static func title(_ p: Permission) -> String {
        switch p {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .automation: return "Automation"
        }
    }

    static func reason(_ p: Permission) -> String {
        switch p {
        case .accessibility: return "Needed to move windows and paste into other apps"
        case .screenRecording: return "Needed for window titles and thumbnails"
        case .automation: return "Needed to open commands in Terminal"
        }
    }

    private static func openPane(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}

struct Settings: Codable, Equatable {
    var hotkey: String = "opt+space"
    var hotkeys: [String: String] = [:]
    var windowManagementHotkeys: Bool = true
    var appearance: String = "system"
    var panelOpacity: Double = 0.85
    var panelBlur: Bool = true
    var disabledExtensions: [String] = []
    var autoInstallUpdates: Bool = true
    var betaUpdates: Bool = false
    var checkForUpdates: Bool = true
    var notifications: Bool = true
    var onboardingCompleted: Bool = false
    var installMarker: String?
    var updateInstalling: Bool = false
    var clipboardKeepHistory: Bool = true
    var clipboardForgetAfterDays: Int = 30

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        hotkeys = try c.decodeIfPresent([String: String].self, forKey: .hotkeys) ?? d.hotkeys
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if hotkeys["window-switcher/switch"] == nil,
           let old = try legacy.decodeIfPresent(String.self, forKey: .windowSwitcherHotkey), old != "opt+tab" {
            hotkeys["window-switcher/switch"] = old
        }
        windowManagementHotkeys = try c.decodeIfPresent(Bool.self, forKey: .windowManagementHotkeys) ?? d.windowManagementHotkeys
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? d.appearance
        panelOpacity = min(1, max(0.5, try c.decodeIfPresent(Double.self, forKey: .panelOpacity) ?? d.panelOpacity))
        panelBlur = try c.decodeIfPresent(Bool.self, forKey: .panelBlur) ?? d.panelBlur
        disabledExtensions = try c.decodeIfPresent([String].self, forKey: .disabledExtensions) ?? d.disabledExtensions
        autoInstallUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoInstallUpdates) ?? d.autoInstallUpdates
        betaUpdates = try c.decodeIfPresent(Bool.self, forKey: .betaUpdates) ?? d.betaUpdates
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? d.checkForUpdates
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? d.notifications
        onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? true
        installMarker = try c.decodeIfPresent(String.self, forKey: .installMarker)
        updateInstalling = try c.decodeIfPresent(Bool.self, forKey: .updateInstalling) ?? false
        clipboardKeepHistory = try c.decodeIfPresent(Bool.self, forKey: .clipboardKeepHistory) ?? d.clipboardKeepHistory
        clipboardForgetAfterDays = max(0, try c.decodeIfPresent(Int.self, forKey: .clipboardForgetAfterDays) ?? d.clipboardForgetAfterDays)
    }

    private enum LegacyKeys: String, CodingKey { case windowSwitcherHotkey }

    static func load() -> Settings {
        if let data = try? Data(contentsOf: Paths.settings), let s = try? JSONDecoder().decode(Settings.self, from: data) {
            return s
        }
        let s = DevSuite.isActive ? DevSuite.initialSettings() : Settings()
        s.save()
        return s
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: Paths.settings)
    }

    @MainActor
    func applyAppearance() {
        PanelStyle.shared.opacity = panelOpacity
        PanelStyle.shared.blur = panelBlur
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

enum Shell {
    static func run(_ command: String, timeout: TimeInterval = 30) async -> (status: Int32, output: String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
                p.arguments = ["-lc", command]
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: (-1, error.localizedDescription))
                    return
                }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                timer.cancel()
                cont.resume(returning: (p.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func openInTerminal(_ command: String) {
        let source = """
        tell application "Terminal"
            activate
            do script \(appleScriptString(command))
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Slashlight: Terminal AppleScript failed: \(error)") }
    }
}

enum Keyboard {
    static func pressPaste() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func toggle() throws {
        if isEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
    }
}

extension Date {
    var relative: String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        if abs(timeIntervalSinceNow) < 10 { return "just now" }
        return f.localizedString(for: self, relativeTo: Date())
    }
}
