import AppKit

@MainActor
enum SingleInstance {
    struct Instance: Equatable {
        let pid: pid_t
        let path: String?
    }

    enum Decision: Equatable {
        case run
        case handOff
        case replace([pid_t])
    }

    static func decide(myPath: String, others: [Instance]) -> Decision {
        if others.isEmpty { return .run }
        if others.contains(where: { $0.path == myPath }) { return .handOff }
        return .replace(others.map(\.pid))
    }

    static func claim(onShow: @escaping @MainActor () -> Void) {
        guard !DevSuite.isActive, !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }),
              Bundle.main.bundleURL.pathExtension == "app", let id = Bundle.main.bundleIdentifier else { return }
        let show = Notification.Name("\(id).show")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        let others = running.map { Instance(pid: $0.processIdentifier, path: $0.bundleURL.map(path)) }
        switch decide(myPath: path(Bundle.main.bundleURL), others: others) {
        case .run:
            break
        case .handOff:
            DistributedNotificationCenter.default().postNotificationName(show, object: nil, userInfo: nil, deliverImmediately: true)
            exit(0)
        case .replace(let pids):
            let old = running.filter { pids.contains($0.processIdentifier) }
            old.forEach { $0.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while old.contains(where: { !$0.isTerminated }), Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            old.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        }
        DistributedNotificationCenter.default().addObserver(forName: show, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onShow() }
        }
    }

    private static func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
}
