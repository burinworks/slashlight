import AppKit
import SlashlightKit
import SwiftUI

struct ConsentRequest: Equatable {
    let id: String
    let title: String
    let source: String
    let lines: [PermissionLine]
    let why: [PermissionLine.Key: String]
    let isUpdate: Bool
    let isUndeclaredScript: Bool

    static let cantDo = "It can’t see your screen, type for you, read your clipboard, or read your other files."
    static let noReason = "No reason given"

    var header: String { isUpdate ? "\(title) now also wants to:" : "wants to:" }

    var note: String? {
        isUndeclaredScript ? "This script didn’t say what it needs. It can’t use the internet or read your files." : nil
    }

    func reason(for line: PermissionLine) -> String { why[line.key] ?? Self.noReason }

    static func why(_ raw: [String: String]?) -> [PermissionLine.Key: String] {
        var out: [PermissionLine.Key: String] = [:]
        for (key, text) in raw ?? [:] {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            switch key {
            case "network": out[.networkAny] = text; out[.networkHosts] = text
            case "files": out[.read] = out[.read] ?? text; out[.write] = out[.write] ?? text
            case "files.read": out[.read] = text
            case "files.write": out[.write] = text
            default: if let k = PermissionLine.Key(rawValue: key) { out[k] = text }
            }
        }
        return out
    }

    static func source(_ url: URL) -> String {
        let home = ExtensionPermissions.home.path
        let path = url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count > 4 else { return "from " + path }
        return "from " + parts[0] + "/…/" + parts.suffix(2).joined(separator: "/")
    }
}

struct ConsentView: View {
    let request: ConsentRequest
    let onAllow: () -> Void
    let onDeny: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "lock.shield")
                Text(request.title).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(request.source).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Text(request.header).font(.system(size: 13)).foregroundStyle(.secondary)
            if let note = request.note {
                Text(note).font(.system(size: 13))
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(request.lines, id: \.key) { line in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: Self.symbol(line.key)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.text).font(.system(size: 13, weight: .medium))
                            let reason = request.reason(for: line)
                            if reason == ConsentRequest.noReason {
                                Text(reason).font(.system(size: 12)).foregroundStyle(.tertiary)
                            } else {
                                Text("“\(reason)”").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .foregroundStyle(line.risk == .high ? Color.red : Color.primary)
                }
            }
            Text(ConsentRequest.cantDo).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Don’t Allow", action: onDeny)
                Button("Allow ↵", action: onAllow).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static func symbol(_ key: PermissionLine.Key) -> String {
        switch key {
        case .networkAny, .networkHosts: "globe"
        case .defaultSearch: "magnifyingglass"
        case .subprocesses: "terminal"
        case .open: "arrow.up.forward.app"
        case .write: "pencil"
        case .read: "folder"
        case .background: "clock"
        }
    }
}

struct ConsentKeyGate {
    static let delay: TimeInterval = 0.5
    let shownAt: Date

    func accepts(isRepeat: Bool, at now: Date = Date()) -> Bool {
        !isRepeat && now.timeIntervalSince(shownAt) >= Self.delay
    }
}

@MainActor
enum ConsentScreen {
    enum KeyAction { case allow, back, ignore }

    static func action(for key: String, isRepeat: Bool, gate: ConsentKeyGate, at now: Date = Date()) -> KeyAction? {
        switch key {
        case "return", "enter": return gate.accepts(isRepeat: isRepeat, at: now) ? .allow : .ignore
        case "escape": return .back
        default: return nil
        }
    }

    static func make(_ request: ConsentRequest, icon: Icon, extensionID: String?,
                     allow: @escaping () -> Void, deny: @escaping () -> Void,
                     next: @escaping () async -> Outcome?) -> ListView {
        let list = ListView(title: request.title, icon: icon, placeholder: "") { _ in [] }
        let keys = ConsentKeyGate(shownAt: Date())
        let finishAllow: (PaletteModel) -> Void = { model in
            allow()
            model.pop()
            Task { @MainActor in
                if let outcome = await next() { model.apply(outcome, extensionID: extensionID) }
            }
        }
        let finishDeny: (PaletteModel) -> Void = { model in
            deny()
            model.pop()
        }
        let height = CGFloat(170 + request.lines.count * 44 + (request.note == nil ? 0 : 36))
        let hosting = NSHostingView(rootView: ConsentView(request: request,
                                                          onAllow: { finishAllow(Host.shared.model) },
                                                          onDeny: { finishDeny(Host.shared.model) }))
        let screen = EmbeddedScreen(view: hosting, height: height,
                                    hints: { [PaletteModel.Hint(keys: "↵", label: "Allow"), PaletteModel.Hint(keys: "esc", label: "Back")] }
        ) { event, model in
            switch action(for: KeyCodes.key(for: event), isRepeat: event.isARepeat, gate: keys) {
            case .allow: finishAllow(model)
            case .back: model.pop()
            case .ignore: break
            case nil: return false
            }
            return true
        }
        screen.attach(to: list)
        return list
    }
}
