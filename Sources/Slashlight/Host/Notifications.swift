import AppKit
import UserNotifications

@MainActor
enum Notifications {
    enum Access: Equatable { case allowed, denied, notAsked }

    static var isSupported: Bool { Bundle.main.bundleURL.pathExtension == "app" && !DevSuite.isActive }

    private(set) static var lastAccess: Access = .notAsked

    static func isOn(setting: Bool, access: Access) -> Bool { setting && access == .allowed }

    static func canDeliver(setting: Bool, access: Access) -> Bool { setting && access != .denied }

    @discardableResult
    static func access() async -> Access {
        guard isSupported else { return .denied }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional: lastAccess = .allowed
        case .denied: lastAccess = .denied
        default: lastAccess = .notAsked
        }
        return lastAccess
    }

    @discardableResult
    static func request(openingSettingsIfDenied: Bool = true) async -> Access {
        guard isSupported else { return .denied }
        switch await access() {
        case .allowed: break
        case .notAsked:
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
            lastAccess = granted ? .allowed : .denied
        case .denied:
            if openingSettingsIfDenied { openSystemSettings() }
        }
        return lastAccess
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    static func post(id: String, title: String, body: String) {
        guard isSupported else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    static func remove(id: String) {
        guard isSupported else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}
