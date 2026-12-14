import Foundation

enum DevSuite {
    static let home: URL? = ProcessInfo.processInfo.environment["SLASHLIGHT_ISOLATED_HOME"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    static var isActive: Bool { home != nil }

    static func initialSettings() -> Settings {
        var s = Settings()
        s.onboardingCompleted = true
        s.disabledExtensions = ["files"]
        return s
    }
}
