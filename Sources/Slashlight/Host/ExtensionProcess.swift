import Darwin
import Foundation

final class ExtensionProcess: @unchecked Sendable {
    let pid: pid_t
    let stdin: FileHandle?
    let stdout: FileHandle?

    private let lock = NSLock()
    private var exitStatus: Int32?
    private var exitWaiters: [(Int32) -> Void] = []
    private var proxy: HostFilterProxy?

    struct LaunchError: LocalizedError {
        let errorDescription: String?
    }

    static func environment(extensionID: String, sandbox: Sandbox? = nil) -> [String: String] {
        let parent = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": NSHomeDirectory(),
            "TMPDIR": NSTemporaryDirectory(),
            "LANG": parent["LANG"] ?? "en_US.UTF-8",
            "SLASHLIGHT_EXTENSION_ID": extensionID,
        ]
        for key in ["USER", "LOGNAME", "SHELL", "LC_ALL", "LC_CTYPE"] { env[key] = parent[key] }
        if let sandbox {
            env["TMPDIR"] = sandbox.tempFolder.path + "/"
            env["SLASHLIGHT_DATA_DIR"] = sandbox.dataFolder.path
            if let port = sandbox.proxyPort {
                let url = "http://127.0.0.1:\(port)"
                for key in ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy"] { env[key] = url }
            }
        }
        return env
    }

    init(executable: URL, arguments: [String], directory: URL, extensionID: String, sandbox: Sandbox?,
         pipeStdin: Bool, stdout outFD: Int32? = nil, stderr errFD: Int32? = nil) throws {
        var sandbox = sandbox
        var proxy: HostFilterProxy?
        if case .hosts(let hosts) = sandbox?.permissions.network, sandbox?.proxyPort == nil {
            proxy = try? HostFilterProxy(hosts: hosts)
            sandbox?.proxyPort = proxy?.port
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attrs: posix_spawnattr_t?
        posix_spawnattr_init(&attrs)
        defer { posix_spawnattr_destroy(&attrs) }

        var inPipe: Pipe?
        if pipeStdin {
            let pipe = Pipe()
            inPipe = pipe
            posix_spawn_file_actions_adddup2(&actions, pipe.fileHandleForReading.fileDescriptor, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        var outPipe: Pipe?
        let out: Int32
        if let outFD { out = outFD } else {
            let pipe = Pipe()
            outPipe = pipe
            out = pipe.fileHandleForWriting.fileDescriptor
        }
        posix_spawn_file_actions_adddup2(&actions, out, 1)
        posix_spawn_file_actions_adddup2(&actions, errFD ?? out, 2)
        posix_spawn_file_actions_addchdir_np(&actions, directory.path)

        var flags = Int16(POSIX_SPAWN_SETPGROUP)
        flags |= Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
        flags |= Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attrs, &all)
        posix_spawnattr_setsigmask(&attrs, &none)
        posix_spawnattr_setflags(&attrs, flags)
        posix_spawnattr_setpgroup(&attrs, 0)
        guard sandbox?.needsSlashlightsFolderAccess == true || Self.disclaim(&attrs) else {
            throw LaunchError(errorDescription: "This macOS can't start extensions separately from Slashlight's permissions")
        }

        var environment = Self.environment(extensionID: extensionID, sandbox: sandbox)
        environment["PWD"] = directory.path
        let env = environment.map { "\($0.key)=\($0.value)" }
        var program = executable
        var argv = [executable.path] + arguments
        if let sandbox {
            sandbox.prepare()
            program = Sandbox.executable
            argv = [program.path, "-p", sandbox.profile, "--"] + argv
        }
        var cArgs = argv.map { strdup($0) } + [nil]
        var cEnv = env.map { strdup($0) } + [nil]
        defer { (cArgs + cEnv).forEach { free($0) } }

        var child: pid_t = 0
        let rc = posix_spawn(&child, program.path, &actions, &attrs, &cArgs, &cEnv)
        guard rc == 0 else {
            proxy?.stop()
            throw LaunchError(errorDescription: "Couldn't start \(executable.lastPathComponent): \(String(cString: strerror(rc)))")
        }
        pid = child
        self.proxy = proxy
        try? inPipe?.fileHandleForReading.close()
        try? outPipe?.fileHandleForWriting.close()
        stdin = inPipe?.fileHandleForWriting
        stdout = outPipe?.fileHandleForReading

        let waiter = Thread { [self] in
            var raw: Int32 = 0
            var result: pid_t
            repeat { result = waitpid(child, &raw, 0) } while result == -1 && errno == EINTR
            guard result == child else { return }
            self.finish(raw)
        }
        waiter.name = "Slashlight: wait for \(executable.lastPathComponent) (\(child))"
        waiter.stackSize = 64 * 1024
        waiter.start()
    }

    var isRunning: Bool { lock.withLock { exitStatus == nil } }

    func onExit(_ handler: @escaping (Int32) -> Void) {
        lock.lock()
        if let status = exitStatus {
            lock.unlock()
            handler(status)
        } else {
            exitWaiters.append(handler)
            lock.unlock()
        }
    }

    func waitUntilExit() -> Int32 {
        let done = DispatchSemaphore(value: 0)
        var status: Int32 = 0
        onExit { status = $0; done.signal() }
        done.wait()
        return status
    }

    func terminate() {
        guard isRunning else { return }
        kill(-pid, SIGTERM)
    }

    func interrupt() {
        guard isRunning else { return }
        kill(-pid, SIGINT)
    }

    private func finish(_ raw: Int32) {
        let signal = raw & 0x7F
        let status = signal == 0 ? (raw >> 8) & 0xFF : 128 + signal
        lock.lock()
        exitStatus = status
        let waiters = exitWaiters
        exitWaiters.removeAll()
        lock.unlock()
        proxy?.stop()
        waiters.forEach { $0(status) }
    }

    private typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private typealias ResponsibleFor = @convention(c) (pid_t) -> pid_t

    private static let symbols = dlopen(nil, RTLD_NOW)

    private static func disclaim(_ attrs: UnsafeMutablePointer<posix_spawnattr_t?>) -> Bool {
        guard let sym = dlsym(symbols, "responsibility_spawnattrs_setdisclaim") else { return false }
        return unsafeBitCast(sym, to: Disclaim.self)(attrs, 1) == 0
    }

    static func responsiblePID(for pid: pid_t) -> pid_t? {
        guard let sym = dlsym(symbols, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFor.self)(pid)
    }
}
