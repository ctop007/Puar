import Darwin
import Foundation
import Network
import OSLog

enum MemoryRelief {
    /// 通知系统分配器回收空闲的脏内存页，降低大图操作或关窗后的驻留与交换占用。
    static func releaseUnusedHeap() {
        malloc_zone_pressure_relief(nil, 0)
    }
}

/// 日志级别，同时用于控制本地落盘日志与代理核心日志详细程度。
enum AppLogLevel: String, CaseIterable, Codable, Sendable {
    case debug = "debug"
    case info = "info"
    case warning = "warning"
    case error = "error"

    var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        }
    }

    var tag: String {
        switch self {
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warning: "WARN"
        case .error: "ERROR"
        }
    }

    var displayName: String {
        switch self {
        case .debug: "详细 (debug)"
        case .info: "常规 (info)"
        case .warning: "仅警告 (warning)"
        case .error: "仅错误 (error)"
        }
    }

    var osLogType: OSLogType {
        switch self {
        case .debug: .debug
        case .info: .info
        case .warning: .default
        case .error: .error
        }
    }
}

/// 进程级本地持久化日志写入器，负责脱敏、文件轮转、系统日志同步与异常兜底。
final class AppFileLogger: @unchecked Sendable {
    static let subsystem = "com.tiwei.puar"
    static let defaultMaxFileBytes: UInt64 = 5 * 1024 * 1024
    static let defaultMaxArchives = 5

    let directory: URL
    let fileName: String
    let fileURL: URL
    let maxFileBytes: UInt64
    let maxArchives: Int
    private let filePermissions: Int
    private let directoryPermissions: Int
    private let queue: DispatchQueue
    private let mirrorToOSLog: Bool
    private var loggers = [String: Logger]()
    private let isoFormatter: ISO8601DateFormatter
    private var fileHandle: FileHandle?
    private var currentBytes: UInt64 = 0
    private var currentInode: UInt64?

    deinit {
        try? fileHandle?.close()
    }

    init(directory: URL,
         fileName: String,
         maxFileBytes: UInt64 = AppFileLogger.defaultMaxFileBytes,
         maxArchives: Int = AppFileLogger.defaultMaxArchives,
         directoryPermissions: Int = 0o700,
         filePermissions: Int = 0o600,
         mirrorToOSLog: Bool = true) {
        self.directory = directory
        self.fileName = fileName
        self.fileURL = directory.appendingPathComponent(fileName)
        self.maxFileBytes = max(4096, maxFileBytes)
        self.maxArchives = max(1, maxArchives)
        self.directoryPermissions = directoryPermissions
        self.filePermissions = filePermissions
        self.mirrorToOSLog = mirrorToOSLog
        self.queue = DispatchQueue(label: "com.tiwei.puar.log." + fileName, qos: .utility)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        self.isoFormatter = formatter
    }

    func log(_ level: AppLogLevel, category: String, _ message: String, metadata: [String: String] = [:], sync: Bool = false) {
        let now = Date()
        let pid = getpid()
        let work = { [self] in
            let safeMessage = Self.redact(message)
            let suffix: String
            if metadata.isEmpty {
                suffix = ""
            } else {
                let sensitiveKeys: Set<String> = ["secret", "password", "token", "uuid", "apikey", "authorization", "obfs-password"]
                let pairs = metadata.keys.sorted().compactMap { key -> String? in
                    guard let value = metadata[key] else { return nil }
                    if sensitiveKeys.contains(key.lowercased()) {
                        return "\(key)=***"
                    }
                    return Self.redact("\(key)=\(value)")
                }
                suffix = pairs.isEmpty ? "" : " | " + pairs.joined(separator: " ")
            }
            let timestamp = isoFormatter.string(from: now)
            let line = "\(timestamp) [\(level.tag)] [\(category)] [pid:\(pid)] \(safeMessage)\(suffix)\n"
            appendRaw(line)
            if mirrorToOSLog {
                let osLogger = loggers[category] ?? {
                    let created = Logger(subsystem: Self.subsystem, category: category)
                    loggers[category] = created
                    return created
                }()
                osLogger.log(level: level.osLogType, "\(safeMessage, privacy: .public)\(suffix, privacy: .public)")
            }
        }
        if sync { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// 直接追加外部进程（如 Mihomo 核心）输出的单行，保留脱敏和滚动能力。
    func appendProcessLine(_ rawLine: String, source: String) {
        appendProcessLines([rawLine], source: source)
    }

    /// 批量追加外部进程输出的多行，合并为单次落盘写入以大幅降低磁盘 I/O 与锁竞争。
    func appendProcessLines(_ rawLines: [String], source: String) {
        let trimmedLines = rawLines.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard !trimmedLines.isEmpty else { return }
        let now = Date()
        queue.async { [self] in
            let timestamp = isoFormatter.string(from: now)
            var buffer = ""
            buffer.reserveCapacity(trimmedLines.count * 128)
            for trimmed in trimmedLines {
                buffer.append(timestamp)
                buffer.append(" [")
                buffer.append(source)
                buffer.append("] ")
                buffer.append(Self.redact(trimmed))
                buffer.append("\n")
            }
            appendRaw(buffer)
        }
    }

    func flush() {
        queue.sync {}
    }

    private func closeHandle() {
        if let handle = fileHandle {
            try? handle.close()
            fileHandle = nil
        }
        currentInode = nil
        currentBytes = 0
    }

    private func openHandleIfNeeded() throws -> FileHandle {
        if let handle = fileHandle {
            // 仅通过轻量 stat 检查文件是否被外部移除或替换，避免每条日志反复 open/close。
            var info = stat()
            if stat(fileURL.path, &info) == 0, UInt64(info.st_ino) == currentInode {
                return handle
            }
            closeHandle()
        }
        try ensureDirectory()
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil,
                          attributes: [.posixPermissions: filePermissions])
        }
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        var info = stat()
        if stat(fileURL.path, &info) == 0 {
            currentInode = UInt64(info.st_ino)
            currentBytes = UInt64(max(0, info.st_size))
        } else {
            currentInode = nil
            currentBytes = 0
        }
        fileHandle = handle
        return handle
    }

    private func appendRaw(_ line: String) {
        do {
            let data = Data(line.utf8)
            let incoming = UInt64(data.count)
            _ = try openHandleIfNeeded()
            if currentBytes + incoming > maxFileBytes && currentBytes > 0 {
                closeHandle()
                try rotateFiles()
            }
            let handle = try openHandleIfNeeded()
            try handle.write(contentsOf: data)
            currentBytes += incoming
        } catch {
            closeHandle()
            // 落盘失败不能影响主业务，回退输出到标准错误。
            fputs("[PuarLog] 写入日志失败: \(error.localizedDescription)\n", stderr)
        }
    }

    private func ensureDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: directoryPermissions])
        }
    }

    private func rotateFiles() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }

        let stem = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension
        func archiveURL(_ index: Int) -> URL {
            let name = ext.isEmpty ? "\(stem).\(index)" : "\(stem).\(index).\(ext)"
            return directory.appendingPathComponent(name)
        }

        let oldest = archiveURL(maxArchives)
        if fm.fileExists(atPath: oldest.path) {
            try? fm.removeItem(at: oldest)
        }
        if maxArchives > 1 {
            for index in stride(from: maxArchives - 1, through: 1, by: -1) {
                let src = archiveURL(index)
                let dst = archiveURL(index + 1)
                if fm.fileExists(atPath: src.path) {
                    try? fm.removeItem(at: dst)
                    try? fm.moveItem(at: src, to: dst)
                }
            }
        }
        let first = archiveURL(1)
        try? fm.removeItem(at: first)
        try fm.moveItem(at: fileURL, to: first)
    }

    private static let redactionKeywords = ["bearer", "token", "key", "secret", "pass", "auth", "uuid", "sub="]

    private static let redactionRules: [(NSRegularExpression, String)] = {
        let patterns: [(String, String)] = [
            (#"(?i)(Bearer\s+)[A-Za-z0-9._\-+/=]+"#, "$1***"),
            (#"(?i)([?&](?:token|key|secret|password|pass|auth|uuid|sub)=)[^&\s]+"#, "$1***"),
            (#"(?i)("?(?:password|secret|token|uuid|obfs-password|apiKey|authorization)"?\s*[:=]\s*"?)([^",\s}]+)"#, "$1***")
        ]
        return patterns.compactMap { pattern, template in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, template)
        }
    }()

    /// 脱敏规则：遮蔽 Bearer 令牌、节点密码字段与订阅查询凭据，防止敏感信息写入磁盘日志。
    static func redact(_ text: String) -> String {
        let lowered = text.lowercased()
        guard redactionKeywords.contains(where: { lowered.contains($0) }) else { return text }
        var result = text
        for (regex, template) in redactionRules {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }
}

/// 全局统一日志入口：主应用日志写入 ~/Library/Logs/Puar/app.log，核心日志写入 mihomo.log，特权助手日志写入 /Library/Logs/Puar/helper.log。
enum AppLog {
    static let defaultUserLogDirectory: URL = {
        if let override = ProcessInfo.processInfo.environment["PUAR_LOG_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Puar", isDirectory: true)
    }()

    static let helperLogDirectory = URL(fileURLWithPath: "/Library/Logs/Puar", isDirectory: true)
    static let appLogURL = defaultUserLogDirectory.appendingPathComponent("app.log")
    static let coreLogURL = defaultUserLogDirectory.appendingPathComponent("mihomo.log")
    static let helperLogURL = helperLogDirectory.appendingPathComponent("helper.log")

    static let shared = AppFileLogger(directory: defaultUserLogDirectory, fileName: "app.log")
    static let core = AppFileLogger(directory: defaultUserLogDirectory, fileName: "mihomo.log",
                                    maxFileBytes: 5 * 1024 * 1024, maxArchives: 3, mirrorToOSLog: false)
    static let helper = AppFileLogger(directory: helperLogDirectory, fileName: "helper.log",
                                      maxFileBytes: 3 * 1024 * 1024, maxArchives: 2,
                                      directoryPermissions: 0o755, filePermissions: 0o644, mirrorToOSLog: true)

    /// 供主应用各模块使用的便捷方法。
    static func debug(_ category: String, _ message: String, metadata: [String: String] = [:]) {
        shared.log(.debug, category: category, message, metadata: metadata)
    }

    static func info(_ category: String, _ message: String, metadata: [String: String] = [:], sync: Bool = false) {
        shared.log(.info, category: category, message, metadata: metadata, sync: sync)
    }

    static func warn(_ category: String, _ message: String, metadata: [String: String] = [:], sync: Bool = false) {
        shared.log(.warning, category: category, message, metadata: metadata, sync: sync)
    }

    static func error(_ category: String, _ message: String, metadata: [String: String] = [:], sync: Bool = false) {
        shared.log(.error, category: category, message, metadata: metadata, sync: sync)
    }

    static func flush() {
        shared.flush()
        core.flush()
    }

    /// 注册未捕获异常监听，确保崩溃前尽量留下堆栈记录。
    static func installCrashHandlers() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.prefix(24).joined(separator: " | ")
            AppLog.error("Crash", "捕获未处理异常",
                         metadata: ["name": exception.name.rawValue,
                                    "reason": exception.reason ?? "无",
                                    "stack": stack],
                         sync: true)
        }
    }

    /// 统计用户日志目录及助手日志占用空间。
    static func totalLogBytes(in directory: URL = defaultUserLogDirectory) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for root in [directory, helperLogDirectory] {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
                continue
            }
            for item in items {
                guard let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true, let size = values.fileSize else { continue }
                total += Int64(size)
            }
        }
        return total
    }

    /// 汇总日志目录路径，确保目录已存在以便直接打开。
    static func ensureLogDirectory() -> URL {
        try? FileManager.default.createDirectory(at: defaultUserLogDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return defaultUserLogDirectory
    }
}

/// 监听系统网络路径和活动接口变化，仅在发生切换、断网、恢复或虚拟网卡变动时记录日志，空闲时无轮询开销。
final class SystemNetworkObserver: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.tiwei.puar.network-observer", qos: .utility)
    private var started = false
    private var lastSignature = ""
    var onPathChanged: ((_ summary: String, _ satisfied: Bool) -> Void)?

    func start() {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            self.monitor.pathUpdateHandler = { [weak self] path in
                self?.handle(path)
            }
            self.monitor.start(queue: self.queue)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.started else { return }
            self.started = false
            self.monitor.cancel()
        }
    }

    private func handle(_ path: NWPath) {
        let statusText: String
        switch path.status {
        case .satisfied: statusText = "已连通"
        case .unsatisfied: statusText = "无网络"
        case .requiresConnection: statusText = "待建立连接"
        @unknown default: statusText = "未知"
        }
        let interfaces = path.availableInterfaces.map { "\($0.name)(\(Self.kindName($0.type)))" }.joined(separator: ",")
        let gateways = path.gateways.map(\.debugDescription).joined(separator: ",")
        let signature = "\(statusText)|\(interfaces)|\(path.supportsIPv4)|\(path.supportsIPv6)"
        let summary = "状态=\(statusText) 接口=[\(interfaces.isEmpty ? "无" : interfaces)]"
        // 切换 Wi-Fi 后网卡名可能完全一样，仍需让快传核对地址。日志继续按签名去重。
        onPathChanged?(summary, path.status == .satisfied)
        guard signature != lastSignature else { return }
        lastSignature = signature
        AppLog.info("Network", "系统网络路径变更",
                    metadata: ["status": statusText,
                               "interfaces": interfaces.isEmpty ? "无" : interfaces,
                               "gateways": gateways.isEmpty ? "无" : gateways,
                               "ipv4": String(path.supportsIPv4),
                               "ipv6": String(path.supportsIPv6),
                               "expensive": String(path.isExpensive)])
    }

    private static func kindName(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: "wifi"
        case .wiredEthernet: "ethernet"
        case .cellular: "cellular"
        case .loopback: "loopback"
        case .other: "other"
        @unknown default: "unknown"
        }
    }
}
