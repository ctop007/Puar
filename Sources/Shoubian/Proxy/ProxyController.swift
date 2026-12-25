import SwiftUI

private final class SecureSubscriptionSession: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}

@MainActor
private final class RelayConnection {
    private let core: RelayAPI
    private var closed = false
    private var lastMutation: Task<Void, Never>?
    private struct ProbeKey: Hashable {
        let id: String
        let url: String
        let timeout: Int
        let revision: UUID
    }
    private var inFlight = [ProbeKey: Task<RelayProbeOutcome, Never>]()

    init(port: Int, token: String) { core = RelayAPI(port: port, token: token) }

    private func withCore<T>(_ operation: (RelayAPI) async throws -> T) async throws -> T {
        guard !closed else { throw CancellationError() }
        // 请求可能尚未创建网络任务。保留会话至请求返回，避免向已失效的会话提交任务。
        defer { withExtendedLifetime(self) {} }
        return try await operation(core)
    }

    // 已发送的旧选择必须先于新配置完成，否则核心最终出口可能与界面相反。
    private func mutate<T>(_ operation: @escaping (RelayAPI) async throws -> T) async throws -> T {
        let previous = lastMutation
        let write = Task {
            await previous?.value
            return try await withCore(operation)
        }
        lastMutation = Task { _ = try? await write.value }
        return try await write.value
    }

    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                 query: [URLQueryItem] = [], deadline: TimeInterval? = nil) async throws -> [String: Any] {
        let operation: (RelayAPI) async throws -> [String: Any] = { core in
            try await core.request(path, method: method, body: body, query: query, deadline: deadline)
        }
        if method == "GET" { return try await withCore(operation) }
        return try await mutate(operation)
    }

    func requestTrafficTotals(deadline: TimeInterval = 6) async throws -> (upload: Int64, download: Int64) {
        try await withCore { try await $0.requestTrafficTotals(deadline: deadline) }
    }

    func setSelection(_ group: String, name: String, deadline: TimeInterval = 8, retries: Int = 1) async throws {
        try await mutate { core in
            var attempt = 0
            while true {
                do {
                    try await core.setSelection(group, name: name, deadline: deadline)
                    return
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if attempt >= retries { throw error }
                    attempt += 1
                    AppLog.warn("Proxy", "切换核心节点出口瞬时失败，正在重试",
                                metadata: ["group": group, "attempt": String(attempt), "error": error.localizedDescription])
                    try await Task.sleep(for: .milliseconds(350))
                }
            }
        }
    }

    func pingVersion(deadline: TimeInterval = 4) async -> Bool {
        guard let info = try? await withCore({ try await $0.request("/version", deadline: deadline) }) else { return false }
        return info["meta"] as? Bool == true
    }

    func activateGroups(for library: RelayLibrary, selected: String = "REJECT", timeout: TimeInterval = 5) async throws {
        try await mutate { try await $0.activateGroups(nodes: library.nodes.map(\.coreName), selected: selected, timeout: timeout) }
    }

    func waitForProxies(_ names: [String], timeout: TimeInterval = 4) async throws {
        try await withCore { try await $0.waitForProxies(names, timeout: timeout) }
    }

    func requireMixedPort(_ port: Int, tun: Bool = false) async throws {
        try await withCore { try await $0.requireMixedPort(port, tun: tun) }
    }

    func reload(_ config: RelayCoreConfig, selected: String) async throws {
        let payload = String(decoding: try config.data(), as: UTF8.self)
        // TUN 模式下热重载需暂停并重建监听与路由，给足超时避免误触发回滚断连。
        _ = try await request("/configs", method: "PUT", body: ["payload": payload],
                              query: [.init(name: "force", value: "true")], deadline: 20)
        try await activateGroups(for: config.library, selected: selected, timeout: 6)
        if config.tun { try await requireMixedPort(config.port, tun: true) }
    }

    func delay(for id: String, url: String, timeout: Int, revision: UUID) async -> RelayProbeOutcome {
        let key = ProbeKey(id: id, url: url, timeout: timeout, revision: revision)
        if let task = inFlight[key] { return await task.value }
        let task = Task {
            (try? await withCore { await $0.measure(id: id, url: url, timeout: timeout) }) ?? .controllerUnavailable
        }
        inFlight[key] = task
        let delay = await task.value
        inFlight[key] = nil
        return delay
    }

    func close() {
        closed = true
        inFlight.values.forEach { $0.cancel() }
        core.session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        core.probeSession.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    deinit { core.invalidateAndCancel() }
}

@MainActor
final class ProxyController: ObservableObject {
    // 流量、延迟、悬停频繁刷新时复用同一份节点索引，只在订阅库改变时重建。
    private(set) var nodesByID = [String: RelayNode]()
    @Published private(set) var library = RelayLibrary() {
        didSet {
            nodesByID = Dictionary(library.sources.lazy.flatMap(\.nodes).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if oldValue.selectedGroupID != library.selectedGroupID { organizingQueue = draftQueue != nil }
            if oldValue.networkSettings != library.networkSettings {
                health = RelayHealth()
                frozenUntil = [:]
                nodeLatencies = [:]
            }
            if !nodeLatencies.isEmpty || !frozenUntil.isEmpty {
                // 同名节点刷新后可能已换服务器。切换组可清掉无关读数，原服务器的冻结期限仍有效。
                let previous = Dictionary(oldValue.nodes.map { ($0.id, $0.config) }, uniquingKeysWith: { first, _ in first })
                let queued = Set(library.queue)
                let retained = Set(library.nodes.lazy.filter { previous[$0.id] == $0.config }.map(\.id))
                nodeLatencies = nodeLatencies.filter { retained.contains($0.key) && queued.contains($0.key) }
                health.retain(retained)
                frozenUntil = health.frozenUntil
            }
            guard !queueDrafts.isEmpty else { return }
            // 切组不丢失正在整理的顺序。刷新订阅时，所有组的草稿都需要剔除失效节点。
            let available = Set(nodesByID.keys)
            var updated = [UUID: [String]]()
            for group in library.groups {
                guard var draft = queueDrafts[group.id] else { continue }
                let valid = group.matchPattern == nil ? available : Set(group.nodeIDs)
                draft.removeAll { !valid.contains($0) }
                let previous = oldValue.groups.first { $0.id == group.id }?.nodeIDs ?? []
                let known = Set(previous).union(draft)
                draft.append(contentsOf: group.nodeIDs.filter { !known.contains($0) })
                if draft != group.nodeIDs { updated[group.id] = draft }
            }
            if updated != queueDrafts { queueDrafts = updated }
        }
    }
    @Published private var queueDrafts = [UUID: [String]]()
    // 整理开始到首次改动之间可能刚好完成测速，自动排序也只能写入草稿。
    @Published var organizingQueue = false
    var draftQueue: [String]? {
        get { queueDrafts[library.selectedGroupID] }
        set { queueDrafts[library.selectedGroupID] = newValue == library.queue ? nil : newValue }
    }

    func queueDraft(for group: RelayNodeGroup) -> [String]? { queueDrafts[group.id] }
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var syncing = false
    @Published var preview: RelaySource?
    @Published var status = "未连接"
    @Published var logs = [String]()
    @Published var page = "连接"
    @Published var address = ""
    @Published private(set) var route: RelayRoute { didSet { prefs.set(route.rawValue, forKey: "relay.route") } }
    @Published private(set) var access: RelayAccess { didSet { prefs.set(access.rawValue, forKey: "relay.access") } }
    @Published private(set) var accessError: String?
    @Published var port: Int { didSet { prefs.set(port, forKey: "relay.port") } }
    /// 当前实际生效的本地混合代理监听端口（系统代理跨 UID 端口保护期内可能临时顺延至相邻空闲端口）。
    var activePort: Int { (active ? config?.port : nil) ?? port }
    let bundledCore: URL
    let bundledHelper: URL
    @Published var corePath: String {
        didSet {
            // 内置路径随应用一起移动，偏好中只保存用户选择的外部核心。
            if corePath.isEmpty || corePath == bundledCore.path { prefs.removeObject(forKey: "relay.core") }
            else { prefs.set(corePath, forKey: "relay.core") }
        }
    }
    @Published var automatic: Bool { didSet { prefs.set(automatic, forKey:"relay.automatic"); scheduleSync() } }
    @Published var probeURL: String {
        didSet {
            prefs.set(probeURL, forKey: "relay.probeURL")
            if probeURL != oldValue { resetProbeMeasurements() }
        }
    }
    @Published var probeTimeout: Int {
        didSet {
            prefs.set(probeTimeout, forKey: "relay.probeTimeout")
            if probeTimeout != oldValue { resetProbeMeasurements() }
        }
    }
    private var scheduled: Task<Void,Never>?
    private var subscriptionTask: Task<Void, Never>?
    private var lastAttempts = [UUID:Date]()
    private var revision = UUID() {
        didSet {
            if probingAll {
                manualProbeToken = UUID()
                probingAll = false
                probeCompleted = 0
                probeTotal = 0
            }
        }
    }
    @Published var selectedNode: String?
    @Published var latency: Int?
    /// 当前界面应高亮展示的节点：连接中优先显示核心实际出口，未连接时显示当前节点组的首选节点。
    var displayedNodeID: String? { active ? (selectedNode ?? library.preferredNodeID) : library.preferredNodeID }
    var preferredNodeID: String? { library.preferredNodeID }
    @Published private(set) var nodeLatencies: [String: RelayProbeOutcome] = [:]
    @Published private(set) var probingAll = false
    @Published private(set) var probeCompleted = 0
    @Published private(set) var probeTotal = 0
    @Published var autoSortByLatency: Bool { didSet { prefs.set(autoSortByLatency, forKey: "relay.autoSortByLatency") } }
    @Published var needsRecovery: Bool
    private var ready = false
    @Published private(set) var readError = false
    @Published private(set) var readErrorMessage: String?
    private var version = UUID()
    private var subscriptionVersion = UUID()
    private var session: RelayCoreSession?
    private var retiringSession: RelayCoreSession?
    private var api: RelayConnection?
    private var standaloneProbeSession: RelayCoreSession?
    private var standaloneProbeAPI: RelayConnection?
    private var manualProbeToken = UUID()
    private var config: RelayCoreConfig?
    private var health = RelayHealth()
    @Published private(set) var frozenUntil = [String: Date]()
    @Published private(set) var traffic = RelayTraffic()
    @Published private(set) var trafficHistory = [RelayTraffic]()
    @Published private(set) var connections = [RelayRequestRecord]()
    @Published var probeInterval: Int { didSet { prefs.set(probeInterval, forKey: "relay.probeInterval") } }
    @Published var freezeSeconds: Int { didSet { prefs.set(freezeSeconds, forKey: "relay.freezeSeconds") } }
    @Published var returnToPreferred: Bool { didSet { prefs.set(returnToPreferred, forKey: "relay.returnToPreferred") } }
    @Published var coreLogLevel: AppLogLevel {
        didSet {
            prefs.set(coreLogLevel.rawValue, forKey: "relay.coreLogLevel")
            if oldValue != coreLogLevel { applyCoreLogLevel(coreLogLevel) }
        }
    }
    @Published private(set) var helperState: RelayHelperState = .notInstalled
    @Published private(set) var updatingHelper = false
    @Published private(set) var helperMessage: String?
    private var trafficLoop: Task<Void, Never>?
    private var standbyLoop: Task<Void, Never>?
    private static let probeBatchSize = 6
    /// 批量测速采用适度滑动窗口并发，兼顾测速速度并避免同入口多端口机场节点触发并发限流丢包。
    private static let probeConcurrency = 10
    private static let maxControlFailuresBeforeStop = 3
    @Published private(set) var probing = false
    private var probeAfterReload = false
    private var appliedSelection: String?
    private var consecutiveControlFailures = 0
    private var systemSleeping = false
    private var screenSleeping = false
    private var wakeGraceUntil: Date = .distantPast
    private var activityToken: NSObjectProtocol?
    private var loop: Task<Void,Never>?
    private var window: NSWindow?
    private var windowCloseObserver: NSObjectProtocol?
    private var wake: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var screenSleepObserver: NSObjectProtocol?
    private var screenWakeObserver: NSObjectProtocol?
    /// 后台按需采集控制：单测或未托管模式默认开启全量采集；真实应用在无可见界面时自动降频并跳过连接明细解析。
    private var managedSampling = false
    private var connectionDetailObservers = 0
    private var telemetryPanelObservers = 0
    private var menuBarSpeedEnabled = true
    private var shouldParseConnections: Bool { !managedSampling || connectionDetailObservers > 0 }
    private var currentTrafficPollInterval: TimeInterval {
        guard managedSampling else { return 1.0 }
        if connectionDetailObservers > 0 || telemetryPanelObservers > 0 { return 1.0 }
        return menuBarSpeedEnabled ? 2.0 : 5.0
    }
    private let prefs: UserDefaults
    private let sessionsRoot: URL
    private let watchExecutable: URL?
    private let systemSettings: RelaySystemSettings
    private let readLibrary: () throws -> RelayLibrary
    private let resetLibraryStore: () throws -> URL?
    private let saveLibrary: (RelayLibrary) throws -> Void
    private let subscriptionConfiguration: URLSessionConfiguration?
    // 订阅地址可能带有凭据，日志只记录固定提示和本地校验错误。
    private var transfers: URLSession?
    private var proxiedTransfers: (port: Int, session: URLSession)?
    private func directSubscriptionSession() -> URLSession {
        if let transfers { return transfers }
        let c = (subscriptionConfiguration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        if subscriptionConfiguration == nil {
            c.connectionProxyDictionary = [
                "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
                "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0
            ]
        }
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        let session = URLSession(configuration: c, delegate: SecureSubscriptionSession(), delegateQueue: nil)
        transfers = session
        return session
    }

    private func proxiedSubscriptionSession(port: Int) -> URLSession? {
        guard subscriptionConfiguration == nil, (1...65535).contains(port) else { return nil }
        if let existing = proxiedTransfers, existing.port == port {
            return existing.session
        }
        proxiedTransfers?.session.invalidateAndCancel()
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": port,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": port,
            "SOCKSEnable": 0, "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0
        ]
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        let session = URLSession(configuration: c, delegate: SecureSubscriptionSession(), delegateQueue: nil)
        proxiedTransfers = (port, session)
        return session
    }
    init(defaults: UserDefaults = .standard, sessionsRoot: URL = RelayFiles.root,
         watchExecutable: URL? = Bundle.main.executableURL,
         subscriptionConfiguration: URLSessionConfiguration? = nil,
         systemSettings: RelaySystemSettings = RelaySystemSettings(),
         readLibrary: @escaping () throws -> RelayLibrary = RelayFiles.read,
         resetLibraryStore: @escaping () throws -> URL? = { try RelayFiles.backupAndReset() },
         bundle: Bundle = .main,
         saveLibrary: @escaping (RelayLibrary) throws -> Void = RelayFiles.save) {
        self.systemSettings = systemSettings
        needsRecovery = systemSettings.pending()
        self.readLibrary = readLibrary
        self.resetLibraryStore = resetLibraryStore
        self.saveLibrary = saveLibrary
        self.subscriptionConfiguration = subscriptionConfiguration
        self.sessionsRoot = sessionsRoot; self.watchExecutable = watchExecutable
        prefs = defaults
        probeInterval = min(3600, max(1, defaults.object(forKey: "relay.probeInterval") as? Int ?? 10))
        freezeSeconds = min(86400, max(1, defaults.object(forKey: "relay.freezeSeconds") as? Int ?? 120))
        returnToPreferred = defaults.object(forKey: "relay.returnToPreferred") as? Bool ?? true
        autoSortByLatency = defaults.object(forKey: "relay.autoSortByLatency") as? Bool ?? true
        coreLogLevel = AppLogLevel(rawValue: defaults.string(forKey: "relay.coreLogLevel") ?? "") ?? .warning
        automatic = defaults.bool(forKey:"relay.automatic")
        let savedProbeURL = defaults.string(forKey: "relay.probeURL")
        if savedProbeURL == nil
            || savedProbeURL == RelayAPI.legacyHTTPProbeURL
            || savedProbeURL == RelayAPI.legacyHTTPSCloudflareProbeURL {
            probeURL = RelayAPI.defaultProbeURL
            if savedProbeURL != nil {
                defaults.set(RelayAPI.defaultProbeURL, forKey: "relay.probeURL")
            }
        } else {
            probeURL = savedProbeURL!
        }
        probeTimeout = min(30, max(1, defaults.object(forKey: "relay.probeTimeout") as? Int ?? RelayAPI.defaultProbeTimeout))
        route = RelayRoute(rawValue: defaults.string(forKey: "relay.route") ?? "") ?? .rule
        access = RelayAccess(rawValue: defaults.string(forKey: "relay.access") ?? "") ?? .local
        bundledCore = Self.bundledCoreURL(in: bundle)
        bundledHelper = RelayHelperClient.bundledHelperURL(in: bundle)
        corePath = Self.availableCore(saved: defaults.string(forKey: "relay.core"), bundled: bundledCore)
        port = defaults.object(forKey: "relay.port") == nil ? 17893 : defaults.integer(forKey: "relay.port")
        if needsRecovery { status = "上次系统代理设置待恢复" }
        refreshHelperState()
    }
    deinit {
        scheduled?.cancel()
        transfers?.invalidateAndCancel()
        proxiedTransfers?.session.invalidateAndCancel()
        if let token = activityToken { ProcessInfo.processInfo.endActivity(token) }
    }

    func refreshHelperState() {
        guard let client = systemSettings.helperClient else {
            helperState = .notInstalled
            return
        }
        Task { [weak self] in
            let state = await Task.detached(priority: .utility) { client.status(timeout: 0.6) }.value
            guard let self else { return }
            self.helperState = state
        }
    }

    func installHelper() {
        guard !updatingHelper, let client = systemSettings.helperClient else { return }
        let executable: URL?
        if FileManager.default.isExecutableFile(atPath: bundledHelper.path) {
            executable = bundledHelper
        } else {
            executable = watchExecutable
        }
        guard let executable else {
            helperMessage = "找不到免密授权服务组件，无法安装。"
            return
        }
        updatingHelper = true
        helperMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.updatingHelper = false }
            do {
                try await client.install(from: executable)
                let state = await Task.detached(priority: .utility) { client.status(timeout: 0.8) }.value
                self.helperState = state
                self.helperMessage = "免密授权服务已启用，后续切换系统代理与 TUN 模式均不再弹窗。"
                self.event("免密授权服务已启用")
            } catch {
                self.helperMessage = error.localizedDescription
                self.refreshHelperState()
                self.event(error.localizedDescription)
            }
        }
    }

    func uninstallHelper() {
        guard !updatingHelper, let client = systemSettings.helperClient else { return }
        if active && access == .tun {
            helperMessage = "请先断开虚拟网卡连接，再卸载免密授权服务。"
            return
        }
        updatingHelper = true
        helperMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.updatingHelper = false }
            do {
                try await client.uninstall()
                self.helperState = .notInstalled
                self.helperMessage = "免密授权服务已卸载。"
                self.event("免密授权服务已卸载")
            } catch {
                self.helperMessage = error.localizedDescription
                self.refreshHelperState()
                self.event(error.localizedDescription)
            }
        }
    }

    private func applyCoreLogLevel(_ level: AppLogLevel) {
        config?.logLevel = level
        AppLog.info("Proxy", "调整代理核心日志级别", metadata: ["level": level.rawValue, "active": String(active)])
        guard active, let api else { return }
        Task {
            _ = try? await api.request("/configs", method: "PATCH", body: ["log-level": level.rawValue], deadline: 5)
        }
    }
    nonisolated static func bundledCoreURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appendingPathComponent("Contents/Helpers/mihomo")
    }
    nonisolated static func isExecutableCore(at path: String) -> Bool {
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else { return false }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    nonisolated static func availableCore(saved: String?, bundled: URL = bundledCoreURL(), candidates: [String] = [
        "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo",
        "/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo"
    ]) -> String {
        let paths = [saved].compactMap { $0 } + [bundled.path] + candidates
        return paths.first(where: isExecutableCore(at:)) ?? ""
    }
    private func refreshCorePath() {
        let resolved = Self.availableCore(saved: corePath, bundled: bundledCore)
        if resolved != corePath { corePath = resolved }
    }

    func load(read: (() throws -> RelayLibrary)? = nil) {
        guard !ready || readError else { return }
        let loader = read ?? readLibrary
        do {
            let hadError = readError
            library = try loader(); ready = true; readError = false; readErrorMessage = nil
            if hadError { status = active ? "已连接" : "未连接" }
            AppLog.info("Proxy", "订阅库已载入",
                        metadata: ["sources": String(library.sources.count),
                                   "nodes": String(library.nodes.count),
                                   "queue": String(library.queue.count)])
        } catch {
            readError = true
            readErrorMessage = error.localizedDescription
            status = "订阅库未能打开，原文件已保留。可重试打开或备份后重建。"
            AppLog.error("Proxy", "载入订阅库失败", metadata: ["error": error.localizedDescription])
        }
    }

    /// 重新尝试读取本地订阅库（例如解锁钥匙串后）。
    func retryLoad() {
        load()
    }

    /// 将无法解密的旧订阅库安全备份为副本后重建空库，解除写入锁定。
    @discardableResult
    func resetUnreadableLibrary() -> Bool {
        guard !active, !starting, !applying else {
            status = "请先断开连接后再重建本地订阅库。"
            return false
        }
        do {
            let backup = try resetLibraryStore()
            library = RelayLibrary()
            draftQueue = nil
            ready = true
            readError = false
            readErrorMessage = nil
            nodeLatencies = [:]
            if let backup {
                event("已备份原订阅库（\(backup.lastPathComponent)）并重建本地订阅库")
            } else {
                event("已重建本地订阅库，现在可以导入订阅")
            }
            return true
        } catch {
            status = "备份并重建订阅库失败：" + error.localizedDescription
            AppLog.error("Proxy", "备份并重建订阅库失败", metadata: ["error": error.localizedDescription])
            return false
        }
    }

    /// 备份无法读取的旧订阅库后立即导入当前预览订阅。
    func resetAndAccept(_ source: RelaySource) async {
        guard resetUnreadableLibrary() else { return }
        await accept(source)
    }
    func resumeSync() { if automatic { load(); scheduleSync() } }
    private func scheduleSync() {
        scheduled?.cancel(); scheduled = nil
        guard automatic else { return }
        scheduled = Task { [weak self] in
            while !Task.isCancelled {
                self?.syncNextDueSource()
                try? await Task.sleep(for:.seconds(60))
            }
        }
    }
    private func syncNextDueSource() {
        guard !readError, !syncing, !starting, !applying, preview == nil, let source = library.sources.first(where: {
            $0.address != nil && Date().timeIntervalSince(max($0.updated,lastAttempts[$0.id] ?? .distantPast)) >= 6 * 3600
        }) else { return }
        lastAttempts[source.id] = Date()
        fetch(source:source)
    }
    func show() {
        load()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 775,height: 500), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            w.title = "网络代理"; w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 600,height: 380)
            w.contentView = NSHostingView(rootView: RelayView(model: self)); w.center(); w.setFrameAutosaveName("Proxy"); window = w
            windowCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self, weak w] _ in
                MainActor.assumeIsolated {
                    guard let self, let w, self.window === w else { return }
                    if let observer = self.windowCloseObserver { NotificationCenter.default.removeObserver(observer) }
                    self.windowCloseObserver = nil
                    w.contentView = nil
                    self.window = nil
                    MemoryRelief.releaseUnusedHeap()
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    private func event(_ text: String, level: AppLogLevel? = nil, metadata: [String: String] = [:]) {
        status = text
        logs.append(Date().formatted(date: .omitted, time: .standard) + "  " + text)
        logs = Array(logs.suffix(200))
        let resolvedLevel = level ?? Self.inferredLogLevel(for: text)
        var extra = metadata
        extra["access"] = access.rawValue
        extra["route"] = route.rawValue
        extra["active"] = String(active)
        AppLog.shared.log(resolvedLevel, category: "Proxy", text, metadata: extra)
    }

    private static func inferredLogLevel(for text: String) -> AppLogLevel {
        let errorKeywords = ["失败", "退出", "失去响应", "无法", "未能", "断开"]
        if errorKeywords.contains(where: text.contains) { return .warning }
        return .info
    }
    func pickCore() {
        let panel = NSOpenPanel()
        panel.title = "选择 Mihomo 可执行文件"; panel.treatsFilePackagesAsDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            guard Self.isExecutableCore(at: url.path) else { event("请选择可执行的 Mihomo 核心文件。"); return }
            corePath = url.path
        }
    }
    func importFile(replacing source: RelaySource? = nil) {
        let panel = NSOpenPanel()
        panel.title = "选择节点配置或订阅文件"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        fetch(file: file, source: source, previewChanges: source != nil)
    }
    func fetch(file: URL? = nil, source: RelaySource? = nil, previewChanges: Bool = false) {
        guard !syncing, !starting, !applying else { return }
        if let source, !library.sources.contains(where: { $0.id == source.id }) { return }
        let remote: URL?
        do { remote = file == nil ? try (source?.address ?? RelayImport.remote(address)) : nil }
        catch { status = error.localizedDescription; return }
        let id = source?.id ?? library.sources.first(where: { remote != nil && $0.address == remote })?.id ?? UUID()
        let name = remote?.host ?? file?.deletingPathExtension().lastPathComponent ?? "本地配置"
        let ticket = UUID(); subscriptionVersion = ticket; syncing = true
        subscriptionTask = Task {
            defer {
                if subscriptionVersion == ticket { subscriptionTask = nil; syncing = false }
            }
            guard !Task.isCancelled else { return }
            do {
                AppLog.info("Proxy", "开始读取订阅配置",
                            metadata: ["kind": file != nil ? "file" : "remote",
                                       "host": remote?.host ?? "local",
                                       "replace": String(source != nil)])
                let directSession = remote == nil ? nil : directSubscriptionSession()
                let fallbackProxySession = (remote != nil && active && access != .tun)
                    ? proxiedSubscriptionSession(port: activePort)
                    : nil
                let allowTunBypass = remote != nil && active && access == .tun && subscriptionConfiguration == nil
                let next = try await Self.readSubscription(
                    file: file,
                    remote: remote,
                    session: directSession,
                    fallbackProxySession: fallbackProxySession,
                    allowPhysicalInterfaceFallback: allowTunBypass,
                    id: id,
                    address: remote ?? source?.address,
                    name: source?.address?.host ?? name
                )
                guard ticket == subscriptionVersion, !Task.isCancelled else { return }
                if source != nil && !previewChanges { await accept(next) }
                else { preview = next; status = "核对节点后确认导入。" }
            } catch {
                guard ticket == subscriptionVersion, !Task.isCancelled else { return }
                // 系统错误的描述可能包含整个订阅地址，只记录错误码。
                AppLog.warn("Proxy", "订阅读取失败",
                            metadata: ["host": remote?.host ?? "local", "code": String((error as NSError).code)])
                let fallback = file == nil ? "同步失败，请核对订阅地址或网络。上次有效配置已保留。" : "无法读取配置文件，请检查文件内容和读取权限。"
                event((error as? RelayError)?.message ?? fallback, level: .warning)
            }
        }
    }

    private nonisolated static let subscriptionUserAgent = "clash-verge/v2.2.3 mihomo/1.19.34 (Puar)"

    /// 在非主线程读取、解析文件和订阅；远程订阅支持直连、本地代理回退与 TUN 物理网卡穿透保底。
    private nonisolated static func readSubscription(
        file: URL?,
        remote: URL?,
        session: URLSession?,
        fallbackProxySession: URLSession? = nil,
        allowPhysicalInterfaceFallback: Bool = false,
        id: UUID,
        address: URL?,
        name: String
    ) async throws -> RelaySource {
        let data: Data
        if let file {
            let values = try file.resourceValues(forKeys: [.fileSizeKey])
            guard let length = values.fileSize, length <= RelayImport.limit else { throw RelayError("配置超过 2 MiB。") }
            data = try Data(contentsOf: file)
        } else if let remote, let session {
            do {
                data = try await downloadRemoteSubscription(remote, using: session)
            } catch let primaryError {
                try Task.checkCancellation()
                // 若直连因格式超限或明确 HTTP 4xx 鉴权错误失败，直接抛出；网络/TLS 阻断则尝试备用通道。
                if let fallbackProxySession, shouldRetrySubscriptionViaFallback(primaryError) {
                    AppLog.info("Proxy", "直连拉取订阅未通，尝试经本机活跃代理重试", metadata: ["host": remote.host ?? "remote"])
                    data = try await downloadRemoteSubscription(remote, using: fallbackProxySession)
                } else if allowPhysicalInterfaceFallback,
                          shouldRetrySubscriptionViaFallback(primaryError),
                          let bypassed = try? await downloadViaPhysicalInterface(remote) {
                    AppLog.info("Proxy", "TUN 通道拉取订阅未通，已通过物理网卡直连获取订阅", metadata: ["host": remote.host ?? "remote"])
                    data = bypassed
                } else {
                    throw primaryError
                }
            }
        } else {
            throw RelayError("请选择配置文件或填写订阅地址。")
        }
        try Task.checkCancellation()
        return try RelayImport.parse(data, source: id, address: address, name: name)
    }

    private nonisolated static func shouldRetrySubscriptionViaFallback(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let relayErr = error as? RelayError {
            return !relayErr.message.contains("超过 2 MiB") && !relayErr.message.contains("HTTP 4")
        }
        return true
    }

    private nonisolated static func downloadRemoteSubscription(_ remote: URL, using session: URLSession) async throws -> Data {
        var request = URLRequest(url: remote)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(subscriptionUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw RelayError("服务方未返回有效订阅。") }
        guard (200..<300).contains(http.statusCode) else { throw RelayError("订阅服务返回 HTTP \(http.statusCode)，请检查订阅链接。") }
        var result = Data()
        for try await byte in bytes {
            guard result.count < RelayImport.limit else { throw RelayError("订阅超过 2 MiB。") }
            if result.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            result.append(byte)
        }
        return result
    }

    /// 查找当前具备活跃 IPv4 地址的物理网络接口（如 en0 / en7），用于在 TUN 处于 REJECT 或全节点失效时穿透虚拟网卡直连刷新订阅。
    private nonisolated static func activePhysicalInterfaces() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }
        var candidates: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  (flags & IFF_POINTOPOINT) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("en"), !candidates.contains(name) else { continue }
            candidates.append(name)
        }
        return candidates
    }

    /// 通过绑定物理网卡接口并配合加密 DoH 解析真实公网 IPv4（绕过 TUN Fake-IP 劫持），彻底破除虚拟网卡模式下的订阅刷新死锁。
    private nonisolated static func downloadViaPhysicalInterface(_ remote: URL) async throws -> Data {
        guard remote.scheme?.lowercased() == "https",
              FileManager.default.isExecutableFile(atPath: "/usr/bin/curl") else {
            throw URLError(.cannotConnectToHost)
        }
        let interfaces = activePhysicalInterfaces()
        guard !interfaces.isEmpty else { throw URLError(.networkConnectionLost) }
        let dohResolvers = ["https://223.5.5.5/dns-query", "https://doh.pub/dns-query", ""]

        for iface in interfaces {
            for dohURL in dohResolvers {
                try Task.checkCancellation()
                let data: Data? = try await Task.detached(priority: .userInitiated) {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                    var args = [
                        "--silent", "--show-error", "--fail", "--location",
                        "--ipv4",
                        "--max-redirs", "5",
                        "--proto", "=https",
                        "--proto-redir", "=https",
                        "--connect-timeout", "6",
                        "--max-time", "14",
                        "--max-filesize", String(RelayImport.limit),
                        "--noproxy", "*",
                        "--interface", iface,
                        "--user-agent", subscriptionUserAgent
                    ]
                    if !dohURL.isEmpty {
                        args += ["--doh-url", dohURL]
                    }
                    args += ["--", remote.absoluteString]
                    proc.arguments = args
                    proc.standardInput = FileHandle.nullDevice
                    let outPipe = Pipe()
                    proc.standardOutput = outPipe
                    proc.standardError = FileHandle.nullDevice
                    try proc.run()
                    let output = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0, !output.isEmpty, output.count <= RelayImport.limit else {
                        return nil
                    }
                    return output
                }.value
                if let data { return data }
            }
        }
        throw URLError(.cannotConnectToHost)
    }

    func cancelSubscription() {
        subscriptionVersion = UUID()
        subscriptionTask?.cancel()
        subscriptionTask = nil
        transfers?.invalidateAndCancel()
        transfers = nil
        proxiedTransfers?.session.invalidateAndCancel()
        proxiedTransfers = nil
        syncing = false
    }

    func cancelPreview() {
        preview = nil
        status = active ? "已连接" : "未连接"
    }
    func accept(_ source: RelaySource) async {
        if readError { load() }
        guard !readError else { status = "请先打开或重建本地订阅库后再导入。"; return }
        var next = library; next.replace(source)
        guard await replace(next) else { return }
        if preview?.id == source.id && preview?.updated == source.updated {
            preview = nil; address = ""
        }
        event("订阅已更新")
    }
    func removeSource(_ source: RelaySource) async {
        guard !syncing, let index = library.sources.firstIndex(where: { $0.id == source.id }) else { return }
        var next = library
        next.sources.remove(at: index)
        next.syncGroupNodes()
        guard await replace(next) else { return }
        lastAttempts.removeValue(forKey: source.id)
        if preview?.id == source.id { preview = nil }
        event("订阅已删除")
    }
    /// 一键选择/切换当前节点：未连接时立即保存为首选节点，已连接时立即热切换核心出口。
    func selectNode(_ id: String) {
        guard !applying, !starting, !readError else { return }
        // 菜单栏也能选节点，独立于工作台中尚未保存的队列草稿。
        guard library.queue.contains(id) else { return }
        let nodeName = library.nodes.first(where: { $0.id == id })?.name ?? id
        var next = library
        let needsNetworkReload = next.networkSettings != library.networkSettings
        next.preferredNodeID = id
        if next.selectedGroup?.preferredNodeID != library.selectedGroup?.preferredNodeID {
            do { try saveLibrary(next) }
            catch { event("节点选择保存失败，原设置已保留。"); return }
            library = next
            config?.library = next
        }
        health.unfreeze(id)
        if frozenUntil != health.frozenUntil { frozenUntil = health.frozenUntil }

        guard active, let api else {
            status = "已选择节点：\(nodeName)（连接后将优先使用）"
            return
        }
        guard route != .direct else {
            event("已设为首选节点：\(nodeName)（当前为直连模式）")
            return
        }
        let ticket = version
        let previousNode = selectedNode
        let targetSelection = "n-" + id
        selectedNode = id
        latency = nodeLatencies[id]?.milliseconds
        revision = UUID()
        let switchRevision = revision
        Task {
            do {
                if needsNetworkReload, let config {
                    try await api.reload(config, selected: targetSelection)
                } else {
                    try await api.setSelection("SHOUBIAN", name: targetSelection)
                }
                guard version == ticket else { return }
                appliedSelection = targetSelection
                consecutiveControlFailures = 0
                event("已切换至节点：\(nodeName)")
                // 若目标节点暂无测速读数，顺手补测一次更新延迟徽标。
                if nodeLatencies[id] == nil, RelayAPI.validProbeURL(probeURL) {
                    let outcome = await api.delay(for: id, url: probeURL, timeout: probeTimeout, revision: switchRevision)
                    guard version == ticket, revision == switchRevision else { return }
                    nodeLatencies[id] = outcome
                    if selectedNode == id { latency = outcome.milliseconds }
                }
            } catch {
                guard version == ticket else { return }
                selectedNode = previousNode
                latency = previousNode.flatMap { nodeLatencies[$0]?.milliseconds }
                AppLog.warn("Proxy", "手动切换节点失败", metadata: ["node": nodeName, "error": error.localizedDescription])
                event("切换节点失败，请检查本机核心状态。", level: .warning)
            }
        }
    }

    func changeQueue(_ queue: [String]) {
        _ = applyQueueOrder(queue, message: "节点顺序已保存")
    }

    func saveQueueDraft() -> Bool {
        guard let draftQueue else { return false }
        return applyQueueOrder(draftQueue, message: "节点顺序已保存")
    }

    @discardableResult
    private func applyQueueOrder(_ queue: [String], message: String?) -> Bool {
        guard !applying, !starting, !readError, Set(queue).count == queue.count,
              Set(queue).isSubset(of: library.nodes.map(\.id)) else { return false }
        var next = library; next.queue = queue
        guard next.queue == queue else { event("动态组的成员由正则表达式决定，请编辑匹配规则。"); return false }
        return persistGroups(next, message: message, savedGroup: next.selectedGroupID)
    }

    @discardableResult func saveGroup(_ group: RelayNodeGroup, activate: Bool = false) -> Bool {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !library.groups.contains(where: { $0.name == name && $0.id != group.id }) else {
            event("请使用尚未存在的节点组名称。"); return false
        }
        var saved = group
        saved.name = name
        saved.followedSource = nil
        do { saved.nodeIDs = try group.matchedNodeIDs(in: library.nodes) }
        catch { event(error.localizedDescription); return false }
        if let preferred = saved.preferredNodeID, !saved.nodeIDs.contains(preferred) { saved.preferredNodeID = nil }
        var next = library
        if let index = next.groups.firstIndex(where: { $0.id == group.id }) {
            if saved.matchPattern == nil, next.groups[index].nodeIDs == saved.nodeIDs {
                saved.followedSource = next.groups[index].followedSource
            }
            next.groups[index] = saved
        } else {
            next.groups.append(saved)
        }
        if activate {
            next.selectedGroupID = saved.id
        }
        let message = activate ? "已保存并启用「\(saved.name)」" : "节点组已保存"
        return persistGroups(next, message: message, savedGroup: saved.id)
    }

    @discardableResult func duplicateGroup(_ id: UUID) -> RelayNodeGroup? {
        guard let original = library.groups.first(where: { $0.id == id }) else { return nil }
        let existingNames = Set(library.groups.map(\.name))
        var candidate = "\(original.name) 副本"
        var index = 2
        while existingNames.contains(candidate) {
            candidate = "\(original.name) 副本 \(index)"
            index += 1
        }
        let copy = RelayNodeGroup(
            id: UUID(),
            name: candidate,
            nodeIDs: original.nodeIDs,
            followedSource: nil,
            matchPattern: original.matchPattern,
            preferredNodeID: original.preferredNodeID
        )
        return saveGroup(copy) ? copy : nil
    }

    func selectGroup(_ id: UUID) {
        guard id != library.selectedGroupID, library.groups.contains(where: { $0.id == id }) else { return }
        var next = library
        next.selectedGroupID = id
        persistGroups(next, message: "节点组已切换")
    }

    func deleteGroup(_ id: UUID) {
        guard library.groups.count > 1 else { return }
        var next = library
        next.groups.removeAll { $0.id == id }
        if next.selectedGroupID == id, let first = next.groups.first { next.selectedGroupID = first.id }
        persistGroups(next, message: "节点组已删除")
    }

    /// 计算核心启动、切换节点组或热重载时的初始出口：优先直挂当前未冻结的首选节点或队列首项，消除首次探测完成前全网连接被 REJECT 拒绝的断流空窗。
    private func preferredInitialCoreOutlet(for targetLibrary: RelayLibrary, route targetRoute: RelayRoute) -> String {
        guard targetRoute != .direct else { return "REJECT" }
        let now = Date()
        if let preferred = targetLibrary.preferredNodeID,
           targetLibrary.queue.contains(preferred),
           (frozenUntil[preferred] ?? .distantPast) <= now {
            return "n-" + preferred
        }
        if let firstAvailable = targetLibrary.queue.first(where: { (frozenUntil[$0] ?? .distantPast) <= now })
            ?? targetLibrary.queue.first {
            return "n-" + firstAvailable
        }
        return "REJECT"
    }

    @discardableResult private func persistGroups(_ next: RelayLibrary, message: String?, savedGroup: UUID? = nil) -> Bool {
        guard !applying, !starting, !readError else { return false }
        let groupChanged = next.selectedGroupID != library.selectedGroupID
        let sameGroupPreferredChanged = !groupChanged && next.selectedGroup?.preferredNodeID != library.selectedGroup?.preferredNodeID
        let changed = next.queue != library.queue || groupChanged || sameGroupPreferredChanged
        let needsNetworkReload = next.networkSettings != library.networkSettings
        do { try saveLibrary(next) }
        catch { event("节点组保存失败，原设置已保留。"); return false }
        if let savedGroup {
            if queueDrafts[savedGroup] != nil { queueDrafts[savedGroup] = nil }
            if savedGroup == library.selectedGroupID { organizingQueue = false }
        }
        library = next
        config?.library = next
        if let message { event(message) }
        if groupChanged { cancelManualProbe() }
        guard changed, active, let api else { return true }
        revision = UUID()
        let ticket = version, groupRevision = revision
        applying = true
        Task {
            defer {
                if version == ticket {
                    applying = false
                    probeAfterChange()
                }
            }
            do {
                let retained: String?
                if sameGroupPreferredChanged, let updatedPreferred = next.preferredNodeID, next.queue.contains(updatedPreferred) {
                    retained = updatedPreferred
                } else {
                    retained = selectedNode.flatMap { next.queue.contains($0) ? $0 : nil }
                }
                let selection = retained.map { "n-" + $0 } ?? preferredInitialCoreOutlet(for: next, route: route)
                if needsNetworkReload, let config {
                    try await api.reload(config, selected: selection)
                    appliedSelection = selection
                } else if route != .direct {
                    try await api.setSelection("SHOUBIAN", name: selection)
                    appliedSelection = selection
                }
                if route != .direct {
                    guard version == ticket, revision == groupRevision else { return }
                    self.selectedNode = retained
                    if let retained {
                        latency = nodeLatencies[retained]?.milliseconds
                    } else {
                        latency = nil
                    }
                }
            } catch {
                AppLog.error("Proxy", "更新队列到核心失败", metadata: ["error": error.localizedDescription])
                if version == ticket { stop(reason: "核心未能更新队列") }
            }
        }
        return true
    }

    func saveRule(kind: RelayRuleKind, value: String, action: RelayRuleAction, noResolve: Bool? = nil) async -> Bool {
        do { return await addRule(try RelayRule(kind: kind, value: value, action: action, noResolve: noResolve)) }
        catch { event(error.localizedDescription); return false }
    }

    func addConnectionRule(_ target: String, action: RelayRuleAction) async {
        do { await addRule(try RelayRule.forConnection(target, action: action)) }
        catch { event(error.localizedDescription) }
    }

    @discardableResult private func addRule(_ rule: RelayRule) async -> Bool {
        var next = library
        next.rules.removeAll { $0.kind == rule.kind && $0.value == rule.value }
        next.rules.insert(rule, at: 0)
        guard await replace(next) else { return false }
        event("规则已保存，将用于后续规则模式连接")
        return true
    }

    enum RuleEdit {
        case move(Int), changeAction(RelayRuleAction), remove
    }

    func editRule(_ id: UUID, appended: Bool = false, edit: RuleEdit) async {
        var rules = appended ? library.appendedRules : library.rules
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        switch edit {
        case .move(let delta):
            guard delta == 1 || delta == -1, rules.indices.contains(index + delta) else { return }
            rules.swapAt(index, index + delta)
        case .remove:
            rules.remove(at: index)
        case .changeAction(let action):
            let rule = rules[index]
            guard action != rule.action else { return }
            do {
                rules[index] = try RelayRule(kind: rule.kind, value: rule.value, action: action,
                                             noResolve: rule.noResolve, id: rule.id)
            } catch { event(error.localizedDescription); return }
        }
        await updateRules(rules, appended: appended)
    }

    func updateRules(_ rules: [RelayRule], appended: Bool = false) async {
        var next = library
        if appended { next.appendedRules = rules } else { next.rules = rules }
        if await replace(next) { event("规则已更新") }
    }

    func removeRuleExclusion(_ rule: String) async {
        var next = library
        next.excludedRules.removeAll { $0 == rule }
        if await replace(next) { event("已取消排除") }
    }

    @discardableResult func importRules(from file: URL) async -> Bool {
        load()
        guard !readError, !starting, !applying else { return false }
        do {
            let archive = try await Task.detached { try RelayRuleArchive.read(file) }.value
            guard !Task.isCancelled else { return false }
            guard !starting, !applying else { event("规则正在更新，请稍后再导入。"); return false }
            var next = library
            let imported = archive.merge(into: &next)
            if imported.changed, !(await replace(next)) { return false }
            event(imported.message)
            return true
        } catch {
            event("导入规则失败。" + error.localizedDescription)
            return false
        }
    }

    func exportRules(to file: URL) {
        load()
        guard !readError, !starting, !applying else { return }
        do {
            try RelayRuleArchive.export(library, to: file)
            event("规则已导出")
        } catch { event("导出规则失败。" + error.localizedDescription) }
    }

    func setPreset(_ preset: RelayRulePreset, action: RelayRuleAction?) async {
        var next = library; next.presetActions[preset.id] = action
        if await replace(next) {
            event("规则预设已更新", metadata: ["preset": preset.id, "action": action?.rawValue ?? "停用"])
        }
    }

    /// 一键将所有误设为代理或拦截的默认直连预设（如「国内通用」「局域网」）恢复为直连。
    func fixMisconfiguredDirectPresets() async {
        let misconfigured = library.misconfiguredDirectPresets
        guard !misconfigured.isEmpty else { return }
        var next = library
        for preset in misconfigured {
            next.presetActions[preset.id] = .direct
        }
        if await replace(next) {
            event("已将「\(misconfigured.map(\.title).joined(separator: "、"))」恢复为直连",
                  metadata: ["presets": misconfigured.map(\.id).joined(separator: ",")])
        }
    }

    func setFallback(_ action: RelayRuleAction?) async {
        var next = library; next.fallback = action
        if await replace(next) { event("兜底规则已更新") }
    }
    @Published private(set) var applying = false
    func changeAccess(_ target: RelayAccess) {
        guard !starting, !applying, access != target else { return }
        AppLog.info("Proxy", "请求切换接入方式",
                    metadata: ["from": access.rawValue, "to": target.rawValue, "active": String(active)])
        accessError = nil
        guard active else { access = target; return }
        if access == .tun || target == .tun {
            applying = true
            guard disconnect(reason: "正在切换接入方式", changingAccess: true) else { applying = false; return }
            start(using: target)
            if !starting { accessError = status }
            return
        }
        guard let api, let port = config?.port else { return }
        let ticket = version
        applying = true
        Task {
            guard version == ticket else { return }
            defer { if version == ticket { applying = false; needsRecovery = systemSettings.pending() } }
            do {
                if target == .system {
                    try await api.requireMixedPort(port)
                    guard version == ticket else { return }
                    try systemSettings.enable(port)
                } else {
                    try systemSettings.restore(false)
                }
                access = target
                event(target == .system ? "已开启系统代理" : "已恢复原系统代理设置，仅本地端口生效")
            } catch {
                guard version == ticket else { return }
                let detail = "切换接入方式失败：" + error.localizedDescription
                accessError = detail
                event(detail, level: .error)
            }
        }
    }

    func changeRoute(_ target: RelayRoute) {
        guard !starting, !applying, route != target else { return }
        guard active, let api else { route = target; return }
        guard target == .direct || !library.queue.isEmpty else { status = "请先将节点加入队列。"; return }
        applying = true; revision = UUID()
        let ticket = version
        Task {
            defer { if version == ticket { applying = false } }
            do {
                if target != .direct {
                    try await api.setSelection("GLOBAL", name: "SHOUBIAN")
                    if route == .direct {
                        let initialOutlet = preferredInitialCoreOutlet(for: library, route: target)
                        try await api.setSelection("SHOUBIAN", name: initialOutlet)
                        appliedSelection = initialOutlet
                        selectedNode = nil; latency = nil
                    }
                }
                _ = try await api.request("/configs", method: "PATCH", body: ["mode": target.coreValue], deadline: 8)
                guard version == ticket else { return }
                route = target; config?.route = target
                if target == .direct { selectedNode = nil; latency = nil }
                event("路由已切换为" + target.rawValue)
                probeAfterChange()
            } catch {
                AppLog.error("Proxy", "切换路由策略失败", metadata: ["target": target.rawValue, "error": error.localizedDescription])
                if version == ticket { event("未能切换路由，请检查本机核心。", level: .error) }
            }
        }
    }
    private func replace(_ next: RelayLibrary) async -> Bool {
        guard !applying, !starting, !readError else { return false }
        cancelManualProbe()
        let currentVersion = version
        revision = UUID(); applying = true
        defer { if version == currentVersion { applying = false } }
        let original = config
        let previousNode = selectedNode.flatMap { id in library.nodes.first { $0.id == id } }
        // 同一节点仍在队列且配置未变时，热重载后沿用当前出口。
        let retainedNode: RelayNode? = previousNode.flatMap { previous in
            guard next.queue.contains(previous.id) else { return nil }
            return next.nodes.first { $0.id == previous.id && $0.config == previous.config }
        }
        var changedRuntime = false
        do {
            if !corePath.isEmpty { refreshCorePath() }
            if !corePath.isEmpty {
                let dir = sessionsRoot.appendingPathComponent("validate-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at:dir) }
                let check = RelayCoreConfig(library: next, route: route, port: port, controller: 19843,
                                            token: UUID().uuidString, tun: access == .tun, logLevel: coreLogLevel)
                try RelayFiles.store(check.data(),at:dir.appendingPathComponent("config.json"))
                let path = corePath
                try await Task.detached { try Self.validateCore(path,directory:dir) }.value
                guard version == currentVersion, !Task.isCancelled else { return false }
            }
            if let api, var updated = config, active {
                updated.library = next
                updated.logLevel = coreLogLevel
                // 响应丢失时核心也可能已应用新配置，因此发送前即标记需要回滚。
                changedRuntime = true
                let startedReload = ProcessInfo.processInfo.systemUptime
                let targetSelection = retainedNode?.coreName ?? preferredInitialCoreOutlet(for: next, route: updated.route)
                try await api.reload(updated, selected: targetSelection)
                appliedSelection = targetSelection
                let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startedReload) * 1000)
                AppLog.info("Proxy", "核心配置热重载完成",
                            metadata: ["elapsedMs": String(elapsedMs), "nodes": String(next.nodes.count), "tun": String(updated.tun)])
                guard version == currentVersion else { return false }
            }
            try saveLibrary(next)
            library = next
            if active {
                config?.library = next
                selectedNode = retainedNode?.id
                if retainedNode == nil { latency = nil }
                probeAfterChange()
            }
            return true
        } catch {
            AppLog.error("Proxy", "更新配置或热重载失败", metadata: ["error": error.localizedDescription, "changedRuntime": String(changedRuntime)])
            guard currentVersion == version else { return false }
            if changedRuntime, let api, let original, active {
                do {
                    let fallbackSelection = previousNode?.coreName ?? "REJECT"
                    try await api.reload(original, selected: fallbackSelection)
                    appliedSelection = fallbackSelection
                } catch {
                    AppLog.error("Proxy", "热重载失败后回滚原配置也失败，将断开代理", metadata: ["error": error.localizedDescription])
                    if currentVersion == version { stop(reason: "订阅未保存，核心无法恢复原配置，已断开。") }
                    return false
                }
            }
            guard currentVersion == version, !Task.isCancelled else { return false }
            if active { probeAfterChange() }
            let detail = (error as? RelayError)?.message ?? "配置保存失败，请检查钥匙串及存储空间。"
            event(detail + " 已保留上次有效配置。")
            return false
        }
    }
    static let resumeOnLaunchKey = "relay.resumeOnLaunch"

    static func savedResumeOnLaunch(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: resumeOnLaunchKey)
    }

    func start() { start(using: access) }

    private func start(using target: RelayAccess) {
        guard !starting, !active, !applying, !needsRecovery else { return }
        guard RelayAPI.validProbeURL(probeURL) || route == .direct else { status = "请填写有效的 HTTP 或 HTTPS 探测网址。"; return }
        guard !readError, !library.queue.isEmpty || route == .direct else { status = "先导入节点并加入队列。"; return }
        refreshCorePath()
        guard !corePath.isEmpty else { status = "请重新安装完整的应用，或在「本地核心」中选择 Mihomo。"; return }
        prefs.set(true, forKey: Self.resumeOnLaunchKey)
        cancelManualProbe()
        accessError = nil
        let ticket = UUID(); version = ticket; starting = true; event("正在验证核心与端口")
        Task { [self] in
            guard version == ticket else { return }
            do {
                guard (1...65535).contains(port) else { throw RelayError("端口应在 1 至 65535 之间。") }
                let hadRetiring = retiringSession != nil
                // 切换网卡或快速重连时，必须等原看护回收核心和路由，而不只是等端口空闲。
                if let retiringSession {
                    try await retiringSession.waitForExit()
                    guard version == ticket else { return }
                    self.retiringSession = nil
                }
                var usedFallbackPort = false
                let effectivePort: Int
                do {
                    effectivePort = try await waitForRelayLoopbackPort(port, timeout: hadRetiring ? 1.8 : 0.35)
                } catch {
                    // 从 root 虚拟网卡切至普通用户系统代理时，旧连接可能在内核停留最多 30 秒跨 UID TIME_WAIT；
                    // 系统代理模式下自动顺延选取相邻空闲回环端口并写入系统代理，无需用户等待。
                    if target == .system {
                        let fallbackPort = try fallbackRelayLoopbackPort(near: port)
                        usedFallbackPort = true
                        AppLog.warn("Proxy", "原端口暂处于释放保护期，系统代理自动切换至相邻空闲回环端口",
                                    metadata: ["configuredPort": String(port), "effectivePort": String(fallbackPort)])
                        effectivePort = fallbackPort
                    } else {
                        throw error
                    }
                }
                var controllerPort = try relayLoopbackPort()
                while controllerPort == effectivePort || controllerPort == port { controllerPort = try relayLoopbackPort() }
                let dir = sessionsRoot.appendingPathComponent("session-" + ticket.uuidString)
                let watch = RelayCoreSession(directory: dir, tun: target == .tun)
                defer { if !watch.isRunning { try? FileManager.default.removeItem(at: dir) } }
                let c = RelayCoreConfig(library: library, route: route, port: effectivePort, controller: controllerPort,
                                        token: UUID().uuidString + UUID().uuidString, tun: watch.tun, logLevel: coreLogLevel)
                try RelayFiles.store(c.data(), at: dir.appendingPathComponent("config.json"))
                session = watch
                let path = corePath
                AppLog.info("Proxy", "准备启动代理核心",
                            metadata: ["targetAccess": target.rawValue,
                                       "route": route.rawValue,
                                       "port": String(effectivePort),
                                       "controllerPort": String(controllerPort),
                                       "nodes": String(library.nodes.count),
                                       "queue": String(library.queue.count),
                                       "logLevel": coreLogLevel.rawValue,
                                       "core": path])
                try await Task.detached { try Self.validateCore(path, directory: dir) }.value
                guard version == ticket else { return }
                guard let watchExecutable else { throw RelayError("找不到 Puar 的核心看护程序。") }
                if watch.tun {
                    let helperReady = systemSettings.helperClient?.status(timeout: 0.4).isReady == true
                    event(helperReady ? "正在通过免密授权服务启动虚拟网卡" : "正在启动虚拟网卡，如系统提示请确认管理员授权")
                }
                // 仅生产默认目录将 Mihomo 输出落盘到用户日志目录，隔离单元测试。
                let coreLogDir = sessionsRoot.standardizedFileURL == RelayFiles.root.standardizedFileURL
                    ? AppLog.defaultUserLogDirectory : nil
                try await watch.launch(watcher: watchExecutable, core: path,
                                       authorize: systemSettings.authorizeTun,
                                       helperClient: systemSettings.helperClient,
                                       coreLogDirectory: coreLogDir)
                guard version == ticket else { return }
                let local = RelayConnection(port: controllerPort, token: c.token)
                api = local; config = c
                var started = false
                for _ in 0..<50 {
                    guard version == ticket else { return }
                    guard watch.isRunning else {
                        let diag = await watch.fetchExitDiagnostics()
                        AppLog.error("Proxy", "启动等待期间核心已提前退出", metadata: ["diagnostics": diag ?? "无"])
                        throw RelayError(watch.tun ? "虚拟网卡看护或核心已退出，请检查所选程序。" : "核心未能启动。")
                    }
                    if let info = try? await local.request("/version", deadline: 3), info["meta"] as? Bool == true { started = true; break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard started else { throw RelayError("核心不兼容或未响应，请检查 Mihomo 版本。") }
                let initialSelection = preferredInitialCoreOutlet(for: c.library, route: c.route)
                try await local.activateGroups(for: c.library, selected: initialSelection, timeout: 5)
                appliedSelection = initialSelection
                try await local.requireMixedPort(c.port, tun: c.tun)
                guard version == ticket else { return }
                // 选择组已加载，后续热重载通过已认证的本机接口传入配置。
                try FileManager.default.removeItem(at:dir.appendingPathComponent("config.json"))
                if target == .system { try systemSettings.enable(c.port) }
                access = target; starting = false; active = true; needsRecovery = systemSettings.pending()
                consecutiveControlFailures = 0
                switch target {
                case .local: event("本机端口已连接")
                case .system:
                    if usedFallbackPort {
                        event("已开启系统代理（原端口 \(port) 暂未释放，本次自动使用 \(c.port)）")
                    } else {
                        event("已开启系统代理")
                    }
                case .tun: event(watch.launchedViaHelper ? "已开启 TUN 虚拟网卡（免密服务）" : "已开启 TUN 虚拟网卡")
                }
                refreshHelperState()
                startMonitoring(ticket)
            } catch {
                guard version == ticket else { return }
                AppLog.error("Proxy", "启动代理流程失败", metadata: ["targetAccess": target.rawValue, "error": error.localizedDescription])
                stop(reason: (error as? RelayError)?.message ?? "核心启动失败，请检查所选程序及端口。")
                if target == .tun || target != access { accessError = status }
            }
        }
    }
    nonisolated static func validateCore(_ path: String, directory: URL) throws {
        let executable = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        guard (try executable.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile == true,
              FileManager.default.isExecutableFile(atPath:executable.path) else { throw RelayError("请选择可执行的 Mihomo 核心文件。") }
        let file = try FileHandle(forReadingFrom:executable)
        let header = try file.read(upToCount:4)
        try file.close()
        let signatures = ["cffaedfe","feedfacf","cafebabe","bebafeca","cafebabf","bfbafeca"]
        guard let header, signatures.contains(header.map { String(format:"%02x",$0) }.joined()) else {
            throw RelayError("请选择适用于 macOS 的 Mihomo 可执行文件。")
        }
        for args in [["-v"],["-t","-d",directory.path,"-f",directory.appendingPathComponent("config.json").path]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath:path); p.arguments = args
            p.environment = ["PATH":"/usr/bin:/bin","HOME":directory.path]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try p.run()
            let timeout = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier,SIGKILL) } }
            DispatchQueue.global().asyncAfter(deadline:.now() + 6,execute:timeout)
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); timeout.cancel()
            guard p.terminationStatus == 0, args != ["-v"] || String(decoding:bytes,as:UTF8.self).lowercased().contains("mihomo") else { throw RelayError("Mihomo 核心或节点配置校验失败。") }
        }
    }
    func configureBackgroundSampling(menuBarSpeedEnabled: Bool) {
        managedSampling = true
        self.menuBarSpeedEnabled = menuBarSpeedEnabled
    }

    func setConnectionDetailVisible(_ visible: Bool) {
        managedSampling = true
        connectionDetailObservers = max(0, connectionDetailObservers + (visible ? 1 : -1))
        if managedSampling && connectionDetailObservers == 0 && !connections.isEmpty {
            connections = []
        }
    }

    func setTelemetryPanelVisible(_ visible: Bool) {
        managedSampling = true
        telemetryPanelObservers = max(0, telemetryPanelObservers + (visible ? 1 : -1))
    }

    private func startMonitoring(_ ticket: UUID) {
        health = RelayHealth()
        frozenUntil = [:]
        consecutiveControlFailures = 0
        systemSleeping = false
        screenSleeping = false
        wakeGraceUntil = .distantPast
        // 代理活跃期间禁止 macOS App Nap 挂起本进程定时器与本地 HTTP 控制请求，同时仍允许系统正常休眠。
        if let existing = activityToken { ProcessInfo.processInfo.endActivity(existing) }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "保持 Puar 代理控制循环与虚拟网卡健康检测稳定运行"
        )
        trafficLoop = Task { [weak self] in
            var trafficFailureStreak = 0
            while !Task.isCancelled, let self, version == ticket, let api {
                guard session?.isRunning == true else {
                    let diag = await session?.fetchExitDiagnostics()
                    AppLog.error("Proxy", "监控循环检测到代理核心已退出",
                                 metadata: ["pid": session?.managedPID.map(String.init) ?? "无",
                                            "diagnostics": diag ?? "无"])
                    stop(reason: "核心已退出")
                    return
                }
                let paused = systemSleeping || (managedSampling && screenSleeping)
                if !paused {
                    do {
                        let totals: (upload: Int64, download: Int64)
                        if shouldParseConnections {
                            let stats = try await api.request("/connections", deadline: 6)
                            guard !Task.isCancelled, version == ticket else { return }
                            guard let upload = stats["uploadTotal"] as? NSNumber, let download = stats["downloadTotal"] as? NSNumber else {
                                throw RelayError("核心未提供流量统计")
                            }
                            totals = (upload.int64Value, download.int64Value)
                            let open = (stats["connections"] as? [[String: Any]] ?? []).compactMap(RelayRequestRecord.init)
                            let ids = Set(open.map(\.id))
                            let closed = connections.filter { !ids.contains($0.id) }.map { old in
                                var copy = old; copy.open = false; return copy
                            }
                            let next = Array((open.sorted { $0.started > $1.started } + closed).prefix(150))
                            if next != connections { connections = next }
                        } else {
                            totals = try await api.requestTrafficTotals(deadline: 6)
                            guard !Task.isCancelled, version == ticket else { return }
                        }
                        if trafficFailureStreak > 0 {
                            AppLog.info("Proxy", "核心流量接口已恢复", metadata: ["previousFailures": String(trafficFailureStreak)])
                            trafficFailureStreak = 0
                        }
                        consecutiveControlFailures = 0
                        traffic.record(upload: totals.upload, download: totals.download,
                                       time: ProcessInfo.processInfo.systemUptime)
                    } catch {
                        guard !Task.isCancelled, version == ticket else { return }
                        trafficFailureStreak += 1
                        if trafficFailureStreak == 1 || trafficFailureStreak == 5 || trafficFailureStreak % 30 == 0 {
                            AppLog.warn("Proxy", "读取核心流量统计失败",
                                        metadata: ["streak": String(trafficFailureStreak), "error": error.localizedDescription])
                        }
                        traffic.unavailable()
                    }
                    trafficHistory = Array((trafficHistory + [traffic]).suffix(60))
                }
                let interval = paused ? 5.0 : currentTrafficPollInterval
                try? await Task.sleep(for: .seconds(interval))
            }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled, let self, version == ticket {
                let started = Date()
                if !systemSleeping {
                    await probe()
                }
                // 精准休眠至下一探测时间或最早到期解冻节点；当队列全部失联时缩短重试间隔（最长 3 秒）以加速自愈。
                repeat {
                    let effectiveInterval = (self.route != .direct && self.selectedNode == nil && !self.library.queue.isEmpty)
                        ? min(3.0, Double(max(1, self.probeInterval)))
                        : Double(max(1, self.probeInterval))
                    let next = started.addingTimeInterval(effectiveInterval)
                    let thaw = library.queue.compactMap { self.frozenUntil[$0] }.filter { $0 > started }.min() ?? .distantFuture
                    let delay = min(next, thaw).timeIntervalSinceNow
                    guard delay > 0 else { break }
                    let slice = min(5.0, delay)
                    try? await Task.sleep(for: .seconds(slice))
                } while !Task.isCancelled
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.version == ticket else { return }
                self.systemSleeping = true
                AppLog.info("Proxy", "系统即将休眠，暂停代理探测与流量轮询", metadata: ["access": self.access.rawValue])
            }
        }
        screenSleepObserver = center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.version == ticket else { return }
                self.screenSleeping = true
            }
        }
        screenWakeObserver = center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.version == ticket else { return }
                self.screenSleeping = false
            }
        }
        wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.version == ticket else { return }
                self.systemSleeping = false
                self.screenSleeping = false
                self.consecutiveControlFailures = 0
                let grace: TimeInterval = self.access == .tun ? 2.5 : 0.6
                self.wakeGraceUntil = Date().addingTimeInterval(grace)
                self.event("唤醒后重新检查")
                if self.access == .tun {
                    // 虚拟网卡在系统唤醒后需要短暂时间重建默认路由与 DNS，先等待再重新探测。
                    try? await Task.sleep(for: .milliseconds(1200))
                    guard self.version == ticket, !self.systemSleeping else { return }
                }
                await self.probe()
            }
        }
    }
    private func probeAfterChange() {
        if probing { probeAfterReload = true }
        else { Task { await self.probe() } }
    }

    private func resetProbeMeasurements() {
        nodeLatencies = [:]
        guard active else { return }
        revision = UUID()
        health = RelayHealth()
        frozenUntil = [:]
        if !applying { probeAfterChange() }
    }

    private func probeIsCurrent(_ ticket: UUID, revision probeRevision: UUID) -> Bool {
        active && version == ticket && revision == probeRevision && !applying && !Task.isCancelled
    }

    private func probeBatch(_ ids: ArraySlice<String>, using api: RelayConnection, ticket: UUID, revision: UUID) async -> [String: Int]? {
        guard probeIsCurrent(ticket, revision: revision) else { return nil }
        let url = probeURL, timeout = probeTimeout
        return await withTaskGroup(of: (String, RelayProbeOutcome).self) { group in
            for id in ids where (frozenUntil[id] ?? .distantPast) <= Date() {
                group.addTask { (id, await api.delay(for: id, url: url, timeout: timeout, revision: revision)) }
            }
            var results = [String: Int]()
            var controllerUnavailable = false
            for await (id, outcome) in group {
                guard probeIsCurrent(ticket, revision: revision) else { group.cancelAll(); return nil }
                // 手动测速、当前出口和后台备选共享一次测量。冻结期间忽略先前在途的结果。
                if (health.frozenUntil[id] ?? .distantPast) > Date() { results[id] = -1; continue }
                if nodeLatencies[id] != outcome { nodeLatencies[id] = outcome }
                if outcome == .controllerUnavailable {
                    controllerUnavailable = true
                    continue
                }
                let delay = outcome.milliseconds ?? -1
                results[id] = delay
                health.record([id: delay], now: .now, freezeSeconds: max(1, freezeSeconds))
                if frozenUntil != health.frozenUntil { frozenUntil = health.frozenUntil }
            }
            // 控制接口失联不能证明节点故障。保留当前出口，下一轮重新测量。
            return controllerUnavailable ? nil : results
        }
    }

    /// 按延迟结果对节点队列做稳定排序：可用节点按毫秒升序靠前，未测节点居中，超时/失败沉底。
    nonisolated static func sortByLatency(_ ids: [String], latencies: [String: RelayProbeOutcome]) -> [String] {
        func rank(_ outcome: RelayProbeOutcome?) -> (Int, Int) {
            switch outcome {
            case .measured(let ms): return (0, ms)
            case nil: return (1, 0)
            case .controllerUnavailable: return (2, 0)
            case .timedOut, .unreachable: return (3, 0)
            }
        }
        return ids.enumerated().sorted { lhs, rhs in
            let l = rank(latencies[lhs.element])
            let r = rank(latencies[rhs.element])
            if l != r { return l < r }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 立即按当前测速延迟对队列排序；若无未保存草稿则直接保存队列顺序。
    @discardableResult
    func sortQueueByLatency(persist: Bool = true, silent: Bool = false) -> Bool {
        let current = draftQueue ?? library.queue
        let sorted = Self.sortByLatency(current, latencies: nodeLatencies)
        let preferredNeedsUpdate: Bool = {
            guard let first = sorted.first, let fastestMs = nodeLatencies[first]?.milliseconds else { return false }
            guard let currentPreferred = library.selectedGroup?.preferredNodeID else { return false }
            guard currentPreferred != first else { return false }
            guard let currentMs = nodeLatencies[currentPreferred]?.milliseconds else { return true }
            return fastestMs < currentMs
        }()
        let canPersist = persist && !organizingQueue && draftQueue == nil && !applying && !starting && !readError
        guard sorted != current || (canPersist && preferredNeedsUpdate) else { return false }
        if canPersist {
            var next = library
            next.queue = sorted
            guard next.queue == sorted else {
                if !silent { event("动态组的成员由正则表达式决定，请编辑匹配规则。") }
                return false
            }
            if preferredNeedsUpdate, let fastest = sorted.first {
                next.preferredNodeID = fastest
            }
            return persistGroups(next, message: silent ? nil : "已按延迟从低到高排序")
        }
        draftQueue = sorted
        if !silent { status = draftQueue == nil ? "已恢复保存的顺序。" : "已按延迟排序，请点击「保存」生效。" }
        return true
    }

    /// 中止当前手动测速并回收独立测速核心（若存在）。
    func cancelManualProbe() {
        manualProbeToken = UUID()
        probingAll = false
        probeCompleted = 0
        probeTotal = 0
        teardownStandaloneProbeSession()
    }

    private func teardownStandaloneProbeSession() {
        standaloneProbeAPI?.close()
        standaloneProbeAPI = nil
        guard let probeWatch = standaloneProbeSession else { return }
        standaloneProbeSession = nil
        if probeWatch.isRunning {
            try? probeWatch.requestStop()
            Task {
                try? await probeWatch.waitForExit()
            }
        } else {
            try? FileManager.default.removeItem(at: probeWatch.directory)
        }
    }

    /// 滑动窗口高并发探测：任意节点返回立即写入延迟并补位下一个节点，彻底消除分批等待长尾超时的瓶颈。
    private func probeConcurrent(
        _ ids: [String],
        using connection: RelayConnection,
        probeRevision: UUID,
        includeFrozen: Bool,
        recordHealth: Bool,
        trackProgress: Bool,
        isStillValid: @escaping () -> Bool
    ) async -> Bool {
        let targetIDs = includeFrozen ? ids : ids.filter { (frozenUntil[$0] ?? .distantPast) <= Date() }
        guard !targetIDs.isEmpty, isStillValid() else { return isStillValid() }
        let url = probeURL, timeout = probeTimeout
        let maxWorkers = min(targetIDs.count, Self.probeConcurrency)
        var nextIndex = 0
        var controllerErrors = 0

        return await withTaskGroup(of: (String, RelayProbeOutcome).self) { group in
            while nextIndex < maxWorkers {
                let id = targetIDs[nextIndex]
                nextIndex += 1
                group.addTask { (id, await connection.delay(for: id, url: url, timeout: timeout, revision: probeRevision)) }
            }
            for await (id, outcome) in group {
                guard isStillValid() else {
                    group.cancelAll()
                    return false
                }
                if trackProgress { probeCompleted += 1 }
                if !includeFrozen, (health.frozenUntil[id] ?? .distantPast) > Date() {
                    if nextIndex < targetIDs.count {
                        let nextID = targetIDs[nextIndex]
                        nextIndex += 1
                        group.addTask { (nextID, await connection.delay(for: nextID, url: url, timeout: timeout, revision: probeRevision)) }
                    }
                    continue
                }
                if nodeLatencies[id] != outcome { nodeLatencies[id] = outcome }
                if outcome == .controllerUnavailable {
                    controllerErrors += 1
                } else if recordHealth {
                    let delay = outcome.milliseconds ?? -1
                    health.record([id: delay], now: .now, freezeSeconds: max(1, freezeSeconds))
                    if frozenUntil != health.frozenUntil { frozenUntil = health.frozenUntil }
                }
                if nextIndex < targetIDs.count {
                    let nextID = targetIDs[nextIndex]
                    nextIndex += 1
                    group.addTask { (nextID, await connection.delay(for: nextID, url: url, timeout: timeout, revision: probeRevision)) }
                }
            }
            return controllerErrors < targetIDs.count
        }
    }

    /// 测速当前队列中的全部节点；支持未连接状态下自动拉起轻量临时核心测速，并在完成后按设置自动排序。
    func probeAllQueueNodes() async {
        let queue = draftQueue ?? library.queue
        await probeManualNodes(queue, allowAutoSort: true)
    }

    /// 对单个节点发起即时测速（未连接时同样可用）。
    func probeNode(_ id: String) async {
        await probeManualNodes([id], allowAutoSort: false)
    }

    private func probeManualNodes(_ rawIDs: [String], allowAutoSort: Bool) async {
        let knownIDs = Set(library.nodes.map(\.id))
        var seen = Set<String>()
        let ids = rawIDs.filter { knownIDs.contains($0) && seen.insert($0).inserted }
        guard !ids.isEmpty, !probingAll, !starting, !applying else { return }
        guard RelayAPI.validProbeURL(probeURL) else {
            status = "请填写有效的 HTTP 或 HTTPS 探测网址。"
            return
        }
        let probeTicket = UUID()
        manualProbeToken = probeTicket
        probingAll = true
        probeCompleted = 0
        probeTotal = ids.count
        let probeRevision = revision
        let connectedTicket = version

        defer {
            if manualProbeToken == probeTicket {
                probingAll = false
                probeCompleted = 0
                probeTotal = 0
            }
        }

        if active, let api {
            // 已连接时直接复用运行中的本机核心，零额外启动耗时。
            let completed = await probeConcurrent(
                ids,
                using: api,
                probeRevision: probeRevision,
                includeFrozen: true,
                recordHealth: true,
                trackProgress: true
            ) { [weak self] in
                guard let self else { return false }
                return self.manualProbeToken == probeTicket
                    && self.probeIsCurrent(connectedTicket, revision: probeRevision)
            }
            guard completed, manualProbeToken == probeTicket, !Task.isCancelled else { return }
            finishManualProbe(ids: ids, allowAutoSort: allowAutoSort)
            return
        }

        // 未连接状态下按需拉起无端口、无系统代理、无 TUN 的独立临时核心完成测速，结束后立即销毁。
        refreshCorePath()
        guard !corePath.isEmpty else {
            status = "请重新安装完整的应用，或在「本地核心」中选择 Mihomo。"
            return
        }
        guard let watchExecutable else {
            status = "找不到 Puar 的核心看护程序，无法测速。"
            return
        }
        teardownStandaloneProbeSession()
        let dir = sessionsRoot.appendingPathComponent("probe-" + probeTicket.uuidString)
        let probeWatch = RelayCoreSession(directory: dir, tun: false)
        var localAPI: RelayConnection?
        defer {
            localAPI?.close()
            if standaloneProbeAPI === localAPI { standaloneProbeAPI = nil }
            if standaloneProbeSession === probeWatch { standaloneProbeSession = nil }
            if probeWatch.isRunning {
                try? probeWatch.requestStop()
                Task { try? await probeWatch.waitForExit() }
            } else {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        do {
            let controllerPort = try relayLoopbackPort()
            let token = UUID().uuidString + UUID().uuidString
            let probeConfig = RelayCoreConfig(
                library: library,
                route: .rule,
                port: 0,
                controller: controllerPort,
                token: token,
                tun: false,
                logLevel: .error,
                probeOnly: true
            )
            try RelayFiles.store(probeConfig.data(), at: dir.appendingPathComponent("config.json"))
            standaloneProbeSession = probeWatch
            try await probeWatch.launch(watcher: watchExecutable, core: corePath,
                                        authorize: systemSettings.authorizeTun,
                                        helperClient: nil,
                                        coreLogDirectory: nil)
            guard manualProbeToken == probeTicket, !Task.isCancelled else { return }
            let connection = RelayConnection(port: controllerPort, token: token)
            localAPI = connection
            standaloneProbeAPI = connection

            var coreReady = false
            for _ in 0..<80 {
                guard manualProbeToken == probeTicket, !Task.isCancelled else { return }
                guard probeWatch.isRunning else { throw RelayError("临时测速核心未能启动，请检查 Mihomo 核心配置。") }
                if await connection.pingVersion(deadline: 2) {
                    coreReady = true
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard coreReady else { throw RelayError("临时测速核心响应超时，请稍后重试。") }
            try await connection.waitForProxies(ids.map { "n-" + $0 }, timeout: 4)
            guard manualProbeToken == probeTicket, !Task.isCancelled else { return }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("config.json"))

            let completed = await probeConcurrent(
                ids,
                using: connection,
                probeRevision: probeTicket,
                includeFrozen: true,
                recordHealth: false,
                trackProgress: true
            ) { [weak self] in
                guard let self else { return false }
                return self.manualProbeToken == probeTicket
                    && !self.active && !self.starting && !self.applying && !Task.isCancelled
            }
            guard completed, manualProbeToken == probeTicket, !Task.isCancelled else { return }
            finishManualProbe(ids: ids, allowAutoSort: allowAutoSort)
        } catch {
            guard manualProbeToken == probeTicket, !Task.isCancelled else { return }
            let detail = (error as? RelayError)?.message ?? "独立测速失败，请检查本机 Mihomo 核心。"
            event(detail, level: .warning)
        }
    }

    private func finishManualProbe(ids: [String], allowAutoSort: Bool) {
        let reachable = ids.filter { nodeLatencies[$0]?.milliseconds != nil }.count
        let failed = ids.count - reachable
        var sorted = false
        if allowAutoSort && autoSortByLatency && reachable > 0 {
            sorted = sortQueueByLatency(persist: draftQueue == nil, silent: true)
        }
        guard ids.count > 1 else { return }
        if sorted {
            status = "测速完成：\(reachable) 个可用，\(failed) 个超时或失败，已按延迟排序。"
        } else {
            status = "测速完成：\(reachable) 个可用，\(failed) 个超时或失败。"
        }
    }

    private func probeStandbys(_ ids: [String]) async {
        guard active, let api, !ids.isEmpty, !probingAll, !applying else { return }
        let ticket = version, probeRevision = revision
        probingAll = true
        defer { if version == ticket, revision == probeRevision { probingAll = false } }
        _ = await probeConcurrent(
            ids,
            using: api,
            probeRevision: probeRevision,
            includeFrozen: false,
            recordHealth: true,
            trackProgress: false
        ) { [weak self] in
            self?.probeIsCurrent(ticket, revision: probeRevision) == true
        }
    }

    func probe() async {
        guard active, !probing, !applying, !systemSleeping, let api else { return }
        let ticket = version, probeRevision = revision, ids = library.queue
        probing = true
        defer {
            if version == ticket {
                probing = false
                if probeAfterReload {
                    probeAfterReload = false
                    Task { await self.probe() }
                }
            }
        }
        if access == .system {
            do { try systemSettings.checkOwnership() } catch {
                AppLog.warn("Proxy", "系统代理归属校验失败，断开连接", metadata: ["error": error.localizedDescription])
                stop(reason: "系统代理或网络服务已变更")
                return
            }
        }
        let now = Date()
        var order = health.probeOrder(queue: ids, preferred: library.preferredNodeID, current: selectedNode, returnToPreferred: returnToPreferred, now: now)
        // 若所有节点此前因本机网络瞬断全部进入冻结期且当前无可用出口，立即破冰重测，避免干等 120 秒断网。
        if order.isEmpty && !ids.isEmpty && selectedNode == nil {
            health = RelayHealth()
            frozenUntil = [:]
            order = health.probeOrder(queue: ids, preferred: library.preferredNodeID, current: selectedNode, returnToPreferred: returnToPreferred, now: now)
        }
        // 识别刚刚到期解冻的节点，避免周期心跳遗漏冻结期满的节点恢复检测。
        let thawed = order.filter { id in
            guard let until = health.frozenUntil[id] else { return false }
            return until <= now
        }
        if route == .direct {
            status = "已连接 · 直连"
            let targets = Array(NSOrderedSet(array: (order.first.map { [$0] } ?? []) + thawed)) as? [String] ?? []
            if !targets.isEmpty {
                _ = await probeBatch(targets[...], using: api, ticket: ticket, revision: probeRevision)
            }
            return
        }
        var next: String?
        var delay: Int?
        var probedIDs = Set<String>()
        // 已有健康出口时，首轮仅探测首位候选节点（外加刚解冻的节点）；若当前活跃出口单次超时，快速复测一次过滤偶发抖动。
        if let primary = order.first, selectedNode != nil {
            if primary == selectedNode {
                let firstTry = await api.delay(for: primary, url: probeURL, timeout: probeTimeout, revision: probeRevision)
                guard probeIsCurrent(ticket, revision: probeRevision) else { return }
                if firstTry == .controllerUnavailable { return }
                var finalOutcome = firstTry
                if finalOutcome.milliseconds == nil {
                    try? await Task.sleep(for: .milliseconds(220))
                    guard probeIsCurrent(ticket, revision: probeRevision) else { return }
                    let secondTry = await api.delay(for: primary, url: probeURL, timeout: probeTimeout, revision: probeRevision)
                    guard probeIsCurrent(ticket, revision: probeRevision) else { return }
                    if secondTry == .controllerUnavailable { return }
                    finalOutcome = secondTry
                }
                probedIDs.insert(primary)
                if nodeLatencies[primary] != finalOutcome { nodeLatencies[primary] = finalOutcome }
                let ms = finalOutcome.milliseconds ?? -1
                health.record([primary: ms], now: .now, freezeSeconds: max(1, freezeSeconds))
                if frozenUntil != health.frozenUntil { frozenUntil = health.frozenUntil }
                if ms >= 0 {
                    next = primary
                    delay = ms
                }
                let extraThawed = thawed.filter { $0 != primary }
                if !extraThawed.isEmpty {
                    _ = await probeBatch(extraThawed[...], using: api, ticket: ticket, revision: probeRevision)
                    guard probeIsCurrent(ticket, revision: probeRevision) else { return }
                    probedIDs.formUnion(extraThawed)
                }
            } else {
                var initial = [primary]
                for id in thawed where id != primary { initial.append(id) }
                guard let results = await probeBatch(initial[...], using: api, ticket: ticket, revision: probeRevision),
                      probeIsCurrent(ticket, revision: probeRevision) else { return }
                probedIDs.formUnion(initial)
                if let latencyValue = results[primary], latencyValue >= 0 {
                    next = primary
                    delay = latencyValue
                }
            }
        }
        if next == nil {
            let remainingOrder = order.filter { !probedIDs.contains($0) }
            for offset in stride(from: 0, to: remainingOrder.count, by: Self.probeBatchSize) {
                let end = min(offset + Self.probeBatchSize, remainingOrder.count)
                let batch = remainingOrder[offset..<end]
                guard let results = await probeBatch(batch, using: api, ticket: ticket, revision: probeRevision),
                      probeIsCurrent(ticket, revision: probeRevision) else { return }
                probedIDs.formUnion(batch)
                if let selected = batch.first(where: { (results[$0] ?? -1) >= 0 }) {
                    next = selected
                    delay = results[selected]
                    break
                }
            }
        }
        let targetSelection = next.map { "n-" + $0 } ?? "REJECT"
        do {
            // 仅当目标出口与核心当前已生效出口不一致时才发送写入，避免周期性无意义写请求在网络抖动时误杀连接。
            if targetSelection != appliedSelection {
                try await api.setSelection("SHOUBIAN", name: targetSelection)
                guard version == ticket, revision == probeRevision else { return }
                appliedSelection = targetSelection
            }
            consecutiveControlFailures = 0
            if next != selectedNode || next == nil && status != "队列全部不可用，继续探测" {
                event(next == nil ? "队列全部不可用，继续探测" : "新连接已切换至队列第 \((ids.firstIndex(of: next!) ?? 0) + 1) 项")
            }
            selectedNode = next; latency = delay
            // 若存在尚未探测的刚解冻节点，仅补测这些节点，避免后台高频全量探测整个队列。
            let pendingThawed = thawed.filter { !probedIDs.contains($0) }
            if !pendingThawed.isEmpty, !probingAll {
                standbyLoop?.cancel()
                standbyLoop = Task { await self.probeStandbys(pendingThawed) }
            }
        } catch {
            guard version == ticket, revision == probeRevision else { return }
            if session?.isRunning != true {
                let diag = await session?.fetchExitDiagnostics()
                AppLog.error("Proxy", "切换出口时检测到代理核心已退出",
                             metadata: ["error": error.localizedDescription, "diagnostics": diag ?? "无"])
                stop(reason: "核心已退出")
                return
            }
            let inWakeGrace = Date() < wakeGraceUntil
            let alive = await api.pingVersion(deadline: 4)
            guard version == ticket, revision == probeRevision else { return }
            if alive {
                consecutiveControlFailures = 0
                AppLog.warn("Proxy", "切换核心出口单次失败，但核心控制接口仍在线，保留连接待下轮重试",
                            metadata: ["target": targetSelection, "error": error.localizedDescription])
                return
            }
            if inWakeGrace {
                AppLog.warn("Proxy", "唤醒宽限期内控制接口暂未就绪，保留连接等待恢复",
                            metadata: ["error": error.localizedDescription])
                return
            }
            consecutiveControlFailures += 1
            AppLog.warn("Proxy", "本机核心控制接口无响应",
                        metadata: ["consecutiveFailures": String(consecutiveControlFailures),
                                   "threshold": String(Self.maxControlFailuresBeforeStop),
                                   "error": error.localizedDescription])
            if consecutiveControlFailures >= Self.maxControlFailuresBeforeStop {
                AppLog.error("Proxy", "本机核心连续多次失去响应，强制断开连接",
                             metadata: ["consecutiveFailures": String(consecutiveControlFailures),
                                        "error": error.localizedDescription])
                stop(reason: "本机核心失去响应", rememberStopped: false)
            }
        }
    }
    func stop(reason: String = "已断开", rememberStopped: Bool = true) {
        if rememberStopped {
            prefs.set(false, forKey: Self.resumeOnLaunchKey)
        }
        _ = disconnect(reason: reason, changingAccess: false)
    }

    private func disconnect(reason: String, changingAccess: Bool) -> Bool {
        AppLog.info("Proxy", "执行断开代理流程",
                    metadata: ["reason": reason,
                               "changingAccess": String(changingAccess),
                               "access": access.rawValue,
                               "wasActive": String(active),
                               "wasStarting": String(starting),
                               "corePid": session?.managedPID.map(String.init) ?? "无"])
        var result = reason
        if systemSettings.pending() {
            do { try systemSettings.restore(false) }
            catch {
                result = "系统代理待核对：" + error.localizedDescription
                if changingAccess { accessError = result; event(result, level: .error); return false }
            }
        }
        let previous = session
        if let previous, previous.isRunning {
            if let closingAPI = api {
                // 停止核心前尝试通知 Mihomo 主动释放活跃连接，减少 root 端留存跨 UID TIME_WAIT 套接字。
                Task { _ = try? await closingAPI.request("/connections", method: "DELETE", deadline: 0.4) }
            }
            do { try previous.requestStop() }
            catch {
                let detail = "未能通知看护断开，请检查会话目录权限并重试。"
                accessError = detail; event(detail, level: .error); return false
            }
            retiringSession = previous
        } else if let previous { try? FileManager.default.removeItem(at: previous.directory) }
        probeAfterReload = false
        appliedSelection = nil
        consecutiveControlFailures = 0
        systemSleeping = false
        wakeGraceUntil = .distantPast
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        version = UUID(); loop?.cancel(); loop = nil
        trafficLoop?.cancel(); trafficLoop = nil
        standbyLoop?.cancel(); standbyLoop = nil
        traffic = RelayTraffic(); trafficHistory = []; connections = []; frozenUntil = [:]; health = RelayHealth()
        applying = false
        probing = false
        cancelManualProbe()
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }; wake = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }; sleepObserver = nil
        if let screenSleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(screenSleepObserver) }; screenSleepObserver = nil
        if let screenWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(screenWakeObserver) }; screenWakeObserver = nil
        screenSleeping = false
        accessError = nil
        api?.close(); api = nil; config = nil; session = nil
        active = false; starting = false; needsRecovery = systemSettings.pending(); selectedNode = nil; latency = nil
        let waiting = previous?.tun == true && previous?.isRunning == true && reason == "已断开"
        event(waiting ? "正在回收虚拟网卡与路由" : result)
        // 切换接入方式时由紧随其后的 start(using:) 统一串行等待 retiringSession 退出，避免双任务并发争抢。
        if !changingAccess, let previous, retiringSession === previous {
            let ticket = version
            Task {
                do {
                    try await previous.waitForExit()
                    if retiringSession === previous { retiringSession = nil }
                    if waiting && version == ticket { event(result) }
                } catch { if version == ticket { accessError = error.localizedDescription; event(error.localizedDescription) } }
            }
        }
        return true
    }
    func recover(keep: Bool) {
        let alert = NSAlert(); alert.messageText = keep ? "保留当前系统设置并移除恢复快照？" : "恢复连接前的系统代理？"
        alert.informativeText = keep ? "请先确认系统代理已与 Puar 断开。" : "这会将原网络服务的 HTTP、HTTPS、SOCKS 与自动配置恢复到保存值。"
        alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"确认")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { if keep { try systemSettings.keepExternal() } else { try systemSettings.restore(true) }; needsRecovery = systemSettings.pending(); event("已处理上次设置") }
        catch { status = error.localizedDescription }
    }
    func prepareForExit() -> Bool {
        // 退出尚在等录制收尾时，不能让未完成的启动或模式切换重新接管网络。
        if starting || (active && applying && access == .local) {
            return disconnect(reason: "已取消连接", changingAccess: false)
        }
        guard active, systemSettings.pending() else { return true }
        do { try systemSettings.checkOwnership() } catch { return true }
        do {
            try systemSettings.restore(false)
            needsRecovery = false
            // 恢复成功后立即同步状态。即使安装程序启动失败，也不会继续显示系统代理已连接。
            return disconnect(reason: "系统代理已恢复，连接已断开", changingAccess: false)
        }
        catch {
            let alert = NSAlert()
            alert.messageText = "暂时无法恢复系统代理"
            alert.informativeText = "本机端口会继续服务。请在网络代理窗口处理恢复设置后退出。"
            alert.addButton(withTitle:"返回代理设置")
            alert.runModal(); show(); return false
        }
    }
    func closeWindow() {
        if let observer = windowCloseObserver { NotificationCenter.default.removeObserver(observer); windowCloseObserver = nil }
        window?.orderOut(nil)
        window?.contentView = nil
        window?.close()
        window = nil
        scheduled?.cancel(); scheduled = nil
        cancelSubscription()
        MemoryRelief.releaseUnusedHeap()
    }
    func shutdown() {
        cancelManualProbe()
        closeWindow()
        window?.contentView = nil
        window?.close(); window = nil
        // 应用退出或升级重启时保留“上次开启状态”，以便下次启动自动恢复代理。
        if active || starting { stop(reason: "已断开", rememberStopped: false) }
    }
}
