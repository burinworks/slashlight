import Foundation
import Testing
@testable import Slashlight

@Suite struct UpdateNoticeTests {
    @Test func checksEveryEightHours() {
        #expect(Updater.checkInterval == 28_800)
    }

    @Test func availableNamesAppAndVersion() {
        let notice = UpdateNotice.available(app: "Slashlight", version: "0.9.0")
        #expect(notice.title == "Slashlight 0.9.0 is available")
    }

    @Test func downloadedSaysItInstallsOnQuit() {
        let notice = UpdateNotice.downloaded(app: "Slashlight", version: "0.9.0")
        #expect(notice.title == "Slashlight 0.9.0 is ready to install")
        #expect(notice.body.contains("when you quit"))
    }

    @Test func olderSettingsCheckAndNotify() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"hotkey": "cmd+space"}"#.utf8))
        #expect(s.checkForUpdates)
        #expect(s.notifications)
    }

    @Test func checksAndNotificationsSwitchIndependently() throws {
        for (checks, notes) in [(true, true), (true, false), (false, true), (false, false)] {
            var s = Settings()
            s.checkForUpdates = checks
            s.notifications = notes
            let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
            #expect(back.checkForUpdates == checks)
            #expect(back.notifications == notes)
        }
    }

    @MainActor @Test func switchShowsOnOnlyWhenMacOSAllows() {
        #expect(Notifications.isOn(setting: true, access: .allowed))
        #expect(!Notifications.isOn(setting: true, access: .denied))
        #expect(!Notifications.isOn(setting: true, access: .notAsked))
        #expect(!Notifications.isOn(setting: false, access: .allowed))
    }

    @MainActor @Test func updateWindowOpensWhenNoNotificationCanArrive() {
        #expect(Notifications.canDeliver(setting: true, access: .notAsked))
        #expect(!Notifications.canDeliver(setting: true, access: .denied))
        #expect(!Notifications.canDeliver(setting: false, access: .allowed))
    }
}
