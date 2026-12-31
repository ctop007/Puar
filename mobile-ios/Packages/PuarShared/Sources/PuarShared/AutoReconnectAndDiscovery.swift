import Darwin
import Foundation
import Network

/// 局域网主机探测网关协议（支持真实 HTTP 客户端与单元测试桩）。
public protocol ComputerProbeGateway: Sendable {
    func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo
    func ping(host: String, port: UInt16, token: String) async throws -> PingResult
}

/// 默认基于 `PuarApiClient` 的真实局域网探测网关。
public struct HttpComputerProbeGateway: ComputerProbeGateway {
    private let apiClient: PuarApiClient

    public init(apiClient: PuarApiClient) {
        self.apiClient = apiClient
    }

    public func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo {
        try await apiClient.fetchInfo(host: host, port: port)
    }

    public func ping(host: String, port: UInt16, token: String) async throws -> PingResult {
        try await apiClient.ping(host: host, port: port, token: token)
    }
}

/// 跨端连接生命周期状态。
public enum PuarConnectionState: Sendable, Equatable {
    case unpaired
    case searching(paired: PairedComputer, message: String)
    case verifying(paired: PairedComputer, candidateHost: String)
    case connected(computer: PairedComputer, activeHost: String, activePort: UInt16)
    case authRevoked(previous: PairedComputer, reason: String)
    case paused(paired: PairedComputer?)
}

/// 「一次授权、永久同网无感自动连接」Swift 6 Actor 状态机。
public actor AutoReconnectActor {
    private let gateway: any ComputerProbeGateway
    private let onStateChange: @Sendable (PuarConnectionState) async -> Void
    private let onPersistPaired: @Sendable (PairedComputer) async -> Void
    private let onAutoConnected: @Sendable (PairedComputer, String, UInt16) async -> Void
    private let clockMillis: @Sendable () -> Int64

    private var pairedComputer: PairedComputer?
    private var isPaused: Bool = false
    private var consecutiveFailures: Int = 0
    private(set) public var currentState: PuarConnectionState = .unpaired

    public init(
        gateway: any ComputerProbeGateway,
        onStateChange: @escaping @Sendable (PuarConnectionState) async -> Void = { _ in },
        onPersistPaired: @escaping @Sendable (PairedComputer) async -> Void = { _ in },
        onAutoConnected: @escaping @Sendable (PairedComputer, String, UInt16) async -> Void = { _, _, _ in },
        clockMillis: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.gateway = gateway
        self.onStateChange = onStateChange
        self.onPersistPaired = onPersistPaired
        self.onAutoConnected = onAutoConnected
        self.clockMillis = clockMillis
    }

    /// 绑定或更新受信任电脑记录。
    public func bindPairedComputer(_ computer: PairedComputer?, markConnectedHost: String? = nil) async {
        pairedComputer = computer
        guard let computer else {
            await transition(to: isPaused ? .paused(paired: nil) : .unpaired)
            return
        }
        if isPaused {
            await transition(to: .paused(paired: computer))
            return
        }
        if let activeHost = markConnectedHost, !activeHost.isEmpty {
            let updated = computer.withActiveEndpoint(activeHost: activeHost, nowMillis: clockMillis())
            pairedComputer = updated
            await onPersistPaired(updated)
            await transition(to: .connected(computer: updated, activeHost: activeHost, activePort: updated.port))
            await onAutoConnected(updated, activeHost, updated.port)
        } else {
            await transition(to: .searching(paired: computer, message: "同网待命中 · 等待电脑上线"))
        }
    }

    /// 暂停或恢复自动连接。
    public func setPaused(_ paused: Bool) async {
        isPaused = paused
        if paused {
            await transition(to: .paused(paired: pairedComputer))
        } else if let paired = pairedComputer {
            await transition(to: .searching(paired: paired, message: "正在尝试恢复同网连接…"))
            _ = await attemptReconnect()
        } else {
            await transition(to: .unpaired)
        }
    }

    /// 当局域网收到 UDP 52311 广播或 Bonjour 服务发现时触发匹配与无感自动重连。
    @discardableResult
    public func onDiscoveredComputers(_ list: [DiscoveredComputer]) async -> Bool {
        guard let saved = pairedComputer,
              let matched = list.first(where: { $0.deviceId == saved.deviceId }) else {
            return false
        }
        // 已稳定连接到同一台电脑的当前地址时，忽略周期广播重入，严禁将已连接状态打回「验证中」导致界面跳动。
        if case let .connected(comp, activeHost, activePort) = currentState,
           comp.deviceId == matched.deviceId,
           matched.port == activePort {
            let discoveredHosts = ([matched.host] + matched.hosts)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if discoveredHosts.contains(activeHost) {
                let merged = comp.withActiveEndpoint(
                    activeHost: activeHost,
                    activePort: activePort,
                    extraHosts: discoveredHosts,
                    updatedName: matched.deviceName,
                    nowMillis: comp.lastConnectedAtMillis
                )
                if merged.lastHosts != comp.lastHosts || merged.deviceName != comp.deviceName {
                    pairedComputer = merged
                    await onPersistPaired(merged)
                    await transition(to: .connected(computer: merged, activeHost: activeHost, activePort: activePort))
                }
                return true
            }
        }
        return await attemptReconnect(discovered: matched)
    }

    /// 并发探测候选地址并通过 `/api/ping` 握手验证。
    @discardableResult
    public func attemptReconnect(discovered: DiscoveredComputer? = nil) async -> Bool {
        guard let saved = pairedComputer else {
            await transition(to: .unpaired)
            return false
        }
        if isPaused {
            await transition(to: .paused(paired: saved))
            return false
        }
        if case .authRevoked = currentState {
            return false
        }

        let wasConnected: Bool
        let previousConnected: (String, UInt16)?
        if case let .connected(comp, activeHost, activePort) = currentState,
           comp.deviceId == saved.deviceId {
            wasConnected = true
            previousConnected = (activeHost, activePort)
            // 已连接状态下优先静默校验当前端点，不主动退回「验证中」状态，避免界面闪烁。
            do {
                let ping = try await gateway.ping(host: activeHost, port: activePort, token: saved.token)
                if ping.deviceId == saved.deviceId {
                    consecutiveFailures = 0
                    let merged = saved.withActiveEndpoint(
                        activeHost: activeHost,
                        activePort: activePort,
                        extraHosts: discovered?.hosts ?? [],
                        updatedName: ping.deviceName,
                        updatedSaveDir: ping.saveDirName,
                        nowMillis: saved.lastConnectedAtMillis
                    )
                    if merged.lastHosts != saved.lastHosts
                        || merged.deviceName != saved.deviceName
                        || merged.saveDirName != saved.saveDirName {
                        pairedComputer = merged
                        await onPersistPaired(merged)
                        await transition(to: .connected(computer: merged, activeHost: activeHost, activePort: activePort))
                    }
                    return true
                }
            } catch let err as PuarApiError where err.isUnauthorized {
                await transition(to: .authRevoked(previous: saved, reason: err.message))
                return false
            } catch {
                // 当前端点暂时不可达，静默尝试其他候选局域网地址
            }
        } else {
            wasConnected = false
            previousConnected = nil
        }

        let candidates = buildCandidates(saved: saved, discovered: discovered)
        guard let firstCandidate = candidates.first else {
            await transition(to: .searching(paired: saved, message: "暂无候选局域网地址"))
            return false
        }

        // 仅在尚未连接时展示「正在验证」，已连接状态下的静默故障切换不闪烁中间态。
        if !wasConnected {
            await transition(to: .verifying(paired: saved, candidateHost: firstCandidate.0))
        }

        // 并发核对 `/api/info` 的 deviceId，防止路由器 DHCP 漂移导致误连其他设备
        let matchedEndpoints: [(String, UInt16)] = await withTaskGroup(of: (Int, String, UInt16)?.self) { group in
            for (idx, endpoint) in candidates.enumerated() {
                let host = endpoint.0
                let port = endpoint.1
                let expectedId = saved.deviceId
                let gw = gateway
                group.addTask {
                    guard let info = try? await gw.fetchInfo(host: host, port: port),
                          info.deviceId == expectedId else {
                        return nil
                    }
                    return (idx, host, port)
                }
            }
            var collected: [(Int, String, UInt16)] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected.sorted(by: { $0.0 < $1.0 }).map { ($0.1, $0.2) }
        }

        for (host, port) in matchedEndpoints {
            do {
                let reply = try await gateway.ping(host: host, port: port, token: saved.token)
                guard reply.deviceId == saved.deviceId else { continue }
                consecutiveFailures = 0
                let updated = saved.withActiveEndpoint(
                    activeHost: host,
                    activePort: port,
                    extraHosts: discovered?.hosts ?? [],
                    updatedName: reply.deviceName,
                    updatedSaveDir: reply.saveDirName,
                    nowMillis: clockMillis()
                )
                pairedComputer = updated
                await onPersistPaired(updated)
                await transition(to: .connected(computer: updated, activeHost: host, activePort: port))
                if previousConnected?.0 != host || previousConnected?.1 != port {
                    await onAutoConnected(updated, host, port)
                }
                return true
            } catch let err as PuarApiError where err.isUnauthorized {
                await transition(to: .authRevoked(previous: saved, reason: err.message))
                return false
            } catch {
                continue
            }
        }

        await transition(to: .searching(paired: saved, message: "未在当前局域网发现「\(saved.deviceName)」"))
        return false
    }

    /// 处理业务请求偶发超时/抖动：先静默复核 `/api/ping`，连续失败才断开，防止单次 Wi-Fi 抖动引起连接状态闪跳。
    public func reportTransientFailure(reason: String = "连接已断开，等待同网自动重连") async {
        guard case let .connected(comp, activeHost, activePort) = currentState,
              !isPaused else { return }
        consecutiveFailures += 1
        do {
            let reply = try await gateway.ping(host: activeHost, port: activePort, token: comp.token)
            if reply.deviceId == comp.deviceId {
                consecutiveFailures = 0
                return
            }
        } catch let err as PuarApiError where err.isUnauthorized {
            await transition(to: .authRevoked(previous: comp, reason: err.message))
            return
        } catch {
            // 复核仍失败
        }
        if consecutiveFailures >= 2 {
            consecutiveFailures = 0
            await transition(to: .searching(paired: comp, message: reason))
        }
    }

    public func markConnectionLost(reason: String = "连接已断开，等待同网自动重连") async {
        guard let saved = pairedComputer, !isPaused else { return }
        if case .authRevoked = currentState { return }
        consecutiveFailures = 0
        await transition(to: .searching(paired: saved, message: reason))
    }

    private func transition(to nextState: PuarConnectionState) async {
        guard nextState != currentState else { return }
        currentState = nextState
        await onStateChange(nextState)
    }

    private func buildCandidates(saved: PairedComputer, discovered: DiscoveredComputer?) -> [(String, UInt16)] {
        var list: [(String, UInt16)] = []
        func append(_ host: String, _ port: UInt16) {
            let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !list.contains(where: { $0.0 == clean && $0.1 == port }) else { return }
            list.append((clean, port))
        }
        if let discovered, discovered.deviceId == saved.deviceId {
            append(discovered.host, discovered.port)
            for h in discovered.hosts {
                append(h, discovered.port)
            }
        }
        for h in saved.lastHosts {
            append(h, saved.port)
        }
        return list
    }
}

/// iOS / Apple 原生局域网双通道发现服务：
/// 1. POSIX UDP 52311 端口监听 `puar_drop_announce` + 发送 `puar_drop_probe` 主动嗅探包；
/// 2. `NWBrowser` 浏览 Bonjour `_http._tcp` 服务并解析 TXT 记录；
/// 3. `NWPathMonitor` 监听 Wi-Fi 状态切换自动触发重探测。
public final class LanDiscoveryService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.tiwei.puar.ios.discovery", qos: .utility)
    private let onUpdate: @Sendable ([DiscoveredComputer]) -> Void

    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var probeTimer: DispatchSourceTimer?
    private var bonjourBrowser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var discoveredById: [String: DiscoveredComputer] = [:]
    private var running = false
    private var isConnected = false
    private var lastPublishAt: Date = .distantPast
    private var probeTickCount: Int = 0

    public init(onUpdate: @escaping @Sendable ([DiscoveredComputer]) -> Void) {
        self.onUpdate = onUpdate
    }

    deinit {
        stopLocked()
    }

    public func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    public func stop() {
        queue.sync {
            stopLocked()
        }
    }

    /// 立即向当前局域网广播地址发送一次 `puar_drop_probe` 主动嗅探包。
    public func sendImmediateProbe() {
        queue.async { [weak self] in
            self?.sendUDPProbeLocked()
        }
    }

    /// 告知发现服务当前是否已稳定连接：已连接时降低主动广播探测频次并过滤无实质变化的重复推送。
    public func setConnected(_ connected: Bool) {
        queue.async { [weak self] in
            self?.isConnected = connected
        }
    }

    private func startLocked() {
        guard !running else { return }
        running = true
        setupUDPSocketLocked()
        setupBonjourBrowserLocked()
        setupPathMonitorLocked()
        sendUDPProbeLocked()
    }

    private func stopLocked() {
        running = false
        pathMonitor?.cancel()
        pathMonitor = nil
        bonjourBrowser?.cancel()
        bonjourBrowser = nil
        probeTimer?.cancel()
        probeTimer = nil
        if let source = readSource {
            readSource = nil
            socketFD = -1
            source.cancel()
        } else if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
    }

    private func setupUDPSocketLocked() {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = PuarProtocol.discoveryUDPPort.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

        let bindOk = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindOk != 0 {
            // 若固定端口已被本机其他进程绑定，回退为系统动态端口接收单播嗅探响应
            addr.sin_port = 0
            _ = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        socketFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.handleUDPReadableLocked()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()
        readSource = source

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(6))
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            self.probeTickCount += 1
            // 已稳定连接时无需每 6 秒广播探测，降低为每 30 秒一次以省电并避免引发重复发现抖动。
            if !self.isConnected || self.probeTickCount % 5 == 0 {
                self.sendUDPProbeLocked()
            }
            self.pruneStaleComputersLocked()
        }
        timer.resume()
        probeTimer = timer
    }

    private func handleUDPReadableLocked() {
        guard socketFD >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        while true {
            senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.recvfrom(socketFD, &buffer, buffer.count, 0, sockPtr, &senderLen)
                }
            }
            guard count > 0 else { break }
            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var sinAddr = sender.sin_addr
            let senderIP: String
            if inet_ntop(AF_INET, &sinAddr, &ipBuf, socklen_t(ipBuf.count)) != nil {
                let nulIndex = ipBuf.firstIndex(of: 0) ?? ipBuf.endIndex
                let utf8Bytes = ipBuf[..<nulIndex].map { UInt8(bitPattern: $0) }
                senderIP = String(decoding: utf8Bytes, as: UTF8.self)
            } else {
                senderIP = ""
            }
            let packetData = Data(buffer[0..<count])
            if let parsed = DiscoveredComputer.fromUDPPacket(data: packetData, senderIP: senderIP) {
                recordComputerLocked(parsed)
            }
        }
    }

    private func sendUDPProbeLocked() {
        guard socketFD >= 0 else { return }
        let probeData = PuarProtocol.makeProbePacketData()
        let targets = collectBroadcastAddresses()
        for ip in targets {
            var dst = sockaddr_in()
            dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dst.sin_family = sa_family_t(AF_INET)
            dst.sin_port = PuarProtocol.discoveryUDPPort.bigEndian
            guard inet_pton(AF_INET, ip, &dst.sin_addr) == 1 else { continue }
            probeData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                withUnsafePointer(to: &dst) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        _ = Darwin.sendto(socketFD, base, probeData.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    private func setupBonjourBrowserLocked() {
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: PuarProtocol.bonjourServiceType, domain: nil)
        let browser = NWBrowser(for: descriptor, using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                guard case let .service(name, _, _, _) = result.endpoint,
                      name.localizedCaseInsensitiveContains("Puar"),
                      case let .bonjour(txtRecord) = result.metadata else {
                    continue
                }
                let dict = txtRecord.dictionary
                if let parsed = DiscoveredComputer.fromBonjourTXT(
                    txtDictionary: dict,
                    resolvedHost: nil,
                    resolvedPort: nil,
                    serviceName: name
                ) {
                    self.recordComputerLocked(parsed)
                }
            }
        }
        bonjourBrowser = browser
        browser.start(queue: queue)
    }

    private func setupPathMonitorLocked() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, path.status == .satisfied else { return }
            self.sendUDPProbeLocked()
            let snapshot = self.discoveredById.values.sorted { $0.lastSeenAt > $1.lastSeenAt }
            self.onUpdate(snapshot)
        }
        pathMonitor = monitor
        monitor.start(queue: queue)
    }

    private func recordComputerLocked(_ computer: DiscoveredComputer) {
        let semanticallyChanged: Bool
        if let existing = discoveredById[computer.deviceId] {
            var mergedHosts: [String] = []
            for h in ([computer.host] + computer.hosts + existing.hosts) where !h.isEmpty && !mergedHosts.contains(h) {
                mergedHosts.append(h)
            }
            let mergedCaps = computer.capabilities.isEmpty ? existing.capabilities : computer.capabilities
            let updated = DiscoveredComputer(
                deviceId: computer.deviceId,
                deviceName: computer.deviceName,
                host: mergedHosts.first ?? computer.host,
                hosts: mergedHosts,
                port: computer.port,
                requiresPasscode: computer.requiresPasscode,
                syncVersion: computer.syncVersion,
                capabilities: mergedCaps,
                lastSeenAt: computer.lastSeenAt
            )
            semanticallyChanged = existing.deviceName != updated.deviceName
                || existing.host != updated.host
                || existing.hosts != updated.hosts
                || existing.port != updated.port
                || existing.requiresPasscode != updated.requiresPasscode
                || existing.syncVersion != updated.syncVersion
                || existing.capabilities != updated.capabilities
            discoveredById[updated.deviceId] = updated
        } else {
            semanticallyChanged = true
            discoveredById[computer.deviceId] = computer
        }
        // 已连接且设备信息未发生实质变化时不再重复通知上层，避免每 5 秒触发 UI 刷新与状态重入。
        let now = Date()
        if semanticallyChanged || (!isConnected && now.timeIntervalSince(lastPublishAt) >= 3.0) {
            lastPublishAt = now
            publishLocked()
        }
    }

    private func pruneStaleComputersLocked() {
        let cutoff = Date().addingTimeInterval(-25)
        let beforeCount = discoveredById.count
        discoveredById = discoveredById.filter { $0.value.lastSeenAt >= cutoff }
        if discoveredById.count != beforeCount {
            publishLocked()
        }
    }

    private func publishLocked() {
        let sorted = discoveredById.values.sorted { $0.lastSeenAt > $1.lastSeenAt }
        onUpdate(sorted)
    }

    private func collectBroadcastAddresses() -> [String] {
        var targets: [String] = ["255.255.255.255"]
        var rawPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&rawPtr) == 0, let first = rawPtr else { return targets }
        defer { freeifaddrs(rawPtr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_BROADCAST) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let dst = current.pointee.ifa_dstaddr,
                  dst.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(dst, socklen_t(dst.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let nulIndex = buf.firstIndex(of: 0) ?? buf.endIndex
                let ip = String(decoding: buf[..<nulIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !ip.isEmpty && !targets.contains(ip) {
                    targets.append(ip)
                }
            }
        }
        return targets
    }
}
