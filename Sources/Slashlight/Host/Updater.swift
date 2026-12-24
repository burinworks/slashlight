import AppKit
import Sparkle
import UserNotifications

struct UpdateNotice: Equatable {
    let title: String
    let body: String

    static func available(app: String, version: String) -> UpdateNotice {
        UpdateNotice(title: "\(app) \(version) is available", body: "Click to see what's new and install it.")
    }

    static func downloaded(app: String, version: String) -> UpdateNotice {
        UpdateNotice(title: "\(app) \(version) is ready to install", body: "Click to install it now, or it installs when you quit.")
    }
}

@MainActor
final class Updater: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate,
                     UNUserNotificationCenterDelegate {
    static let shared = Updater()
    static let checkInterval: TimeInterval = 8 * 60 * 60

    private static let noticeID = "update-available"

    private var controller: SPUStandardUpdaterController?
    private var beta = false
    private var notifiedVersion: String?
    private var notifications = true

    var isAvailable: Bool { controller != nil }

    func start(with settings: Settings) {
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else { return }
        beta = settings.betaUpdates
        UNUserNotificationCenter.current().delegate = self
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        apply(settings)
        if controller.updater.updateCheckInterval != Self.checkInterval {
            controller.updater.updateCheckInterval = Self.checkInterval
        }
        Task { await Notifications.access() }
        if settings.checkForUpdates { controller.updater.checkForUpdatesInBackground() }
    }

    func apply(_ settings: Settings) {
        guard let updater = controller?.updater else { return }
        notifications = settings.notifications
        if updater.automaticallyChecksForUpdates != settings.checkForUpdates {
            updater.automaticallyChecksForUpdates = settings.checkForUpdates
        }
        updater.automaticallyDownloadsUpdates = settings.autoInstallUpdates
        if settings.betaUpdates != beta {
            beta = settings.betaUpdates
            updater.resetUpdateCycleAfterShortDelay()
        }
    }

    @objc func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        beta ? ["beta"] : []
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        Host.shared.update { $0.updateInstalling = true }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        notify(.downloaded(app: BuildInfo.name, version: item.displayVersionString), version: item.versionString, needsUser: false)
        return false
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        !Notifications.canDeliver(setting: notifications, access: Notifications.lastAccess)
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if handleShowingUpdate {
            NSApp.activate(ignoringOtherApps: true)
        } else if !state.userInitiated {
            notify(.available(app: BuildInfo.name, version: update.displayVersionString), version: update.versionString, needsUser: true)
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        Notifications.remove(id: Self.noticeID)
    }

    private func notify(_ notice: UpdateNotice, version: String, needsUser: Bool) {
        guard notifiedVersion != version else { return }
        notifiedVersion = version
        Task {
            let access = notifications ? await Notifications.request(openingSettingsIfDenied: false) : .denied
            if access == .allowed {
                Notifications.post(id: Self.noticeID, title: notice.title, body: notice.body)
            } else if needsUser {
                checkForUpdates()
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in Updater.shared.checkForUpdates() }
        completionHandler()
    }
}
