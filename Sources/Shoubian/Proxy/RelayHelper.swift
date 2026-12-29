import Darwin
import Foundation
import Security
import SystemConfiguration

/// 特权代理助手协议常量，供主应用客户端与后台守护进程共同遵循。
enum RelayHelperProtocol {
    static let version = 1
    static let label = "com.tiwei.puar.helper"
    static let expectedBundleID = "com.tiwei.puar"
    static let binaryPath = "/Library/PrivilegedHelperTools/com.tiwei.puar.helper"
    static let plistPath = "/Library/LaunchDaemons/com.tiwei.puar.helper.plist"
    static let socketPath = "/var/run/com.tiwei.puar.helper.sock"
    static let maxMessageBytes = 64 * 1024
    static let coreLogURL = AppLog.helperLogDirectory.appendingPathComponent("mihomo.log")
}

/// 主应用对特权代理助手的当前可用状态。
enum RelayHelperState: Equatable, Sendable {
    case notInstalled
    case installedNotRunning
    case outdated(current: Int, required: Int)
    case ready(version: Int, pid: Int32)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var badgeText: String {
        switch self {
        case .notInstalled: "未启用"
        case .installedNotRunning: "服务未运行"
        case .outdated: "待更新"
        case .ready: "已启用"
        }
    }

    var summaryText: String {
        switch self {
        case .notInstalled:
            "尚未安装免密授权服务，切换系统代理或 TUN 模式时会弹出系统管理员授权。"
        case .installedNotRunning:
            "免密授权服务已安装但当前未运行，可重新启用以恢复免弹窗切换。"
        case let .outdated(current, required):
            "当前免密授权服务版本过旧（v\(current)，需要 v\(required)），请更新服务。"
        case let .ready(version, _):
            "免密授权服务运行中（v\(version)），切换系统代理与 TUN 模式均无需再次输入密码。"
        }
    }
}

/// 特权助手支持的白名单指令，严格禁止通用命令执行。
struct RelayHelperRequest: Codable, Sendable {
    enum Action: String, Codable, Sendable {
        case ping
        case setSystemProxy
        case restoreSystemProxy
        case startTun
        case stopTun
        case tunStatus
        case setFanControl
    }

    var action: Action
    var service: String?
    var port: Int?
    var journalDataBase64: String?
    var force: Bool?
    var corePath: String?
    var directory: String?
    var parentPid: Int32?
    var sessionId: String?
    var fanManual: Bool?
    var fanTargets: [Int: Int]?
}

struct RelayHelperResponse: Codable, Sendable {
    var ok: Bool
    var error: String?
    var version: Int?
    var pid: Int32?
    var sessionId: String?
    var running: Bool?
    var exitStatus: Int32?
    var exitReason: String?
    var lastLogTail: String?
    var journalDataBase64: String?
    var supportsFanControl: Bool?
    var fanAwaitingThermalYield: Bool?

    static func failure(_ message: String) -> RelayHelperResponse {
        RelayHelperResponse(ok: false, error: message)
    }
}

struct RelayHelperTunStatus: Equatable, Sendable {
    let running: Bool
    let pid: Int32?
    let exitStatus: Int32?
    let exitReason: String?
    let lastLogTail: String?
}

/// 对端连接者的内核身份凭证。
struct RelayHelperPeer: Sendable {
    let pid: pid_t
    let uid: uid_t
    let gid: gid_t
    let auditToken: Data?
}

/// 主应用侧与特权代理助手通信的客户端。
struct RelayHelperClient: Sendable {
    static let shared = RelayHelperClient()

    let socketPath: String
    let plistPath: String
    let binaryPath: String

    init(socketPath: String = RelayHelperProtocol.socketPath,
         plistPath: String = RelayHelperProtocol.plistPath,
         binaryPath: String = RelayHelperProtocol.binaryPath) {
        self.socketPath = socketPath
        self.plistPath = plistPath
        self.binaryPath = binaryPath
    }

    var isInstalledOnDisk: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: plistPath) && fm.isExecutableFile(atPath: binaryPath)
    }

    func status(timeout: TimeInterval = 0.8) -> RelayHelperState {
        if let pong = try? send(RelayHelperRequest(action: .ping), timeout: timeout), pong.ok {
            let ver = pong.version ?? 0
            if ver < RelayHelperProtocol.version {
                return .outdated(current: ver, required: RelayHelperProtocol.version)
            }
            return .ready(version: ver, pid: pong.pid ?? 0)
        }
        return isInstalledOnDisk ? .installedNotRunning : .notInstalled
    }

    func setSystemProxy(service: String, port: Int) throws -> Data {
        let response = try send(RelayHelperRequest(action: .setSystemProxy, service: service, port: port), timeout: 6)
        guard response.ok, let b64 = response.journalDataBase64, let data = Data(base64Encoded: b64) else {
            throw RelayError(response.error ?? "特权服务未能开启系统代理。")
        }
        return data
    }

    func restoreSystemProxy(service: String, journalData: Data, force: Bool) throws {
        let response = try send(RelayHelperRequest(
            action: .restoreSystemProxy,
            service: service,
            journalDataBase64: journalData.base64EncodedString(),
            force: force
        ), timeout: 6)
        guard response.ok else {
            throw RelayError(response.error ?? "特权服务未能恢复系统代理。")
        }
    }

    func startTun(corePath: String, directory: String, parentPid: Int32 = getpid()) throws -> (sessionId: String, pid: Int32) {
        let response = try send(RelayHelperRequest(
            action: .startTun,
            corePath: corePath,
            directory: directory,
            parentPid: parentPid
        ), timeout: 10)
        guard response.ok, let sessionId = response.sessionId, let pid = response.pid, pid > 1 else {
            throw RelayError(response.error ?? "特权服务未能启动虚拟网卡核心。")
        }
        return (sessionId, pid)
    }

    func stopTun(sessionId: String) throws {
        let response = try send(RelayHelperRequest(action: .stopTun, sessionId: sessionId), timeout: 8)
        guard response.ok else {
            throw RelayError(response.error ?? "特权服务未能停止虚拟网卡核心。")
        }
    }

    func tunStatus(sessionId: String) throws -> RelayHelperTunStatus {
        let response = try send(RelayHelperRequest(action: .tunStatus, sessionId: sessionId), timeout: 3)
        guard response.ok else {
            throw RelayError(response.error ?? "无法查询虚拟网卡状态。")
        }
        return RelayHelperTunStatus(
            running: response.running ?? false,
            pid: response.pid,
            exitStatus: response.exitStatus,
            exitReason: response.exitReason,
            lastLogTail: response.lastLogTail
        )
    }

    /// 检查当前运行中的特权守护进程是否支持 SMC 风扇温控指令。
    func supportsFanControl(timeout: TimeInterval = 0.8) -> Bool {
        guard let pong = try? send(RelayHelperRequest(action: .ping), timeout: timeout), pong.ok else {
            return false
        }
        return pong.supportsFanControl == true
    }

    /// 通过特权服务写入 SMC 风扇控制模式与各风扇目标转速；返回 `true` 表示仍在等待 `thermalmonitord` 放锁握手。
    @discardableResult
    func setFanControl(manual: Bool, targetRPMByIndex: [Int: Int], parentPid: Int32 = getpid()) throws -> Bool {
        let response = try send(RelayHelperRequest(
            action: .setFanControl,
            parentPid: parentPid,
            fanManual: manual,
            fanTargets: targetRPMByIndex
        ), timeout: 4)
        guard response.ok else {
            throw RelayError(response.error ?? "特权服务未能调整系统风扇转速。")
        }
        return response.fanAwaitingThermalYield == true
    }

    func send(_ request: RelayHelperRequest, timeout: TimeInterval = 5) throws -> RelayHelperResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RelayError("无法创建本地服务套接字。") }
        defer { Darwin.close(fd) }

        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        if tv.tv_sec == 0 && tv.tv_usec == 0 { tv.tv_usec = 500_000 }
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < maxLen else { throw RelayError("服务套接字路径过长。") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: pathBytes)
            buf[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw RelayError("特权授权服务未连接。")
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        try Self.writeAll(fd: fd, data: payload)
        let line = try Self.readLine(fd: fd, maxBytes: RelayHelperProtocol.maxMessageBytes)
        return try JSONDecoder().decode(RelayHelperResponse.self, from: line)
    }

    static func bundledHelperURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appendingPathComponent("Contents/Helpers/PuarHelper")
    }

    /// 只需用户授权一次，将独立签名的辅助程序安装为系统 LaunchDaemon，后续切换系统代理和 TUN 均免弹窗。
    func install(from executable: URL) async throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw RelayError("找不到免密授权服务组件（PuarHelper），请重新安装完整的 Puar 应用。")
        }
        AppLog.info("Helper", "开始安装特权授权服务", metadata: ["source": executable.path])
        let plist = Self.launchDaemonPlist(binaryPath: binaryPath)
        let tempPlist = FileManager.default.temporaryDirectory
            .appendingPathComponent("puar-helper-\(UUID().uuidString).plist")
        try plist.write(to: tempPlist, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempPlist) }

        let script = """
        on run argv
            set srcBin to item 1 of argv
            set dstBin to item 2 of argv
            set srcPlist to item 3 of argv
            set dstPlist to item 4 of argv
            set svcLabel to item 5 of argv
            set cmd to "/bin/mkdir -p /Library/PrivilegedHelperTools /Library/Logs/Puar && " & ¬
                "/bin/chmod 755 /Library/Logs/Puar && " & ¬
                "(/bin/launchctl bootout system/" & quoted form of svcLabel & " >/dev/null 2>&1 || true) && " & ¬
                "/bin/sleep 0.2 && " & ¬
                "/usr/bin/install -o root -g wheel -m 755 " & quoted form of srcBin & " " & quoted form of dstBin & " && " & ¬
                "(/usr/bin/xattr -d com.apple.quarantine " & quoted form of dstBin & " >/dev/null 2>&1 || true) && " & ¬
                "/usr/bin/codesign --verify --strict " & quoted form of dstBin & " && " & ¬
                "/usr/bin/install -o root -g wheel -m 644 " & quoted form of srcPlist & " " & quoted form of dstPlist & " && " & ¬
                "(/bin/launchctl enable system/" & quoted form of svcLabel & " >/dev/null 2>&1 || true) && " & ¬
                "/bin/launchctl bootstrap system " & quoted form of dstPlist & " && " & ¬
                "/bin/launchctl kickstart -k system/" & quoted form of svcLabel
            set reason to "Puar 需要一次管理员授权以安装本地代理授权服务。安装后切换系统代理和虚拟网卡（TUN）模式将不再反复弹窗。"
            try
                do shell script cmd with administrator privileges with prompt reason
                return "ok"
            on error errMsg number errNum
                if errNum is -128 then
                    return "cancelled"
                end if
                return "error:" & errMsg
            end try
        end run
        """
        let reply = try await Self.runAppleScript(script, arguments: [
            executable.path, binaryPath, tempPlist.path, plistPath, RelayHelperProtocol.label
        ])
        if reply == "cancelled" {
            AppLog.info("Helper", "用户取消了特权授权服务安装")
            throw RelayError("已取消安装免密授权服务。")
        }
        guard reply == "ok" else {
            AppLog.error("Helper", "安装特权授权服务失败", metadata: ["reply": reply])
            throw RelayError("安装免密授权服务失败：" + reply.replacingOccurrences(of: "error:", with: ""))
        }

        // 等待 launchd 拉起服务并创建监听套接字。
        for _ in 0..<40 {
            if status(timeout: 0.3).isReady {
                AppLog.info("Helper", "特权授权服务安装并就绪")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let launchSummary = Self.readLaunchctlSummary()
        AppLog.error("Helper", "特权授权服务安装后未能就绪", metadata: ["launchctl": launchSummary])
        throw RelayError("免密授权服务已写入，但尚未响应。请检查「系统设置 → 通用 → 登录项与扩展」中是否已允许后台项目。")
    }

    private static func readLaunchctlSummary() -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print", "system/" + RelayHelperProtocol.label]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            let interesting = text.components(separatedBy: .newlines).filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.hasPrefix("state =") || trimmed.hasPrefix("last exit reason") ||
                    trimmed.hasPrefix("job state =") || trimmed.hasPrefix("runs =")
            }
            return interesting.isEmpty ? text.prefix(240).description : interesting.joined(separator: "; ")
        } catch {
            return "读取失败：\(error.localizedDescription)"
        }
    }

    /// 卸载系统 LaunchDaemon 及相关文件。
    func uninstall() async throws {
        AppLog.info("Helper", "开始卸载特权授权服务")
        let script = """
        on run argv
            set dstBin to item 1 of argv
            set dstPlist to item 2 of argv
            set sockPath to item 3 of argv
            set svcLabel to item 4 of argv
            set cmd to "(/bin/launchctl bootout system/" & quoted form of svcLabel & " >/dev/null 2>&1 || true) && " & ¬
                "/bin/rm -f " & quoted form of dstPlist & " " & quoted form of dstBin & " " & quoted form of sockPath
            set reason to "Puar 需要管理员授权以移除本地代理授权服务。"
            try
                do shell script cmd with administrator privileges with prompt reason
                return "ok"
            on error errMsg number errNum
                if errNum is -128 then
                    return "cancelled"
                end if
                return "error:" & errMsg
            end try
        end run
        """
        let reply = try await Self.runAppleScript(script, arguments: [
            binaryPath, plistPath, socketPath, RelayHelperProtocol.label
        ])
        if reply == "cancelled" {
            AppLog.info("Helper", "用户取消了特权授权服务卸载")
            throw RelayError("已取消卸载免密授权服务。")
        }
        guard reply == "ok" else {
            AppLog.error("Helper", "卸载特权授权服务失败", metadata: ["reply": reply])
            throw RelayError("卸载免密授权服务失败：" + reply.replacingOccurrences(of: "error:", with: ""))
        }
        AppLog.info("Helper", "特权授权服务已卸载")
    }

    static func launchDaemonPlist(binaryPath: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(RelayHelperProtocol.label)</string>
            <key>AssociatedBundleIdentifiers</key>
            <array>
                <string>\(RelayHelperProtocol.expectedBundleID)</string>
            </array>
            <key>ProgramArguments</key>
            <array>
                <string>\(binaryPath)</string>
                <string>--helper-daemon</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardOutPath</key>
            <string>/Library/Logs/Puar/helper-stdout.log</string>
            <key>StandardErrorPath</key>
            <string>/Library/Logs/Puar/helper-stderr.log</string>
        </dict>
        </plist>
        """
    }

    private static func runAppleScript(_ source: String, arguments: [String]) async throws -> String {
        try await Task.detached {
            let p = Process()
            let output = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source, "--"] + arguments
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            try p.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    fileprivate static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.send(fd, base.advanced(by: written), raw.count - written, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw RelayError("与特权服务通信写入失败（errno=\(errno)）。")
                }
                if n == 0 { throw RelayError("与特权服务的连接已中断。") }
                written += n
            }
        }
    }

    fileprivate static func readLine(fd: Int32, maxBytes: Int) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while result.count < maxBytes {
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                throw RelayError("读取特权服务响应失败（errno=\(errno)）。")
            }
            if n == 0 { break }
            if let newline = buffer[0..<n].firstIndex(of: 0x0A) {
                result.append(contentsOf: buffer[0..<newline])
                return result
            }
            result.append(contentsOf: buffer[0..<n])
        }
        guard !result.isEmpty else { throw RelayError("特权服务未返回响应。") }
        return result
    }
}

/// 后台常驻的特权代理助手服务（由 launchd 以 root 启动：`--helper-daemon`），也支持在测试中以隔离路径启动。
final class RelayHelperDaemon: @unchecked Sendable {
    typealias PeerVerifier = @Sendable (RelayHelperPeer) throws -> Void
    typealias SystemProxySetter = @Sendable (String, Int) throws -> Data
    typealias SystemProxyRestorer = @Sendable (String, Data, Bool) throws -> Void
    typealias FanControlSetter = @Sendable (_ manual: Bool, _ targets: [Int: Int]) throws -> Void

    /// 供主程序入口绑定底层 AppleSMC root 写入处理器，测试时亦可注入模拟处理器。
    nonisolated(unsafe) static var defaultFanControlHandler: FanControlSetter?

    private final class ManagedTun: @unchecked Sendable {
        let sessionId: String
        let process: Process
        let directory: URL
        let parentPid: pid_t
        let corePath: String
        let lock = NSLock()
        var exitStatus: Int32?
        var exitReason: String?
        var recentLines = [String]()
        var stopRequestedReason: String?

        init(sessionId: String, process: Process, directory: URL, parentPid: pid_t, corePath: String) {
            self.sessionId = sessionId
            self.process = process
            self.directory = directory
            self.parentPid = parentPid
            self.corePath = corePath
        }

        func appendTail(_ lines: [String]) {
            guard !lines.isEmpty else { return }
            let clipped = lines.suffix(20).map { AppFileLogger.redact($0) }
            lock.lock()
            recentLines.append(contentsOf: clipped)
            if recentLines.count > 20 { recentLines.removeFirst(recentLines.count - 20) }
            lock.unlock()
        }

        func snapshot() -> (running: Bool, exitStatus: Int32?, exitReason: String?, tail: String?) {
            lock.lock()
            defer { lock.unlock() }
            let running = process.isRunning && exitStatus == nil
            let tail = recentLines.isEmpty ? nil : recentLines.suffix(8).joined(separator: "\n")
            return (running, exitStatus, exitReason, tail)
        }
    }

    let socketPath: String
    let helperLogger: AppFileLogger
    let coreLogger: AppFileLogger
    private let verifyPeer: PeerVerifier
    private let setProxyHandler: SystemProxySetter
    private let restoreProxyHandler: SystemProxyRestorer
    private let setFanHandler: FanControlSetter?
    private let requireRootOwnershipCheck: Bool
    private let stateQueue = DispatchQueue(label: "com.tiwei.puar.helper.state")
    private var listenFD: Int32 = -1
    private var stopped = false
    private var sessions = [String: ManagedTun]()
    private var activeSessionId: String?
    private var activeFanOwnerPid: pid_t?
    private var activeFanTargets: [Int: Int] = [:]
    private var activeFanAwaitingYield = false
    private var fanWatchRunning = false

    init(socketPath: String = RelayHelperProtocol.socketPath,
         helperLogger: AppFileLogger = AppLog.helper,
         coreLogger: AppFileLogger = AppFileLogger(directory: AppLog.helperLogDirectory,
                                                   fileName: "mihomo.log",
                                                   maxFileBytes: 5 * 1024 * 1024,
                                                   maxArchives: 3,
                                                   directoryPermissions: 0o755,
                                                   filePermissions: 0o644,
                                                   mirrorToOSLog: false),
         requireRootOwnershipCheck: Bool = true,
         verifyPeer: PeerVerifier? = nil,
         setProxyHandler: SystemProxySetter? = nil,
         restoreProxyHandler: SystemProxyRestorer? = nil,
         setFanHandler: FanControlSetter? = nil) {
        self.socketPath = socketPath
        self.helperLogger = helperLogger
        self.coreLogger = coreLogger
        self.requireRootOwnershipCheck = requireRootOwnershipCheck
        self.verifyPeer = verifyPeer ?? { peer in
            try RelayHelperDaemon.defaultVerifyPeer(peer)
        }
        self.setProxyHandler = setProxyHandler ?? { service, port in
            try RelayHelperDaemon.applySystemProxyAsRoot(service: service, port: port)
        }
        self.restoreProxyHandler = restoreProxyHandler ?? { service, data, force in
            try RelayHelperDaemon.restoreSystemProxyAsRoot(service: service, journalData: data, force: force)
        }
        self.setFanHandler = setFanHandler
    }

    /// 作为系统守护进程入口运行，阻塞直到收到退出信号。
    static func runAsSystemDaemon() -> Int32 {
        Darwin.signal(SIGPIPE, SIG_IGN)
        Darwin.signal(SIGHUP, SIG_IGN)
        let daemon = RelayHelperDaemon()
        let sigSources = [SIGTERM, SIGINT].map { number -> DispatchSourceSignal in
            Darwin.signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                daemon.helperLogger.log(.info, category: "Helper", "收到退出信号，准备清理并关闭服务",
                                        metadata: ["signal": String(number)], sync: true)
                daemon.stop()
            }
            source.resume()
            return source
        }
        defer { sigSources.forEach { $0.cancel() } }
        do {
            try daemon.startListening()
            daemon.acceptLoop()
            return 0
        } catch {
            daemon.helperLogger.log(.error, category: "Helper", "特权助手启动失败",
                                    metadata: ["error": error.localizedDescription], sync: true)
            return 1
        }
    }

    func startListening() throws {
        unlink(socketPath)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RelayError("无法创建监听套接字（errno=\(errno)）。") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            throw RelayError("监听套接字路径过长。")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            Darwin.close(fd)
            throw RelayError("绑定监听套接字失败（errno=\(code)）。")
        }
        chmod(socketPath, 0o666)
        guard Darwin.listen(fd, 16) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw RelayError("监听套接字失败（errno=\(code)）。")
        }
        listenFD = fd
        helperLogger.log(.info, category: "Helper", "特权代理助手已开始监听",
                         metadata: ["socket": socketPath, "version": String(RelayHelperProtocol.version), "uid": String(geteuid())],
                         sync: true)
    }

    func acceptLoop() {
        while true {
            let fd = stateQueue.sync { stopped ? Int32(-1) : listenFD }
            if fd < 0 { break }
            let clientFD = Darwin.accept(fd, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                let isStopped = stateQueue.sync { stopped }
                if isStopped { break }
                helperLogger.log(.warning, category: "Helper", "accept 返回错误", metadata: ["errno": String(errno)])
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    func stop() {
        let fdToClose: Int32 = stateQueue.sync {
            stopped = true
            let current = listenFD
            listenFD = -1
            return current
        }
        if fdToClose >= 0 {
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
        unlink(socketPath)
        stopAllManagedTuns(reason: "daemon_shutdown")
        restoreFanToSystemAutoIfNeeded(reason: "daemon_shutdown")
        helperLogger.log(.info, category: "Helper", "特权代理助手已停止", sync: true)
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let response: RelayHelperResponse
        do {
            let peer = try Self.readPeerIdentity(fd: fd)
            try verifyPeer(peer)
            let line = try RelayHelperClient.readLine(fd: fd, maxBytes: RelayHelperProtocol.maxMessageBytes)
            let request = try JSONDecoder().decode(RelayHelperRequest.self, from: line)
            response = dispatch(request, peer: peer)
        } catch {
            helperLogger.log(.warning, category: "Helper", "拒绝或处理请求失败",
                             metadata: ["error": error.localizedDescription])
            response = .failure(error.localizedDescription)
        }

        if var encoded = try? JSONEncoder().encode(response) {
            encoded.append(0x0A)
            try? RelayHelperClient.writeAll(fd: fd, data: encoded)
        }
    }

    private func dispatch(_ request: RelayHelperRequest, peer: RelayHelperPeer) -> RelayHelperResponse {
        switch request.action {
        case .ping:
            let runningPid: Int32? = stateQueue.sync {
                guard let id = activeSessionId, let session = sessions[id], session.snapshot().running else { return nil }
                return session.process.processIdentifier
            }
            let fanSupported = (setFanHandler ?? RelayHelperDaemon.defaultFanControlHandler) != nil
            return RelayHelperResponse(ok: true, version: RelayHelperProtocol.version, pid: getpid(),
                                       running: runningPid != nil, supportsFanControl: fanSupported)

        case .setFanControl:
            return handleSetFanControl(request, peer: peer)

        case .setSystemProxy:
            guard let service = request.service, !service.isEmpty, let port = request.port, (1...65535).contains(port) else {
                return .failure("无效的系统代理参数。")
            }
            do {
                let journal = try setProxyHandler(service, port)
                helperLogger.log(.info, category: "Helper", "已通过特权服务设置系统代理",
                                 metadata: ["service": service, "port": String(port), "peerPid": String(peer.pid)])
                return RelayHelperResponse(ok: true, journalDataBase64: journal.base64EncodedString())
            } catch {
                helperLogger.log(.error, category: "Helper", "设置系统代理失败",
                                 metadata: ["service": service, "port": String(port), "error": error.localizedDescription])
                return .failure(error.localizedDescription)
            }

        case .restoreSystemProxy:
            guard let service = request.service, !service.isEmpty,
                  let b64 = request.journalDataBase64, let data = Data(base64Encoded: b64) else {
                return .failure("无效的系统代理恢复参数。")
            }
            do {
                try restoreProxyHandler(service, data, request.force ?? false)
                helperLogger.log(.info, category: "Helper", "已通过特权服务恢复系统代理",
                                 metadata: ["service": service, "force": String(request.force ?? false), "peerPid": String(peer.pid)])
                return RelayHelperResponse(ok: true)
            } catch {
                helperLogger.log(.error, category: "Helper", "恢复系统代理失败",
                                 metadata: ["service": service, "error": error.localizedDescription])
                return .failure(error.localizedDescription)
            }

        case .startTun:
            return handleStartTun(request, peer: peer)

        case .stopTun:
            guard let sessionId = request.sessionId, !sessionId.isEmpty else {
                return .failure("缺少会话标识。")
            }
            return handleStopTun(sessionId: sessionId)

        case .tunStatus:
            guard let sessionId = request.sessionId, !sessionId.isEmpty else {
                return .failure("缺少会话标识。")
            }
            return handleTunStatus(sessionId: sessionId)
        }
    }

    private func handleSetFanControl(_ request: RelayHelperRequest, peer: RelayHelperPeer) -> RelayHelperResponse {
        guard (setFanHandler ?? RelayHelperDaemon.defaultFanControlHandler) != nil else {
            return .failure("当前特权服务未挂载风扇控制组件，请更新免密授权服务。")
        }
        guard let manual = request.fanManual else {
            return .failure("缺少风扇控制模式参数。")
        }
        let ownerPid = request.parentPid ?? peer.pid
        guard ownerPid == peer.pid else {
            return .failure("风扇控制进程身份不匹配。")
        }
        let targets = request.fanTargets ?? [:]
        do {
            let awaitingYield: Bool
            if let customHandler = setFanHandler {
                try customHandler(manual, targets)
                awaitingYield = false
            } else {
                let status = try AppleSMC.applyFanTargetsWithStatusAsRoot(manual: manual, targetRPMByIndex: targets)
                awaitingYield = (status == .awaitingThermalYield)
            }
            stateQueue.sync {
                activeFanOwnerPid = manual ? ownerPid : nil
                activeFanTargets = manual ? targets : [:]
                activeFanAwaitingYield = manual && awaitingYield
            }
            if manual {
                ensureFanOwnerWatchdog()
            }
            helperLogger.log(.info, category: "Helper", "已执行风扇温控指令",
                             metadata: ["manual": String(manual),
                                        "awaitingYield": String(awaitingYield),
                                        "peerPid": String(peer.pid),
                                        "fanCount": String(targets.count)])
            return RelayHelperResponse(ok: true, supportsFanControl: true, fanAwaitingThermalYield: awaitingYield)
        } catch {
            helperLogger.log(.error, category: "Helper", "设置风扇转速失败",
                             metadata: ["manual": String(manual), "error": error.localizedDescription])
            return .failure(error.localizedDescription)
        }
    }

    private func ensureFanOwnerWatchdog() {
        let shouldStart: Bool = stateQueue.sync {
            guard !fanWatchRunning, activeFanOwnerPid != nil else { return false }
            fanWatchRunning = true
            return true
        }
        guard shouldStart else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let self {
                let snapshot: (owner: pid_t, targets: [Int: Int], fastHandshake: Bool)? = self.stateQueue.sync {
                    guard !self.stopped, let owner = self.activeFanOwnerPid else { return nil }
                    return (owner, self.activeFanTargets, self.activeFanAwaitingYield)
                }
                guard let current = snapshot else {
                    self.stateQueue.sync { self.fanWatchRunning = false }
                    return
                }
                if CoreWatch.exited(current.owner) {
                    self.restoreFanToSystemAutoIfNeeded(reason: "owner_process_exited:\(current.owner)")
                    self.stateQueue.sync { self.fanWatchRunning = false }
                    return
                }
                // 当处于 M3/M4 Ftst 解锁握手期时，以 250ms 高频检测并在 thermalmonitord 放锁瞬间写入目标转速；
                // 平时每 1.5s 检查一次防止系统热守护进程意外将手动模式覆盖回 Mode 3。
                if !current.targets.isEmpty {
                    let needsReapply = current.fastHandshake || AppleSMC.shared.readFans().contains {
                        current.targets[$0.index] != nil && !$0.manualMode
                    }
                    if needsReapply,
                       let status = try? AppleSMC.applyFanTargetsWithStatusAsRoot(manual: true, targetRPMByIndex: current.targets),
                       status == .applied {
                        self.stateQueue.sync {
                            if self.activeFanAwaitingYield {
                                self.activeFanAwaitingYield = false
                            }
                        }
                    }
                }
                Thread.sleep(forTimeInterval: current.fastHandshake ? 0.25 : 1.5)
            }
        }
    }

    private func restoreFanToSystemAutoIfNeeded(reason: String) {
        let hadManualFan: Bool = stateQueue.sync {
            let active = activeFanOwnerPid != nil
            activeFanOwnerPid = nil
            activeFanTargets = [:]
            activeFanAwaitingYield = false
            return active
        }
        guard hadManualFan, let handler = (setFanHandler ?? RelayHelperDaemon.defaultFanControlHandler) else { return }
        do {
            try handler(false, [:])
            helperLogger.log(.info, category: "Helper", "已自动恢复系统原生风扇温控",
                             metadata: ["reason": reason], sync: true)
        } catch {
            helperLogger.log(.warning, category: "Helper", "恢复系统原生风扇温控失败",
                             metadata: ["reason": reason, "error": error.localizedDescription], sync: true)
        }
    }

    private func handleStartTun(_ request: RelayHelperRequest, peer: RelayHelperPeer) -> RelayHelperResponse {
        guard let corePath = request.corePath, !corePath.isEmpty,
              let dirPath = request.directory, !dirPath.isEmpty,
              let parentPid = request.parentPid, parentPid == peer.pid else {
            return .failure("虚拟网卡启动参数校验未通过。")
        }

        let directory = URL(fileURLWithPath: dirPath)
        do {
            try validateSessionDirectory(directory, expectedUID: peer.uid)
            try validateCoreBinary(at: corePath)
        } catch {
            helperLogger.log(.warning, category: "Helper", "拒绝启动虚拟网卡核心",
                             metadata: ["error": error.localizedDescription, "core": corePath, "peerPid": String(peer.pid)])
            return .failure(error.localizedDescription)
        }

        // 先回收旧的 TUN 会话，避免同时存在两个虚拟网卡核心造成路由表冲突。
        stopAllManagedTuns(reason: "replaced_by_new_session")

        let sessionId = UUID().uuidString
        let configFile = directory.appendingPathComponent("config.json")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: corePath)
        child.arguments = ["-d", directory.path, "-f", configFile.path]
        child.environment = ["PATH": "/usr/bin:/bin", "HOME": directory.path]
        child.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        child.standardOutput = outPipe
        child.standardError = outPipe

        let managed = ManagedTun(sessionId: sessionId, process: child, directory: directory,
                                 parentPid: parentPid, corePath: corePath)

        outPipe.fileHandleForReading.readabilityHandler = { [weak self, weak managed] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.components(separatedBy: .newlines).compactMap { rawLine -> String? in
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard !lines.isEmpty else { return }
            self?.coreLogger.appendProcessLines(lines, source: "mihomo-tun")
            managed?.appendTail(lines)
        }

        child.terminationHandler = { [weak self, weak managed] proc in
            outPipe.fileHandleForReading.readabilityHandler = nil
            guard let self, let managed else { return }
            let status = proc.terminationStatus
            let termKind = proc.terminationReason == .uncaughtSignal ? "signal" : "exit"
            managed.lock.lock()
            let explicitReason = managed.stopRequestedReason
            managed.exitStatus = status
            managed.exitReason = explicitReason ?? "\(termKind):\(status)"
            let tail = managed.recentLines.suffix(6).joined(separator: " || ")
            managed.lock.unlock()
            self.helperLogger.log(
                explicitReason == nil ? .error : .info,
                category: "Helper",
                "虚拟网卡核心已退出",
                metadata: ["session": managed.sessionId,
                           "pid": String(proc.processIdentifier),
                           "status": String(status),
                           "termKind": termKind,
                           "reason": explicitReason ?? "unexpected_exit",
                           "tail": tail.isEmpty ? "无输出" : tail],
                sync: true
            )
        }

        do {
            try child.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            helperLogger.log(.error, category: "Helper", "拉起虚拟网卡核心失败",
                             metadata: ["core": corePath, "error": error.localizedDescription])
            return .failure("启动虚拟网卡核心失败：\(error.localizedDescription)")
        }

        stateQueue.sync {
            sessions[sessionId] = managed
            activeSessionId = sessionId
            // 仅保留最近 5 条历史会话记录供客户端查询退出原因。
            if sessions.count > 5 {
                let stale = sessions.keys.filter { $0 != activeSessionId && sessions[$0]?.snapshot().running == false }
                for key in stale.prefix(sessions.count - 5) { sessions.removeValue(forKey: key) }
            }
        }

        helperLogger.log(.info, category: "Helper", "已启动虚拟网卡核心",
                         metadata: ["session": sessionId,
                                    "corePid": String(child.processIdentifier),
                                    "parentPid": String(parentPid),
                                    "core": corePath])
        startMonitoring(managed)
        return RelayHelperResponse(ok: true, pid: child.processIdentifier, sessionId: sessionId, running: true)
    }

    private func startMonitoring(_ managed: ManagedTun) {
        let stopMarker = managed.directory.appendingPathComponent("stop")
        DispatchQueue.global(qos: .utility).async { [weak self, weak managed] in
            while let self, let managed, managed.process.isRunning {
                if CoreWatch.exited(managed.parentPid) {
                    self.helperLogger.log(.warning, category: "Helper", "检测到主应用已退出，自动回收虚拟网卡核心",
                                          metadata: ["session": managed.sessionId, "parentPid": String(managed.parentPid)],
                                          sync: true)
                    self.terminate(managed, reason: "parent_exited")
                    return
                }
                if FileManager.default.fileExists(atPath: stopMarker.path) {
                    self.helperLogger.log(.info, category: "Helper", "检测到会话停止标记，回收虚拟网卡核心",
                                          metadata: ["session": managed.sessionId])
                    self.terminate(managed, reason: "stop_file")
                    return
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
    }

    private func handleStopTun(sessionId: String) -> RelayHelperResponse {
        let target: ManagedTun? = stateQueue.sync { sessions[sessionId] }
        guard let target else {
            return RelayHelperResponse(ok: true, running: false)
        }
        terminate(target, reason: "rpc_stop")
        let snap = target.snapshot()
        return RelayHelperResponse(ok: true, pid: target.process.processIdentifier, sessionId: sessionId,
                                   running: false, exitStatus: snap.exitStatus, exitReason: snap.exitReason,
                                   lastLogTail: snap.tail)
    }

    private func handleTunStatus(sessionId: String) -> RelayHelperResponse {
        let target: ManagedTun? = stateQueue.sync { sessions[sessionId] }
        guard let target else {
            return RelayHelperResponse(ok: true, sessionId: sessionId, running: false, exitReason: "unknown_session")
        }
        let snap = target.snapshot()
        return RelayHelperResponse(ok: true, pid: target.process.processIdentifier, sessionId: sessionId,
                                   running: snap.running, exitStatus: snap.exitStatus,
                                   exitReason: snap.exitReason, lastLogTail: snap.tail)
    }

    private func stopAllManagedTuns(reason: String) {
        let targets: [ManagedTun] = stateQueue.sync { Array(sessions.values) }
        for target in targets where target.process.isRunning {
            terminate(target, reason: reason)
        }
    }

    private func terminate(_ managed: ManagedTun, reason: String) {
        managed.lock.lock()
        if managed.stopRequestedReason == nil { managed.stopRequestedReason = reason }
        managed.lock.unlock()
        guard managed.process.isRunning else { return }
        managed.process.terminate()
        let until = ProcessInfo.processInfo.systemUptime + 3.0
        while managed.process.isRunning && ProcessInfo.processInfo.systemUptime < until {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if managed.process.isRunning {
            helperLogger.log(.warning, category: "Helper", "虚拟网卡核心未在宽限期内退出，执行强制终止",
                             metadata: ["session": managed.sessionId, "pid": String(managed.process.processIdentifier)],
                             sync: true)
            Darwin.kill(managed.process.processIdentifier, SIGKILL)
            managed.process.waitUntilExit()
        }
    }

    private func validateSessionDirectory(_ directory: URL, expectedUID: uid_t) throws {
        let name = directory.lastPathComponent
        guard name.hasPrefix("session-"), UUID(uuidString: String(name.dropFirst(8))) != nil else {
            throw RelayError("会话目录命名无效。")
        }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw RelayError("无法打开代理会话目录。") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw RelayError("无法校验代理会话目录权限。") }
        if requireRootOwnershipCheck {
            guard info.st_uid == expectedUID, (info.st_mode & 0o777) == 0o700 else {
                throw RelayError("会话目录归属或权限不符合要求。")
            }
        }
        let configFile = directory.appendingPathComponent("config.json")
        var cfgInfo = stat()
        guard lstat(configFile.path, &cfgInfo) == 0, (cfgInfo.st_mode & S_IFMT) == S_IFREG else {
            throw RelayError("会话配置文件缺失或类型无效。")
        }
        if requireRootOwnershipCheck {
            guard cfgInfo.st_uid == expectedUID else { throw RelayError("会话配置文件归属无效。") }
        }
    }

    private func validateCoreBinary(at path: String) throws {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        var info = stat()
        guard lstat(resolved.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: resolved.path) else {
            throw RelayError("核心文件不存在或不可执行。")
        }
        // 禁止任意用户可写的可执行文件被以特权拉起。
        if requireRootOwnershipCheck && (info.st_mode & S_IWOTH) != 0 {
            throw RelayError("核心文件权限不安全，拒绝以管理员身份执行。")
        }
        let file = try FileHandle(forReadingFrom: resolved)
        defer { try? file.close() }
        let header = try file.read(upToCount: 4)
        let signatures = ["cffaedfe", "feedfacf", "cafebabe", "bebafeca", "cafebabf", "bfbafeca"]
        guard let header, signatures.contains(header.map { String(format: "%02x", $0) }.joined()) else {
            throw RelayError("核心文件不是有效的 macOS 可执行程序。")
        }
    }

    private static func readPeerIdentity(fd: Int32) throws -> RelayHelperPeer {
        var pid: pid_t = 0
        var pidLen = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pidLen) == 0, pid > 0 else {
            throw RelayError("无法识别调用进程 PID。")
        }
        var cred = xucred()
        var credLen = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &credLen) == 0 else {
            throw RelayError("无法识别调用进程用户身份。")
        }
        var token = audit_token_t()
        var tokenLen = socklen_t(MemoryLayout<audit_token_t>.size)
        let tokenData: Data?
        if getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLen) == 0 {
            tokenData = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        } else {
            tokenData = nil
        }
        return RelayHelperPeer(pid: pid, uid: cred.cr_uid, gid: cred.cr_groups.0, auditToken: tokenData)
    }

    /// 校验对端进程是否为合法签名的 Puar 客户端，防止本机其他程序滥用特权服务。
    static func defaultVerifyPeer(_ peer: RelayHelperPeer) throws {
        guard let auditToken = peer.auditToken else {
            throw RelayError("无法获取调用方审计令牌，拒绝访问特权服务。")
        }
        var clientCode: SecCode?
        let attrs: [CFString: Any] = [kSecGuestAttributeAudit: auditToken]
        guard SecCodeCopyGuestWithAttributes(nil, attrs as CFDictionary, [], &clientCode) == errSecSuccess,
              let clientCode else {
            throw RelayError("无法解析调用方代码签名。")
        }
        guard SecCodeCheckValidity(clientCode, [], nil) == errSecSuccess else {
            throw RelayError("调用方代码签名无效，拒绝访问。")
        }
        var clientStatic: SecStaticCode?
        guard SecCodeCopyStaticCode(clientCode, [], &clientStatic) == errSecSuccess, let clientStatic else {
            throw RelayError("无法读取调用方静态签名。")
        }
        var clientInfoCF: CFDictionary?
        guard SecCodeCopySigningInformation(clientStatic, SecCSFlags(rawValue: kSecCSSigningInformation), &clientInfoCF) == errSecSuccess,
              let clientInfo = clientInfoCF as? [String: Any] else {
            throw RelayError("无法读取调用方签名信息。")
        }
        let clientID = clientInfo[kSecCodeInfoIdentifier as String] as? String
        guard clientID == RelayHelperProtocol.expectedBundleID else {
            throw RelayError("未经授权的应用标识（\(clientID ?? "未知")），拒绝访问。")
        }

        // 若特权服务自身带有 Apple TeamIdentifier，强制要求调用方团队标识一致。
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        if SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
           SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic {
            var selfInfoCF: CFDictionary?
            if SecCodeCopySigningInformation(selfStatic, SecCSFlags(rawValue: kSecCSSigningInformation), &selfInfoCF) == errSecSuccess,
               let selfInfo = selfInfoCF as? [String: Any],
               let selfTeam = selfInfo[kSecCodeInfoTeamIdentifier as String] as? String, !selfTeam.isEmpty {
                let clientTeam = clientInfo[kSecCodeInfoTeamIdentifier as String] as? String
                guard clientTeam == selfTeam else {
                    throw RelayError("调用方签名团队不匹配，拒绝访问。")
                }
            }
        }
    }

    private static func applySystemProxyAsRoot(service: String, port: Int) throws -> Data {
        guard let prefs = SCPreferencesCreate(nil, "PuarHelper" as CFString, nil) else {
            throw RelayError("特权服务无法打开系统网络配置。")
        }
        var createdJournal: Data?
        try SystemRelay.changePreferences(prefs, service: service, apply: true) { current in
            guard try SystemRelay.primary() == service else {
                throw RelayError("当前网络服务已变化，请重新开启系统代理。")
            }
            let journal = RelayJournal(service: service, current: current, port: port)
            createdJournal = try journal.data()
            return current.merging(journal.owned) { _, value in value }
        }
        guard let createdJournal else {
            // 若原设置已与目标完全一致，仍需生成对应快照供客户端追踪。
            guard let network = SCNetworkServiceCopy(prefs, service as CFString),
                  let proto = SCNetworkServiceCopyProtocol(network, kSCNetworkProtocolTypeProxies) else {
                throw RelayError("原网络服务已移除，请核对系统网络设置。")
            }
            let current = SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:]
            return try RelayJournal(service: service, current: current, port: port).data()
        }
        return createdJournal
    }

    private static func restoreSystemProxyAsRoot(service: String, journalData: Data, force: Bool) throws {
        let journal = try RelayJournal(data: journalData)
        guard journal.service == service else {
            throw RelayError("系统代理恢复快照与网络服务不匹配。")
        }
        guard let prefs = SCPreferencesCreate(nil, "PuarHelper" as CFString, nil) else {
            throw RelayError("特权服务无法打开系统网络配置。")
        }
        try SystemRelay.changePreferences(prefs, service: service, apply: true) { current in
            try journal.restored(current, force: force)
        }
    }
}
