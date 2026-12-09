import AppKit
import SlashlightKit

/// Adapter for an extension that runs as its own process and speaks `Wire` JSON over stdin/stdout.
///
/// Installed as `~/Library/Application Support/Slashlight/Extensions/<name>/manifest.json`:
/// ```json
/// { "id": "hello", "title": "Hello", "icon": "sf:hand.wave",
///   "triggers": ["commands", "command:hello"], "exec": ["./hello-extension"] }
/// ```
@MainActor
final class ExternalExtension: Extension {
    struct FileManifest: Codable {
        var id: String
        var title: String
        var subtitle: String?
        var icon: String?
        var version: String?
        var author: String?
        var triggers: [String]
        /// "actions" | "extension" (default) | "none": what Recent on the home screen shows.
        var recents: String?
        /// Executable and arguments; relative paths resolve against the extension folder.
        var exec: [String]
        /// What it needs beyond answering searches. See docs/extension-permissions.md.
        var permissions: ExtensionPermissions.FileBlock?
        /// One sentence per permission, written by the author.
        var why: [String: String]?
        /// Actions the user can run with a key; see docs/extension-protocol.md.
        var hotkeys: [FileHotkey]?
    }

    struct FileHotkey: Codable {
        var id: String
        var title: String
        /// "global" | "local"
        var scope: String
        /// "cmd+shift+j"; absent leaves the action without a key until the user sets one.
        var `default`: String?
    }

    private let file: FileManifest
    private let directory: URL
    let requested: ExtensionPermissions
    private(set) var granted = ExtensionPermissions()
    private let approvals: ApprovalStore
    private let onDeny: @MainActor (String) -> Void
    private let notify: @MainActor (String) -> Void
    private var decision: LaunchDecision?
    private var fingerprint = ""
    private var announceUpdate = false
    private var process: ExtensionProcess?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<Wire.Message, Error>] = [:]
    /// Detail areas of pushed screens that are still open, by view id. Dropped when the screen is.
    private var details: [String: DetailModel] = [:]

    struct ProtocolError: LocalizedError {
        var errorDescription: String?
    }

    /// Checks the manifest: a valid id that isn't a built-in's, permissions that can be granted, and triggers
    /// that agree with them.
    init(file: FileManifest, directory: URL, reservedIDs: Set<String> = [],
         approvals: ApprovalStore? = nil,
         onDeny: @escaping @MainActor (String) -> Void = { id in Host.shared.update { if !$0.disabledExtensions.contains(id) { $0.disabledExtensions.append(id) } } },
         notify: @escaping @MainActor (String) -> Void = { Host.shared.showHUD($0) }) throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard !file.id.isEmpty, file.id.allSatisfy({ allowed.contains($0) }), !file.id.hasPrefix(".") else {
            throw ProtocolError(errorDescription: "id \"\(file.id)\": use lowercase letters, digits, - _ and .")
        }
        guard !reservedIDs.contains(file.id), file.id != "scripts" else {
            throw ProtocolError(errorDescription: "id \"\(file.id)\" belongs to a built-in extension")
        }
        let permissions = try ExtensionPermissions(file.permissions)
        if file.triggers.contains("default") && !permissions.defaultSearch {
            throw ProtocolError(errorDescription: "uses the default trigger without \"defaultSearch\": true in permissions")
        }
        for hk in file.hotkeys ?? [] {
            guard !hk.id.isEmpty, hk.id != "open", hk.id.allSatisfy({ allowed.contains($0) }) else {
                throw ProtocolError(errorDescription: "hotkey id \"\(hk.id)\": use lowercase letters, digits, - _ and . (not \"open\")")
            }
            guard let scope = HotkeyAction.Scope(rawValue: hk.scope) else {
                throw ProtocolError(errorDescription: "hotkey \"\(hk.id)\": scope must be \"global\" or \"local\"")
            }
            if let d = hk.default {
                guard let s = Shortcut(string: d), KeyCodes.code(for: s.key) != nil else {
                    throw ProtocolError(errorDescription: "hotkey \"\(hk.id)\": can't read the key \"\(d)\"")
                }
                guard HotkeyMap.isAllowed(s, scope: scope == .global ? .global : .local) else {
                    throw ProtocolError(errorDescription: "hotkey \"\(hk.id)\": a global key needs cmd, opt or ctrl")
                }
                if let reason = ReservedKeys.standardReason(s, scope: scope == .global ? .global : .local) {
                    throw ProtocolError(errorDescription: "hotkey \"\(hk.id)\": \(reason)")
                }
            }
        }
        if Set((file.hotkeys ?? []).map(\.id)).count != (file.hotkeys ?? []).count {
            throw ProtocolError(errorDescription: "two hotkeys share an id")
        }
        self.file = file
        self.directory = directory
        self.requested = permissions
        self.approvals = approvals ?? .shared
        self.onDeny = onDeny
        self.notify = notify
    }

    var isRunning: Bool { process?.isRunning == true }

    private func decide() {
        guard decision == nil else { return }
        fingerprint = (try? ExtensionFingerprint.cached(folder: directory).hash) ?? ""
        let d = approvals.decide(id: file.id, fingerprint: fingerprint, requested: requested)
        decision = d
        switch d {
        case .run(let p): granted = p
        case .runUpdated(let p):
            granted = p
            announceUpdate = true
        case .ask(_, let keep, _): granted = keep ?? ExtensionPermissions()
        }
    }

    func consentRequest() -> ConsentRequest? {
        decide()
        guard case .ask(let new, _, let isUpdate) = decision else { return nil }
        return ConsentRequest(id: file.id, title: file.title, source: ConsentRequest.source(directory), lines: new.lines,
                              why: ConsentRequest.why(file.why), isUpdate: isUpdate, isUndeclaredScript: false)
    }

    var pendingConsent: ConsentRequest? { consentRequest() }

    func allow() {
        decide()
        guard case .ask = decision else { return }
        approvals.approve(id: file.id, fingerprint: fingerprint, permissions: requested)
        stopProcess()
        decision = .run(requested)
        granted = requested
    }

    func deny() {
        stopProcess()
        onDeny(file.id)
    }

    private func stopProcess() {
        if process?.isRunning == true { send(Wire.Request(type: "shutdown", id: 0)) }
        process?.terminate()
        process = nil
    }

    private func consentScreen(_ request: ConsentRequest) -> ListView {
        ConsentScreen.make(request, icon: manifest.icon, extensionID: file.id,
                           allow: { [weak self] in self?.allow() },
                           deny: { [weak self] in self?.deny() },
                           next: { [weak self] in self?.rootView().map(Outcome.push) })
    }

    static func discover(in root: URL, reservedIDs: Set<String> = []) -> [Extension] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
            do {
                return try ExternalExtension(file: try JSONDecoder().decode(FileManifest.self, from: data), directory: dir,
                                             reservedIDs: reservedIDs)
            } catch {
                NSLog("Slashlight: didn't load \(dir.path): \(error.localizedDescription)")
                return nil
            }
        }
    }

    /// `ExtensionData/<id>`, not a built-in's folder: an extension never sees Slashlight's own data.
    private var sandbox: Sandbox {
        let folders = Sandbox.folders(extensionID: file.id)
        return Sandbox(permissions: granted, ownFolder: directory, dataFolder: folders.data, tempFolder: folders.temp)
    }

    override var manifest: Manifest {
        Manifest(id: file.id, title: file.title, subtitle: file.subtitle, icon: Wire.decodeIcon(file.icon),
                 version: file.version ?? "1.0", author: file.author,
                 recents: file.recents.flatMap(RecentsMode.init(rawValue:)) ?? .wholeExtension)
    }

    override var triggers: [Trigger] { file.triggers.compactMap(Wire.decodeTrigger) }

    /// Each press sends a `hotkey` request; the extension answers with an outcome, as for `run`.
    override var hotkeys: [HotkeyAction] {
        (file.hotkeys ?? []).compactMap { hk in
            guard let scope = HotkeyAction.Scope(rawValue: hk.scope) else { return nil }
            return HotkeyAction(id: hk.id, title: hk.title, scope: scope, default: hk.default.flatMap(Shortcut.init(string:))) { [weak self] pressed in
                guard let self else { return .stay }
                let reply = try await self.request(Wire.Request(type: "hotkey", id: 0, query: pressed.string, actionId: hk.id))
                return self.outcome(reply.outcome)
            }
        }
    }

    override func deactivate() async {
        stopProcess()
        decision = nil
    }

    func suspendForeground() async {
        guard !granted.background else { return }
        await deactivate()
    }

    override func rootView() -> ListView? {
        if let request = pendingConsent { return consentScreen(request) }
        return super.rootView()
    }

    override func search(_ query: Query) async throws -> [Section] {
        if let request = pendingConsent {
            let item = Item(id: "consent", title: "Allow \(file.title)?", subtitle: request.lines.map(\.text).joined(separator: " · "),
                            icon: .symbol("lock.shield"),
                            primary: Action("Review Permissions") { [weak self] in
                                guard let self, let request = self.pendingConsent else { return .stay }
                                return .push(self.consentScreen(request))
                            })
            return [Section(file.title, [item])]
        }
        return try await search(query, view: nil)
    }

    /// `view` is the pushed screen the query belongs to; `nil` for the root screen (v1).
    private func search(_ query: Query, view: String?) async throws -> [Section] {
        let reply = try await request(Wire.Request(type: "search", id: 0, query: query.text,
                                                    mode: Wire.modeString(query.mode), filter: query.filter, view: view))
        return (reply.sections ?? []).map { s in
            Section(s.title, s.items.map { item($0, view: view) })
        }
    }

    private func item(_ w: Wire.WItem, view: String?) -> Item {
        let actions = w.actions.map { a in
            Action(a.title, id: a.id, shortcut: a.shortcut.flatMap(Shortcut.init(string:)), destructive: a.destructive ?? false) { [weak self] in
                guard let self else { return .close }
                let reply = try await self.request(Wire.Request(type: "run", id: 0, itemId: w.id, actionId: a.id, view: view))
                return self.outcome(reply.outcome)
            }
        }
        var item = Item(id: w.id, title: w.title, subtitle: w.subtitle, icon: Wire.decodeIcon(w.icon),
                        accessories: (w.accessories ?? []).map(Wire.decode),
                        primary: actions.first ?? Action("Close") { .close })
        item.actions = actions.isEmpty ? item.actions : actions
        return item
    }

    private func outcome(_ o: Wire.WOutcome?) -> Outcome {
        switch o?.type {
        case "stay": return .stay
        case "pop": return .pop
        case "hud": return .hud(o?.value ?? "")
        case "paste": return .paste(o?.value ?? "")
        case "push":
            guard let v = o?.view else { return .stay }
            return .push(listView(v))
        default: return .close
        }
    }

    private func listView(_ v: Wire.WView) -> ListView {
        // The lease lives as long as the screen's search closure, i.e. as long as the panel keeps the screen.
        let lease = ViewLease(id: v.id, owner: self)
        return ListView(title: v.title, icon: v.icon.map(Wire.decodeIcon) ?? manifest.icon,
                        placeholder: v.placeholder ?? "Search \(v.title)…", layout: Wire.decodeLayout(v.layout),
                        filters: v.filters ?? [], initialText: v.initialText ?? "", initialSelection: v.initialSelection ?? 0,
                        detail: details[v.id]) { [weak self] query in
            guard let self else { return [] }
            return try await self.search(query, view: lease.id)
        }
    }

    /// The panel dropped a pushed screen: let the extension free it.
    fileprivate func dispose(view id: String) {
        details.removeValue(forKey: id)
        if process?.isRunning == true { send(Wire.Request(type: "dispose", id: 0, view: id)) }
    }

    // MARK: Process plumbing

    private func request(_ req: Wire.Request) async throws -> Wire.Message {
        try launchIfNeeded()
        var req = req
        req.id = nextID
        req.supportDirectory = sandbox.dataFolder.path
        nextID += 1
        let id = req.id
        let reply: Wire.Message = try await withCheckedThrowingContinuation { cont in
            pending[id] = cont
            send(req)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                MainActor.assumeIsolated {
                    self?.pending.removeValue(forKey: id)?.resume(throwing: ProtocolError(errorDescription: "\(self?.file.title ?? "Extension") timed out"))
                }
            }
        }
        if reply.type == "error" { throw ProtocolError(errorDescription: reply.message ?? "extension error") }
        return reply
    }

    private func send(_ req: Wire.Request) {
        guard var data = try? JSONEncoder().encode(req) else { return }
        data.append(0x0A)
        try? stdin?.write(contentsOf: data)
    }

    func launchIfNeeded() throws {
        if process?.isRunning == true { return }
        decide()
        if case .ask(_, nil, _) = decision {
            throw ProtocolError(errorDescription: "\(file.title) needs your permission first")
        }
        if announceUpdate {
            announceUpdate = false
            notify("\(file.title) was updated")
        }
        guard let exe = file.exec.first else { throw ProtocolError(errorDescription: "manifest has empty exec") }
        let p = try ExtensionProcess(executable: exe.hasPrefix("/") ? URL(fileURLWithPath: exe) : directory.appendingPathComponent(exe),
                                     arguments: Array(file.exec.dropFirst()), directory: directory, extensionID: file.id,
                                     sandbox: sandbox, pipeStdin: true, stderr: FileHandle.standardError.fileDescriptor)
        p.stdout?.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(chunk) } }
        }
        p.onExit { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard self.process === p || self.process == nil else { return }
                    if self.process === p { self.decision = nil }
                    let waiting = self.pending
                    self.pending.removeAll()
                    waiting.values.forEach { $0.resume(throwing: ProtocolError(errorDescription: "\(self.file.title) exited")) }
                }
            }
        }
        process = p
        stdin = p.stdin
        buffer.removeAll()
    }

    private func receive(_ chunk: Data) {
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let msg = try? JSONDecoder().decode(Wire.Message.self, from: line) else {
                NSLog("Slashlight: [\(file.id)] bad message: \(String(decoding: line, as: UTF8.self))")
                continue
            }
            // Create a pushed screen's detail area now, so `detail` messages right behind the outcome have a target.
            if let v = msg.outcome?.view, let text = v.detail {
                details[v.id] = DetailModel(text: text, isRunning: v.running ?? false)
            }
            if let id = msg.id, let cont = pending.removeValue(forKey: id) {
                cont.resume(returning: msg)
                continue
            }
            switch msg.type {
            case "refresh": context.refresh()
            case "detail":
                guard let detail = details[msg.view ?? ""] else { break }
                if let text = msg.text { detail.text = msg.append == true ? detail.text + text : text }
                if let running = msg.running { detail.isRunning = running }
            case "hud": context.showHUD(msg.message ?? "")
            case "copy": context.copy(msg.text ?? "")
            case "outcome" where msg.outcome?.type == "close": context.close()
            default: break
            }
        }
    }
}

/// Captured by a pushed screen's search closure; tells the extension when the screen is gone.
private final class ViewLease {
    let id: String
    weak var owner: ExternalExtension?

    init(id: String, owner: ExternalExtension) {
        self.id = id
        self.owner = owner
    }

    deinit {
        let id = id, owner = owner
        DispatchQueue.main.async { MainActor.assumeIsolated { owner?.dispose(view: id) } }
    }
}
