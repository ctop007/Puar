import Darwin
import Foundation

/// 一次连接独占一个目录。普通核心由管道控制，虚拟网卡优先交由特权助手托管，未安装助手时回退单次授权看护。
@MainActor
final class RelayCoreSession {
    typealias Authorization = (URL, [String]) -> Process?
    let directory: URL
    let tun: Bool
    private enum Handle {
        case local(Process, Pipe)
        case tun(Process)
        case authorizing(Process)
        case elevated(pid_t)
        case helper(client: RelayHelperClient, sessionId: String, pid: pid_t)
    }
    private var handle: Handle?
    private var stopTask: Task<Void, Never>?
    private(set) var launchedViaHelper = false

    init(directory: URL, tun: Bool) { self.directory = directory; self.tun = tun }

    var isRunning: Bool {
        switch handle {
        case let .local(p, _), let .tun(p): return p.isRunning
        case .authorizing: return true
        case let .elevated(pid): return !CoreWatch.exited(pid)
        case let .helper(_, _, pid): return !CoreWatch.exited(pid)
        case nil: return false
        }
    }

    var managedPID: pid_t? {
        switch handle {
        case let .local(p, _), let .tun(p): return p.processIdentifier
        case let .elevated(pid): return pid
        case let .helper(_, _, pid): return pid
        case .authorizing, nil: return nil
        }
    }

    func launch(watcher: URL, core: String, authorize: Authorization,
                helperClient: RelayHelperClient? = nil,
                coreLogDirectory: URL? = nil) async throws {
        if tun, let helperClient {
            let helperState = await Task.detached(priority: .userInitiated) {
                helperClient.status(timeout: 0.6)
            }.value
            if helperState.isReady {
                AppLog.info("Proxy", "检测到免密授权服务就绪，通过特权服务启动虚拟网卡核心",
                            metadata: ["core": core, "dir": directory.lastPathComponent])
                let result = try await Task.detached(priority: .userInitiated) { [directory] in
                    try helperClient.startTun(corePath: core, directory: directory.path, parentPid: getpid())
                }.value
                handle = .helper(client: helperClient, sessionId: result.sessionId, pid: result.pid)
                launchedViaHelper = true
                AppLog.info("Proxy", "特权服务已启动虚拟网卡核心",
                            metadata: ["sessionId": result.sessionId, "corePid": String(result.pid)])
                return
            }
            AppLog.info("Proxy", "免密授权服务未就绪，回退单次管理员授权",
                        metadata: ["helperState": helperState.badgeText])
        }

        var args = ["--watch-core", core, directory.path]
        if tun { args.append(String(getpid())) }
        if tun, let prompt = authorize(watcher, args) {
            AppLog.info("Proxy", "发起系统管理员授权以启动虚拟网卡看护",
                        metadata: ["core": core, "dir": directory.lastPathComponent])
            let output = Pipe()
            prompt.standardInput = FileHandle.nullDevice
            prompt.standardOutput = output
            prompt.standardError = FileHandle.nullDevice
            let reply: String = try await withCheckedThrowingContinuation { continuation in
                prompt.terminationHandler = { _ in
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(returning: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                }
                do { try prompt.run(); handle = .authorizing(prompt) }
                catch { continuation.resume(throwing: RelayError("未能打开系统管理员授权窗口。")) }
            }
            handle = nil
            if reply == "cancelled" {
                AppLog.info("Proxy", "用户取消了虚拟网卡管理员授权")
                throw RelayError("已取消管理员授权，未能开启虚拟网卡模式。")
            }
            guard prompt.terminationStatus == 0, let pid = pid_t(reply), pid > 1 else {
                AppLog.error("Proxy", "管理员授权启动虚拟网卡看护失败",
                             metadata: ["status": String(prompt.terminationStatus), "reply": reply])
                throw RelayError("未能以管理员权限启动虚拟网卡看护，请检查授权和所选核心。")
            }
            handle = .elevated(pid)
            AppLog.info("Proxy", "虚拟网卡看护已通过管理员授权启动", metadata: ["watcherPid": String(pid)])
        } else {
            let p = Process(), input = tun ? nil : Pipe()
            p.executableURL = watcher; p.arguments = args
            if let coreLogDirectory {
                var env = ProcessInfo.processInfo.environment
                env[CoreWatch.logDirectoryEnvKey] = coreLogDirectory.path
                p.environment = env
            }
            if let input { p.standardInput = input } else { p.standardInput = FileHandle.nullDevice }
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run()
            handle = input.map { .local(p, $0) } ?? .tun(p)
            AppLog.info("Proxy", "代理核心看护已启动",
                        metadata: ["tun": String(tun), "watcherPid": String(p.processIdentifier), "dir": directory.lastPathComponent])
        }
    }

    func requestStop() throws {
        if case let .local(_, pipe) = handle {
            try pipe.fileHandleForWriting.close()
            return
        }
        if case let .helper(client, sessionId, _) = handle {
            if FileManager.default.fileExists(atPath: directory.path) {
                try? Data().write(to: directory.appendingPathComponent("stop"), options: .atomic)
            }
            if stopTask == nil {
                stopTask = Task.detached(priority: .userInitiated) {
                    do {
                        try client.stopTun(sessionId: sessionId)
                    } catch {
                        AppLog.warn("Proxy", "通知特权服务停止虚拟网卡失败，已回退停止标记文件",
                                    metadata: ["sessionId": sessionId, "error": error.localizedDescription])
                    }
                }
            }
            return
        }
        guard tun, FileManager.default.fileExists(atPath: directory.path) else { return }
        try Data().write(to: directory.appendingPathComponent("stop"), options: .atomic)
        if case let .authorizing(prompt) = handle, prompt.isRunning {
            // 撤销整次会话；已启动的看护能识别原目录被移除，迟到的看护则拿不到配置。
            try? FileManager.default.removeItem(at: directory)
            prompt.terminate()
        }
    }

    /// 进程退出时查询特权服务保留的退出码与最后几行核心错误，方便定位意外断连。
    func fetchExitDiagnostics() async -> String? {
        guard case let .helper(client, sessionId, _) = handle else { return nil }
        return await Task.detached(priority: .utility) {
            guard let status = try? client.tunStatus(sessionId: sessionId) else { return nil }
            var parts = [String]()
            if let reason = status.exitReason { parts.append("reason=\(reason)") }
            if let code = status.exitStatus { parts.append("exitCode=\(code)") }
            if let tail = status.lastLogTail, !tail.isEmpty { parts.append("tail=\(tail)") }
            return parts.isEmpty ? nil : parts.joined(separator: " | ")
        }.value
    }

    func waitForExit() async throws {
        if let pendingStop = stopTask {
            await pendingStop.value
            stopTask = nil
        }
        let until = ProcessInfo.processInfo.systemUptime + 5
        while isRunning {
            guard ProcessInfo.processInfo.systemUptime < until else { throw RelayError("上一次代理核心尚未退出，请稍后重试。") }
            try await Task.sleep(for: .milliseconds(50))
        }
        try? FileManager.default.removeItem(at: directory)
    }

    nonisolated static func authorization(watcher: URL, arguments: [String]) -> Process? {
        var info = stat()
        if geteuid() == 0 || (stat(arguments[1], &info) == 0 && info.st_uid == 0 && info.st_mode & S_ISUID != 0) { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // 脚本固定，路径和参数只通过参数数组传递，每一项由系统单独做 shell 单引号转义；通过 nohup 防止子 Shell 结束发送 SIGHUP。
        p.arguments = ["-e", """
        on run argv
            set cmd to "/usr/bin/nohup "
            repeat with arg in argv
                set cmd to cmd & (quoted form of (contents of arg)) & " "
            end repeat
            set reason to "Puar 需要管理员权限来开启虚拟网卡。仅在信任此核心时允许：" & (item 3 of argv)
            try
                return do shell script (cmd & "</dev/null >/dev/null 2>&1 & /bin/echo $!") with administrator privileges with prompt reason
            on error number -128
                return "cancelled"
            end try
        end run
        """, "--", watcher.path] + arguments
        return p
    }
}
