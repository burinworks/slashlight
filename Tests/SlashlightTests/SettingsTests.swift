import Foundation
import Testing
@testable import Slashlight

@Suite("Settings")
struct SettingsTests {
    @Test func newSettingsStartTheWelcomeTour() {
        #expect(Settings().onboardingCompleted == false)
    }

    @Test func settingsFromBeforeTheTourSkipIt() throws {
        let old = #"{"hotkey": "cmd+space", "appearance": "dark"}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        #expect(s.hotkey == "cmd+space")
        #expect(s.onboardingCompleted)
    }

    @Test func onboardingFlagRoundTrips() throws {
        var s = Settings()
        s.onboardingCompleted = true
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        let fresh = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Settings()))
        #expect(fresh.onboardingCompleted == false)
    }

    @Test func olderFilesGetUpdateDefaults() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"hotkey": "cmd+space"}"#.utf8))
        #expect(s.hotkey == "cmd+space")
        #expect(s.autoInstallUpdates)
        #expect(!s.betaUpdates)
    }

    @Test func updateSwitchesRoundTrip() throws {
        var s = Settings()
        s.autoInstallUpdates = false
        s.betaUpdates = true
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func shortSummaryEmpty() {
        #expect(shortSummary(ExtensionPermissions()) == "No access")
    }

    @Test func shortSummaryNetworkAndFolder() throws {
        var p = ExtensionPermissions()
        p.network = .hosts(["api.example.com"])
        p.read = [try ExtensionPermissions.folder("~/Downloads")]
        #expect(shortSummary(p) == "Network · Downloads")
    }

    @Test func shortSummaryCapsAtThree() throws {
        var p = ExtensionPermissions()
        p.network = .any
        p.subprocesses = true
        p.open = true
        p.read = [try ExtensionPermissions.folder("~/Downloads")]
        p.background = true
        #expect(shortSummary(p) == "Network · Programs · Open +2")
    }

    @MainActor
    @Test func revokeThenAsk() {
        let store = ApprovalStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("revoke-\(UUID().uuidString).json"))
        var p = ExtensionPermissions()
        p.open = true
        store.approve(id: "x", fingerprint: "f", permissions: p)
        store.revoke(id: "x")
        #expect(store.decide(id: "x", fingerprint: "f", requested: p) == .ask(new: p, keep: nil, isUpdate: false))
    }
}
