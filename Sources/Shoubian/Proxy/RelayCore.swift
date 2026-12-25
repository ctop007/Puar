import Foundation
import Darwin

/// 普通看护依赖输入管道；管理员授权启动的看护独立于主进程，用会话标记和主进程存活状态收尾。
enum CoreWatch {
    static let logDirectoryEnvKey = "PUAR_CORE_LOG_DIR"

    static func run() -> Int32 {
        Darwin.signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        guard args.count == 4 || args.count == 5 else { return 64 }
        let isTun = args.count == 5
        let logger = makeCoreLogger(tun: isTun)
        let child = Process(), dir = URL(fileURLWithPath: args[3])
        let file = dir.appendingPathComponent("config.json")
        child.executableURL = URL(fileURLWithPath: args[2])
        child.arguments = ["-d", dir.path, "-f", file.path]
        child.environment = ["PATH": "/usr/bin:/bin", "HOME": dir.path]
        child.standardInput = FileHandle.nullDevice
        var outPipe: Pipe?
        if let logger {
            let pipe = Pipe()
            child.standardOutput = pipe
            child.standardError = pipe
            outPipe = pipe
            let sourceTag = isTun ? "mihomo-tun" : "mihomo"
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                let text = String(decoding: data, as: UTF8.self)
                logger.appendProcessLines(text.components(separatedBy: .newlines), source: sourceTag)
            }
        } else {
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
        }
        defer {
            outPipe?.fileHandleForReading.readabilityHandler = nil
            logger?.flush()
        }
        if isTun {
            guard let parent = pid_t(args[4]), parent > 1 else { return 64 }
            return watchTun(child, directory: dir, parent: parent, logger: logger)
        }
        do {
            try child.run()
            logger?.log(.info, category: "CoreWatch", "本地代理核心已启动",
                        metadata: ["pid": String(child.processIdentifier), "core": args[2], "dir": dir.lastPathComponent])
        } catch {
            logger?.log(.error, category: "CoreWatch", "启动本地代理核心失败",
                        metadata: ["core": args[2], "error": error.localizedDescription], sync: true)
            return 1
        }
        DispatchQueue.global().async {
            _ = FileHandle.standardInput.readDataToEndOfFile()
            logger?.log(.info, category: "CoreWatch", "主进程控制管道关闭，终止本地代理核心",
                        metadata: ["pid": String(child.processIdentifier)])
            terminate(child, grace: 2)
        }
        child.waitUntilExit()
        logger?.log(.info, category: "CoreWatch", "本地代理核心已退出",
                    metadata: ["pid": String(child.processIdentifier),
                               "status": String(child.terminationStatus),
                               "reason": child.terminationReason == .uncaughtSignal ? "signal" : "exit"],
                    sync: true)
        try? FileManager.default.removeItem(at: dir)
        return child.terminationStatus
    }

    private static func makeCoreLogger(tun: Bool) -> AppFileLogger? {
        if let dirPath = ProcessInfo.processInfo.environment[logDirectoryEnvKey], !dirPath.isEmpty {
            let isRoot = geteuid() == 0
            return AppFileLogger(directory: URL(fileURLWithPath: dirPath, isDirectory: true),
                                 fileName: "mihomo.log",
                                 maxFileBytes: 5 * 1024 * 1024,
                                 maxArchives: 3,
                                 directoryPermissions: isRoot ? 0o755 : 0o700,
                                 filePermissions: isRoot ? 0o644 : 0o600,
                                 mirrorToOSLog: false)
        }
        if tun && geteuid() == 0 {
            // root 权限下仅写入系统只读日志目录，避免越权写入用户可控路径。
            return AppFileLogger(directory: AppLog.helperLogDirectory,
                                 fileName: "mihomo.log",
                                 maxFileBytes: 5 * 1024 * 1024,
                                 maxArchives: 3,
                                 directoryPermissions: 0o755,
                                 filePermissions: 0o644,
                                 mirrorToOSLog: false)
        }
        return nil
    }

    static func exited(_ pid: pid_t) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }

    private static func watchTun(_ child: Process, directory: URL, parent: pid_t, logger: AppFileLogger?) -> Int32 {
        // 忽略 SIGHUP，避免授权子 Shell 结束或终端会话变化导致看护进程被意外终止。
        Darwin.signal(SIGHUP, SIG_IGN)
        let fm = FileManager.default, stop = directory.appendingPathComponent("stop")
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            logger?.log(.error, category: "CoreWatch", "无法打开 TUN 会话目录", metadata: ["errno": String(errno)], sync: true)
            return 1
        }
        defer { close(fd) }
        var owner = stat()
        guard fstat(fd, &owner) == 0 else { return 1 }
        func ownsDirectory() -> Bool {
            var current = stat()
            return lstat(directory.path, &current) == 0 && current.st_dev == owner.st_dev && current.st_ino == owner.st_ino
        }
        if geteuid() == 0 && owner.st_uid == 0 {
            // Puar 本身以管理员运行时也只允许清理它创建的私有会话，避免误删传错的系统路径。
            let name = directory.lastPathComponent
            guard name.hasPrefix("session-"), UUID(uuidString: String(name.dropFirst(8))) != nil,
                  owner.st_mode & 0o777 == 0o700 else { return 64 }
        }
        defer {
            // 目录属于发起连接的用户。核心结束后不以管理员身份递归删除用户可替换的路径。
            let canClean = geteuid() != 0 || (setgroups(0, nil) == 0 && setgid(owner.st_gid) == 0 && setuid(owner.st_uid) == 0)
            if canClean && ownsDirectory() {
                try? fm.removeItem(at: directory)
            }
        }
        let interrupted = DispatchSemaphore(value: 0)
        var receivedSignal: Int32 = 0
        let signals = [SIGTERM, SIGINT].map { number in
            // 捕获而不是忽略信号，让新执行的核心保有自己的信号处理方式。
            signal(number, { _ in })
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                receivedSignal = number
                interrupted.signal()
            }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        func stopReason() -> String? {
            if exited(parent) { return "parent_exited" }
            if !ownsDirectory() { return "directory_changed" }
            if fm.fileExists(atPath: stop.path) { return "stop_file" }
            return nil
        }
        guard stopReason() == nil, fm.fileExists(atPath: directory.appendingPathComponent("config.json").path) else {
            logger?.log(.warning, category: "CoreWatch", "TUN 看护启动前置条件未满足",
                        metadata: ["reason": stopReason() ?? "missing_config"], sync: true)
            return 1
        }
        do {
            try child.run()
            logger?.log(.info, category: "CoreWatch", "TUN 虚拟网卡核心已启动",
                        metadata: ["pid": String(child.processIdentifier), "parentPid": String(parent), "dir": directory.lastPathComponent],
                        sync: true)
        } catch {
            logger?.log(.error, category: "CoreWatch", "启动 TUN 核心失败",
                        metadata: ["error": error.localizedDescription], sync: true)
            return 1
        }
        var triggerReason = "core_exited_unexpectedly"
        while child.isRunning {
            if let reason = stopReason() {
                triggerReason = reason
                terminate(child, grace: 3)
                break
            }
            if interrupted.wait(timeout: .now() + .milliseconds(200)) == .success {
                triggerReason = "signal_\(receivedSignal)"
                terminate(child, grace: 3)
                break
            }
        }
        child.waitUntilExit()
        logger?.log(triggerReason == "core_exited_unexpectedly" ? .error : .info,
                    category: "CoreWatch",
                    "TUN 虚拟网卡核心已退出",
                    metadata: ["pid": String(child.processIdentifier),
                               "trigger": triggerReason,
                               "status": String(child.terminationStatus),
                               "termReason": child.terminationReason == .uncaughtSignal ? "signal" : "exit"],
                    sync: true)
        return child.terminationStatus
    }

    private static func terminate(_ child: Process, grace: TimeInterval) {
        guard child.isRunning else { return }
        child.terminate()
        let until = ProcessInfo.processInfo.systemUptime + grace
        while child.isRunning && ProcessInfo.processInfo.systemUptime < until { Thread.sleep(forTimeInterval: 0.05) }
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }
}

func relayLoopbackPort(_ desired: Int = 0) throws -> Int {
    guard (0...65535).contains(desired) else { throw RelayError("端口应在 1 至 65535 之间。") }
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw RelayError("无法打开本地端口。") }
    defer { close(fd) }
    // 与核心监听器一致，允许复用刚刚关闭的本机连接留下的 TIME_WAIT 端口。
    var reuse: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout.size(ofValue: reuse))) == 0 else {
        throw RelayError("无法检查本地监听端口。")
    }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(desired).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let port: Int = withUnsafeMutablePointer(to: &addr) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            guard bind(fd, $0, size) == 0, listen(fd, 1) == 0, getsockname(fd,$0,&size) == 0 else { return -1 }
            return Int(UInt16(bigEndian: pointer.pointee.sin_port))
        }
    }
    guard port > 0 else { throw RelayError("端口 \(desired) 已被占用或不可用，可更改后重试。") }
    return port
}

/// 在刚停止上一核心会话时允许短暂等待内核完成套接字回收，避免模式切换瞬间误判端口被占用。
func waitForRelayLoopbackPort(_ desired: Int, timeout: TimeInterval) async throws -> Int {
    guard timeout > 0 else { return try relayLoopbackPort(desired) }
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while true {
        do {
            return try relayLoopbackPort(desired)
        } catch {
            if ProcessInfo.processInfo.systemUptime >= deadline || Task.isCancelled {
                throw error
            }
            try await Task.sleep(for: .milliseconds(80))
        }
    }
}

/// 当目标端口在 macOS 跨 UID（root TUN 切普通用户系统代理）处于内核 TIME_WAIT 保护期时，自动顺延选取相邻空闲回环端口。
func fallbackRelayLoopbackPort(near preferred: Int, avoiding reserved: Int? = nil) throws -> Int {
    for offset in 1...32 {
        let candidate = preferred + offset
        guard (1024...65535).contains(candidate), candidate != reserved else { continue }
        if let port = try? relayLoopbackPort(candidate) {
            return port
        }
    }
    var randomPort = try relayLoopbackPort(0)
    while randomPort == reserved || randomPort == preferred {
        randomPort = try relayLoopbackPort(0)
    }
    return randomPort
}

struct RelayCoreConfig {
    var library: RelayLibrary
    var route: RelayRoute
    var port: Int
    var controller: Int
    var token: String
    var tun = false
    /// 默认使用 warning 级别，避免 Mihomo 为每条连接刷盘写入数百 MB 日志；需要排查连接路由时可在界面随时切换为 info/debug。
    var logLevel: AppLogLevel = .warning
    /// 仅用于未连接状态下的独立测速：不开启业务端口与 TUN，只暴露本机控制接口以快速测量节点延迟。
    var probeOnly = false

    /// 保留显式指定的不解析单个 IP。若核心用 Host/SNI 替换它，原地址将无法命中 no-resolve 规则。
    /// 普通网段仍按域名分流，两个临时地址池也必须能从缓存连接恢复目标域名。
    private func snifferExclusions(for rules: [String]) -> [String] {
        var addresses = ["10.0.0.0/8", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12",
                         "192.168.0.0/16", "::1/128", "fc00::/7", "fe80::/10"]
        var seen = Set(addresses)
        for line in rules where line.hasPrefix("IP-CIDR") && line.hasSuffix(",no-resolve") {
            guard let rule = try? RelayRuleText(line), rule.noResolve else { continue }
            let cidr = rule.value
            guard (rule.kind == .ipv4 && cidr.hasSuffix("/32")) || (rule.kind == .ipv6 && cidr.hasSuffix("/128")),
                  !cidr.hasPrefix("198.18."), !cidr.hasPrefix("198.19."), seen.insert(cidr).inserted else { continue }
            addresses.append(cidr)
        }
        return addresses
    }

    func data() throws -> Data {
        // Mihomo 对所有出口共用这两项设置。以当前组首选节点所属订阅为准。
        let settings = library.networkSettings
        let nodes = try library.nodes.map { node -> [String:Any] in
            guard var p = try JSONSerialization.jsonObject(with: node.config) as? [String:Any] else { throw RelayError("节点配置损坏。") }
            p["name"] = node.coreName
            return p
        }
        var coreRules = probeOnly ? ["MATCH,SHOUBIAN"] : library.effectiveRules
        // 当兜底走代理且当前选中节点不支持 UDP（如纯 WebSocket CDN 节点）时，阻断 Mihomo 默认回退至本地物理网卡直连海外 QUIC（UDP 443）引发的静默丢包黑洞卡顿，让浏览器毫秒级降级至 TCP HTTP/2。
        if !probeOnly, coreRules.last == "MATCH,SHOUBIAN" {
            coreRules.append("MATCH,REJECT")
        }
        var config: [String:Any] = ["mixed-port": probeOnly ? 0 : port,"bind-address":"127.0.0.1","allow-lan":false,
          "external-controller":"127.0.0.1:\(controller)","secret":token,"mode":route.coreValue,
          "log-level":(probeOnly ? AppLogLevel.error : logLevel).rawValue,"ipv6":settings.ipv6,
          "unified-delay":settings.unifiedDelay,"tcp-concurrent":true,"profile":["store-selected":false],
          "proxies": nodes,"proxy-groups":[["name":"SHOUBIAN","type":"select","proxies":["REJECT"] + library.nodes.map(\.coreName)]],
          "rules":coreRules]
        let fastNameservers = ["223.5.5.5", "119.29.29.29", "https://dns.alidns.com/dns-query"]
        if tun && !probeOnly {
            // 对齐物理网卡标准 1500 MTU 并关闭 macOS 严格多路由表拦截，消除 9000 巨型帧进入代理隧道时的重分片丢包与 PMTUD 黑洞。
            config["tun"] = ["enable": true, "stack": "mixed", "mtu": 1500, "auto-route": true,
                             "auto-detect-interface": true, "strict-route": false,
                             "dns-hijack": ["any:53", "tcp://any:53"]]
            // 与 Mihomo 的默认地址池分开，避免把上一代理留下的地址映射到另一个域名；
            // 使用国内低延迟纯 IP DNS 与加密 DoH 并发竞速，消除批量建连时的多路 DoH TLS 握手阻塞。
            config["dns"] = ["enable": true, "ipv6": settings.ipv6, "enhanced-mode": "fake-ip", "fake-ip-range": "198.19.0.1/16",
                             "fake-ip-filter": ["*.lan", "*.local", "*.arpa", "time.*.com", "ntp.*.com",
                                                "+.market.xiaomi.com", "localhost.ptlogin2.qq.com", "localhost.sec.qq.com",
                                                "*.msftncsi.com", "+.msftncsi.com", "www.msftconnecttest.com", "+.msftconnecttest.com",
                                                "+.stun.*.*", "+.stun.*.*.*"],
                             "default-nameserver": ["223.5.5.5", "119.29.29.29"],
                             "nameserver": fastNameservers,
                             "proxy-server-nameserver": fastNameservers] as [String: Any]
            // 同时对 Fake-IP 与绕过系统 DNS 的公网纯 IP 连接（如 HTTPDNS / 客户端缓存 IP）嗅探 HTTP/TLS/QUIC 域名，
            // 确保国内软件图片与媒体请求能命中域名直连规则。
            config["sniffer"] = [
                "enable": true, "parse-pure-ip": true, "force-dns-mapping": true, "override-destination": true,
                "sniff": ["HTTP": ["ports": ["80", "8080-8880"], "override-destination": true],
                          "TLS": ["ports": ["443", "8443"]],
                          "QUIC": ["ports": ["443", "8443"]]],
                "skip-domain": ["Mijia Cloud", "+.push.apple.com"],
                "skip-dst-address": snifferExclusions(for: coreRules)
            ] as [String: Any]
        } else {
            // 系统代理、本地端口及离线独立测速核心同样采用高速纯 IP DNS + DoH 解析节点与直连域名，不开启 Fake-IP 或系统 DNS 劫持。
            config["dns"] = [
                "enable": true,
                "ipv6": settings.ipv6,
                "enhanced-mode": "normal",
                "default-nameserver": ["223.5.5.5", "119.29.29.29"],
                "nameserver": fastNameservers,
                "proxy-server-nameserver": fastNameservers
            ] as [String: Any]
        }
        return try JSONSerialization.data(withJSONObject: config, options: [.withoutEscapingSlashes])
    }
}

enum RelayProbeOutcome: Equatable {
    case measured(Int), timedOut, unreachable, controllerUnavailable

    var milliseconds: Int? {
        if case let .measured(delay) = self { return delay }
        return nil
    }

    var label: String {
        switch self {
        case .measured(let delay): return "\(delay) ms"
        case .timedOut: return "超时"
        case .unreachable: return "连接失败"
        case .controllerUnavailable: return "未测得"
        }
    }
}

private struct RelayHTTPError: LocalizedError {
    let status: Int
    let timeout: Bool
    let detail: String
    var errorDescription: String? {
        detail.isEmpty ? "本机核心返回 HTTP \(status)。" : "本机核心返回 HTTP \(status)：\(detail)"
    }
}

struct RelayAPI {
    static let legacyHTTPProbeURL = "http://cp.cloudflare.com/generate_204"
    static let legacyHTTPSCloudflareProbeURL = "https://cp.cloudflare.com/generate_204"
    /// 对齐主流客户端使用 Google generate_204 作为默认测速端点，避免 Cloudflare CDN 反代节点回连 Cloudflare 自身触发同网限速导致测速虚高。
    static let defaultProbeURL = "https://www.gstatic.com/generate_204"
    /// 与主流代理客户端保持一致的 5 秒默认测速超时，避免失效节点长时间拖慢整批测速。
    static let defaultProbeTimeout = 5
    static func validProbeURL(_ text: String) -> Bool {
        guard let url = URLComponents(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil && url.fragment == nil
    }
    let port: Int, token: String
    /// 控制与状态会话，与节点批量测速隔离，防止并发测速队列挤占本机控制连接。
    let session: URLSession
    let probeSession: URLSession
    init(port: Int, token: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.port = port; self.token = token
        let baseConfig = (configuration.copy() as? URLSessionConfiguration) ?? configuration
        baseConfig.connectionProxyDictionary = ["HTTPEnable":0,"HTTPSEnable":0,"SOCKSEnable":0,"ProxyAutoConfigEnable":0,"ProxyAutoDiscoveryEnable":0]
        baseConfig.timeoutIntervalForRequest = 10
        baseConfig.httpMaximumConnectionsPerHost = 12
        baseConfig.httpShouldSetCookies = false
        session = URLSession(configuration: baseConfig)

        let probeConfig = (baseConfig.copy() as? URLSessionConfiguration) ?? URLSessionConfiguration.ephemeral
        probeConfig.httpMaximumConnectionsPerHost = 64
        probeSession = URLSession(configuration: probeConfig)
    }
    func invalidateAndCancel() {
        session.invalidateAndCancel()
        probeSession.invalidateAndCancel()
    }
    func request(_ path: String, method: String = "GET", body: [String:Any]? = nil,
                 query: [URLQueryItem] = [], deadline: TimeInterval? = nil,
                 useProbeSession: Bool = false) async throws -> [String:Any] {
        var c = URLComponents()
        c.scheme = "http"; c.host = "127.0.0.1"; c.port = port; c.path = path
        if !query.isEmpty { c.queryItems = query }
        var request = URLRequest(url: c.url!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let deadline { request.timeoutInterval = deadline }
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let targetSession = useProbeSession ? probeSession : session
        let (bytes, response) = try await targetSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RelayError("本机核心未返回有效响应。") }
        let result = (try? JSONSerialization.jsonObject(with: bytes) as? [String:Any]) ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            let rawMessage = (result["message"] as? String) ?? ""
            let message = rawMessage.lowercased()
            throw RelayHTTPError(status: http.statusCode,
                                 timeout: message.contains("timeout") || message.contains("deadline exceeded"),
                                 detail: rawMessage)
        }
        return result
    }
    /// 轻量读取累计上下行字节数：无连接明细界面时跳过整包活跃连接数组的 JSON 反序列化，大幅降低堆碎片与 CPU 占用。
    func requestTrafficTotals(deadline: TimeInterval = 6) async throws -> (upload: Int64, download: Int64) {
        var c = URLComponents()
        c.scheme = "http"; c.host = "127.0.0.1"; c.port = port; c.path = "/connections"
        var request = URLRequest(url: c.url!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = deadline
        request.httpMethod = "GET"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RelayError("本机核心未返回有效响应。") }
        guard (200..<300).contains(http.statusCode) else {
            let result = (try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]) ?? [:]
            let rawMessage = (result["message"] as? String) ?? ""
            let message = rawMessage.lowercased()
            throw RelayHTTPError(status: http.statusCode,
                                 timeout: message.contains("timeout") || message.contains("deadline exceeded"),
                                 detail: rawMessage)
        }
        if let upload = Self.extractTopLevelInt64(named: "uploadTotal", in: bytes),
           let download = Self.extractTopLevelInt64(named: "downloadTotal", in: bytes) {
            return (upload, download)
        }
        let stats = (try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]) ?? [:]
        guard let upload = stats["uploadTotal"] as? NSNumber, let download = stats["downloadTotal"] as? NSNumber else {
            throw RelayError("核心未提供流量统计")
        }
        return (upload.int64Value, download.int64Value)
    }
    /// 直接从 UTF-8 字节扫描顶层整数字段值，避免为后台网速轮询分配连接字典树。
    static func extractTopLevelInt64(named key: String, in data: Data) -> Int64? {
        let needle = Array(("\"" + key + "\"").utf8)
        return data.withUnsafeBytes { raw -> Int64? in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            guard count >= needle.count + 2 else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var i = 0
            while i < count {
                let b = bytes[i]
                if inString {
                    if escaped {
                        escaped = false
                        i += 1
                        continue
                    }
                    if b == 0x5C {
                        escaped = true
                        i += 1
                        continue
                    }
                    if b == 0x22 { inString = false }
                    i += 1
                    continue
                }
                if b == 0x7B || b == 0x5B {
                    depth += 1
                    i += 1
                    continue
                }
                if b == 0x7D || b == 0x5D {
                    depth -= 1
                    i += 1
                    continue
                }
                if b == 0x22 {
                    if depth == 1, i + needle.count <= count {
                        var matched = true
                        for j in 0..<needle.count where bytes[i + j] != needle[j] {
                            matched = false
                            break
                        }
                        if matched {
                            var cursor = i + needle.count
                            while cursor < count, bytes[cursor] == 0x20 || bytes[cursor] == 0x09 || bytes[cursor] == 0x0A || bytes[cursor] == 0x0D {
                                cursor += 1
                            }
                            if cursor < count, bytes[cursor] == 0x3A {
                                cursor += 1
                                while cursor < count, bytes[cursor] == 0x20 || bytes[cursor] == 0x09 || bytes[cursor] == 0x0A || bytes[cursor] == 0x0D {
                                    cursor += 1
                                }
                                var negative = false
                                if cursor < count, bytes[cursor] == 0x2D {
                                    negative = true
                                    cursor += 1
                                }
                                var digits = 0
                                var value: Int64 = 0
                                while cursor < count, bytes[cursor] >= 0x30 && bytes[cursor] <= 0x39 {
                                    let digit = Int64(bytes[cursor] - 0x30)
                                    let (mul, o1) = value.multipliedReportingOverflow(by: 10)
                                    let (sum, o2) = mul.addingReportingOverflow(digit)
                                    if o1 || o2 { return nil }
                                    value = sum
                                    digits += 1
                                    cursor += 1
                                }
                                if digits > 0 { return negative ? -value : value }
                            }
                        }
                    }
                    inString = true
                    i += 1
                    continue
                }
                i += 1
            }
            return nil
        }
    }
    func measure(id: String, url: String, timeout: Int) async -> RelayProbeOutcome {
        do {
            let value = try await request("/proxies/n-" + id + "/delay", query: [
                URLQueryItem(name: "url", value: url), URLQueryItem(name: "timeout", value: String(timeout * 1000))
            ], deadline: TimeInterval(timeout + 3), useProbeSession: true)
            guard let delay = value["delay"] as? Int, delay >= 0 else { return .controllerUnavailable }
            return .measured(delay)
        } catch let response as RelayHTTPError {
            if response.status == 504 || response.status == 503 && response.timeout { return .timedOut }
            if response.status == 503 { return .unreachable }
            return .controllerUnavailable
        } catch {
            return .controllerUnavailable
        }
    }
    func setSelection(_ group: String, name: String, deadline: TimeInterval? = nil) async throws {
        _ = try await request("/proxies/" + group, method: "PUT", body: ["name":name], deadline: deadline)
    }

    func requireMixedPort(_ port: Int, tun: Bool = false) async throws {
        let until = ProcessInfo.processInfo.systemUptime + 3
        while true {
            let settings = try await request("/configs")
            let listening = settings["mixed-port"] as? Int == port
            let routed = (settings["tun"] as? [String: Any])?["enable"] as? Bool == true
            if listening && (!tun || routed) { return }
            // 控制端口和节点组可能先于虚拟网卡就绪，不把短暂的初始化窗口当作授权失败。
            if tun && ProcessInfo.processInfo.systemUptime < until { try await Task.sleep(for: .milliseconds(100)); continue }
            if !listening { throw RelayError("本机核心未能监听端口 \(port)，端口可能已被占用，请更换后重试。") }
            throw RelayError("核心未能启用虚拟网卡，请检查管理员权限和其他 VPN 的路由设置。")
        }
    }

    func activateGroups(nodes: [String], selected: String, timeout: TimeInterval = 3) async throws {
        // /version 会先于选择组上线，热加载的短暂窗口也不能沿用旧的成员清单。
        let until = ProcessInfo.processInfo.systemUptime + timeout
        let expected = Set(nodes + ["REJECT"])
        func remaining() throws -> TimeInterval {
            try Task.checkCancellation()
            let duration = until - ProcessInfo.processInfo.systemUptime
            guard duration > 0 else { throw RelayError("本机核心未能及时载入节点组。") }
            return duration
        }
        while true {
            do {
                let response = try await request("/proxies", deadline: try remaining())
                let proxies = response["proxies"] as? [String: [String: Any]]
                if let global = proxies?["GLOBAL"]?["all"] as? [String], global.contains("SHOUBIAN"),
                   let members = proxies?["SHOUBIAN"]?["all"] as? [String], Set(members) == expected {
                    try await setSelection("GLOBAL", name: "SHOUBIAN", deadline: try remaining())
                    try await setSelection("SHOUBIAN", name: selected, deadline: try remaining())
                    return
                }
            } catch let error as RelayHTTPError where error.status == 404 {
                // 核心仍在发布选择组，重复选中同一出口是幂等操作。
            }
            try await Task.sleep(for: .seconds(min(0.05, try remaining())))
        }
    }

    /// 独立测速核心就绪检查：确认目标节点已注册至核心代理表即可发起延迟探测。
    func waitForProxies(_ nodes: [String], timeout: TimeInterval = 4) async throws {
        let until = ProcessInfo.processInfo.systemUptime + timeout
        let required = Set(nodes)
        func remaining() throws -> TimeInterval {
            try Task.checkCancellation()
            let duration = until - ProcessInfo.processInfo.systemUptime
            guard duration > 0 else { throw RelayError("测速核心未能及时载入节点列表。") }
            return duration
        }
        while true {
            do {
                let response = try await request("/proxies", deadline: try remaining())
                let proxies = response["proxies"] as? [String: [String: Any]] ?? [:]
                if required.isSubset(of: proxies.keys) { return }
            } catch let error as RelayHTTPError where error.status == 404 {
                // 等待核心完成节点注册。
            }
            try await Task.sleep(for: .seconds(min(0.04, try remaining())))
        }
    }
}
