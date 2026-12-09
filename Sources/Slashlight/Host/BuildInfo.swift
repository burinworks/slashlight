import AppKit

enum BuildInfo {
    enum Channel: String {
        case local, pr, test, beta, stable
    }

    private static let info = Bundle.main.infoDictionary ?? [:]

    static let channel: Channel = Bundle.main.bundleURL.pathExtension == "app"
        ? (info["SlashlightChannel"] as? String).flatMap(Channel.init(rawValue:)) ?? .stable
        : .local

    static let name: String = info["CFBundleName"] as? String ?? "Slashlight Dev"
    static let version: String = (info["CFBundleShortVersionString"] as? String) ?? "dev"
    static let buildNumber: String = (info["CFBundleVersion"] as? String) ?? "0"
    static let commit: String = (info["SlashlightCommit"] as? String) ?? ""
    static let pullRequest: String = (info["SlashlightPullRequest"] as? String) ?? ""

    static var isPreview: Bool { channel == .local || channel == .pr || channel == .test }

    static var tag: String? {
        switch channel {
        case .local: return commit.isEmpty ? "Local build" : "Local build · \(commit)"
        case .pr: return pullRequest.isEmpty ? "PR build \(buildNumber)" : "PR #\(pullRequest) · on test \(buildNumber)"
        case .test: return "Test · build \(buildNumber)"
        case .beta: return "Beta · build \(buildNumber)"
        case .stable: return nil
        }
    }

    static var badge: String? {
        switch channel {
        case .local: return "DEV"
        case .pr: return "PR"
        case .test: return "TEST \(buildNumber)"
        case .beta, .stable: return nil
        }
    }

    static var fullVersion: String {
        var s = "\(version) (build \(buildNumber))"
        if channel != .stable { s += " · \(channel.rawValue)" }
        if !commit.isEmpty, channel != .stable, channel != .beta { s += " · \(commit)" }
        return s
    }
}
