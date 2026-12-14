import AppKit
import ServiceManagement

@MainActor
enum Install {
    static var marker: String? {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let attrs = try? FileManager.default.attributesOfItem(atPath: Bundle.main.bundlePath),
              let file = attrs[.systemFileNumber], let disk = attrs[.systemNumber] else { return nil }
        return "\(disk):\(file)"
    }

    static func noteLaunch() {
        guard let marker else { return }
        let s = Host.shared.settings
        guard marker != s.installMarker || s.updateInstalling else { return }
        let reinstalled = s.installMarker != nil && marker != s.installMarker && !s.updateInstalling
        Host.shared.update {
            $0.installMarker = marker
            $0.updateInstalling = false
            if reinstalled { $0.onboardingCompleted = false }
        }
    }

    static func confirmUninstall() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Uninstall \(BuildInfo.name)?"
        alert.informativeText = "Moves \(Bundle.main.bundleURL.lastPathComponent) to the Trash, removes its permissions and its login item, and quits. Installing it again starts with the welcome tour."
        alert.alertStyle = .warning
        let data = NSButton(checkboxWithTitle: "Also delete settings, clipboard history, snippets, scripts and extensions", target: nil, action: nil)
        data.state = .on
        alert.accessoryView = data
        alert.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        uninstall(deleteData: data.state == .on)
    }

    static func uninstall(deleteData: Bool) {
        try? SMAppService.mainApp.unregister()
        if let id = Bundle.main.bundleIdentifier {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            task.arguments = ["reset", "All", id]
            try? task.run()
            task.waitUntilExit()
        }
        if deleteData {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: ClipboardVault.service] as CFDictionary)
            try? FileManager.default.removeItem(at: Paths.support)
        } else {
            Host.shared.update { $0.onboardingCompleted = false }
        }
        let app = Bundle.main.bundleURL
        if app.pathExtension == "app" {
            NSWorkspace.shared.recycle([app]) { _, _ in
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        } else {
            NSApp.terminate(nil)
        }
    }

    static func resetOnboarding() {
        Host.shared.update { $0.onboardingCompleted = false }
        OnboardingWindowController.shared.show()
    }
}
