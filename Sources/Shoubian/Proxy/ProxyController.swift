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
    @Published private(set) var library = RelayLibrary() {
        didSet {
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
            guard var draft = draftQueue else { return }
            let valid = library.selectedGroup?.matchPattern == nil ? Set(library.nodes.map(\.id)) : Set(library.queue)
            draft.removeAll { !valid.contains($0) }
            let known = Set(oldValue.queue).union(draft)
            draft.append(contentsOf: library.queue.filter { !known.contains($0) })
            draftQueue = draft == library.queue ? nil : draft
        }
    }
    @Published var draftQueue: [String]?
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
        didSet { if probingAll { probingAll = false } }
    }
    @Published var selectedNode: String?
    @Published var latency: Int?
    @Published private(set) var nodeLatencies: [String: RelayProbeOutcome] = [:]
    @Published private(set) var probingAll = false
    @Published var needsRecovery: Bool
    private var ready = false
    private var readError = false
    private var version = UUID()
    private var subscriptionVersion = UUID()
    private var session: RelayCoreSession?
    private var retiringSession: RelayCoreSession?
    private var api: RelayConnection?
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
    private static let maxControlFailuresBeforeStop = 3
    @Published private(set) var probing = false
    private var probeAfterReload = false
    private var appliedSelection: String?
    private var consecutiveControlFailures = 0
    private var systemSleeping = false
    private var wakeGraceUntil: Date = .distantPast
    private var activityToken: NSObjectProtocol?
    private var loop: Task<Void,Never>?
    private var window: NSWindow?
    private var wake: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private let prefs: UserDefaults
    private let sessionsRoot: URL
    private let watchExecutable: URL?
    private let systemSettings: RelaySystemSettings
    private let saveLibrary: (RelayLibrary) throws -> Void
    private let subscriptionConfiguration: URLSessionConfiguration?
    // 订阅地址可能带有凭据，日志只记录固定提示和本地校验错误。
    private var transfers: URLSession?
    private func subscriptionSession() -> URLSession {
        if let transfers { return transfers }
        let c = subscriptionConfiguration ?? .ephemeral
        c.httpShouldSetCookies = false; c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 30
        let session = URLSession(configuration: c, delegate: SecureSubscriptionSession(), delegateQueue: nil)
        transfers = session
        return session
    }
    init(defaults: UserDefaults = .standard, sessionsRoot: URL = RelayFiles.root,
         watchExecutable: URL? = Bundle.main.executableURL,
         subscriptionConfiguration: URLSessionConfiguration? = nil,
         systemSettings: RelaySystemSettings = RelaySystemSettings(),
         bundle: Bundle = .main,
         saveLibrary: @escaping (RelayLibrary) throws -> Void = RelayFiles.save) {
        self.systemSettings = systemSettings
        needsRecovery = systemSettings.pending()
        self.saveLibrary = saveLibrary
        self.subscriptionConfiguration = subscriptionConfiguration
        self.sessionsRoot = sessionsRoot; self.watchExecutable = watchExecutable
        prefs = defaults
        probeInterval = min(3600, max(1, defaults.object(forKey: "relay.probeInterval") as? Int ?? 10))
        freezeSeconds = min(86400, max(1, defaults.object(forKey: "relay.freezeSeconds") as? Int ?? 120))
        returnToPreferred = defaults.object(forKey: "relay.returnToPreferred") as? Bool ?? true
        coreLogLevel = AppLogLevel(rawValue: defaults.string(forKey: "relay.coreLogLevel") ?? "") ?? .info
        automatic = defaults.bool(forKey:"relay.automatic")
        probeURL = defaults.string(forKey:"relay.probeURL") ?? RelayAPI.defaultProbeURL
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

    func load(read: () throws -> RelayLibrary = RelayFiles.read) {
        guard !ready || readError else { return }
        do {
            library = try read(); ready = true; readError = false
            AppLog.info("Proxy", "订阅库已载入",
                        metadata: ["sources": String(library.sources.count),
                                   "nodes": String(library.nodes.count),
                                   "queue": String(library.queue.count)])
        } catch {
            readError = true
            status = "订阅库未能打开，原文件已保留。请解锁钥匙串并重试。"
            AppLog.error("Proxy", "载入订阅库失败", metadata: ["error": error.localizedDescription])
        }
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
                let data: Data
                if let file {
                    let values = try file.resourceValues(forKeys: [.fileSizeKey])
                    guard let length = values.fileSize, length <= RelayImport.limit else { throw RelayError("配置超过 2 MiB。") }
                    data = try Data(contentsOf: file)
                } else if let remote {
                    var request = URLRequest(url: remote)
                    request.setValue("clash-verge/Puar", forHTTPHeaderField: "User-Agent")
                    let (bytes, response) = try await subscriptionSession().bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw RelayError("服务方未返回有效订阅。") }
                    guard (200..<300).contains(http.statusCode) else { throw RelayError("订阅服务返回 HTTP \(http.statusCode)，请检查订阅链接。") }
                    var result = Data()
                    for try await byte in bytes {
                        guard result.count < RelayImport.limit else { throw RelayError("订阅超过 2 MiB。") }
                        result.append(byte)
                    }
                    data = result
                } else { return }
                try Task.checkCancellation()
                let next = try await Task.detached {
                    try RelayImport.parse(data, source: id, address: remote ?? source?.address, name: source?.address?.host ?? name)
                }.value
                guard ticket == subscriptionVersion else { return }
                if source != nil && !previewChanges { await accept(next) }
                else { preview = next; status = "核对节点后确认导入。" }
            } catch {
                AppLog.warn("Proxy", "订阅读取失败",
                            metadata: ["host": remote?.host ?? "local", "error": error.localizedDescription])
                if ticket == subscriptionVersion { event((error as? RelayError)?.message ?? "同步失败，请核对订阅地址或网络。上次有效配置已保留。") }
            }
        }
    }
    func cancelPreview() {
        preview = nil
        status = active ? "已连接" : "未连接"
    }
    func accept(_ source: RelaySource) async {
        guard !readError else { status = "请先成功打开本地订阅库。"; return }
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
    func changeQueue(_ queue: [String]) {
        guard !applying, !starting, !readError, Set(queue).count == queue.count,
              Set(queue).isSubset(of:library.nodes.map(\.id)) else { return }
        var next = library; next.queue = queue
        guard next.queue == queue else { event("动态组的成员由正则表达式决定，请编辑匹配规则。"); return }
        persistGroups(next, message: "节点顺序已保存")
    }

    @discardableResult func saveGroup(_ group: RelayNodeGroup) -> Bool {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !library.groups.contains(where: { $0.name == name && $0.id != group.id }) else {
            event("请使用尚未存在的节点组名称。"); return false
        }
        var saved = group
        saved.name = name
        saved.followedSource = nil
        do { saved.nodeIDs = try group.matchedNodeIDs(in: library.nodes) }
        catch { event(error.localizedDescription); return false }
        var next = library
        if let index = next.groups.firstIndex(where: { $0.id == group.id }) {
            if saved.matchPattern == nil, next.groups[index].nodeIDs == saved.nodeIDs {
                saved.followedSource = next.groups[index].followedSource
            }
            next.groups[index] = saved
        }
        else { next.groups.append(saved) }
        return persistGroups(next, message: "节点组已保存")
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

    @discardableResult private func persistGroups(_ next: RelayLibrary, message: String) -> Bool {
        guard !applying, !starting, !readError else { return false }
        let changed = next.queue != library.queue || next.selectedGroupID != library.selectedGroupID
        let needsNetworkReload = next.networkSettings != library.networkSettings
        do { try saveLibrary(next) }
        catch { event("节点组保存失败，原设置已保留。"); return false }
        draftQueue = nil
        library = next
        config?.library = next
        event(message)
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
                let retained = selectedNode.flatMap { next.queue.contains($0) ? $0 : nil }
                let selection = retained.map { "n-" + $0 } ?? "REJECT"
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
                    if retained == nil { latency = nil }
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
        if await replace(next) { event("规则预设已更新") }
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
                        try await api.setSelection("SHOUBIAN", name: "REJECT")
                        appliedSelection = "REJECT"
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
                let targetSelection = retainedNode?.coreName ?? "REJECT"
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
    func start() { start(using: access) }

    private func start(using target: RelayAccess) {
        guard !starting, !active, !applying, !needsRecovery else { return }
        guard RelayAPI.validProbeURL(probeURL) || route == .direct else { status = "请填写有效的 HTTP 或 HTTPS 探测网址。"; return }
        guard !readError, !library.queue.isEmpty || route == .direct else { status = "先导入节点并加入队列。"; return }
        refreshCorePath()
        guard !corePath.isEmpty else { status = "请重新安装完整的应用，或在「本地核心」中选择 Mihomo。"; return }
        accessError = nil
        let ticket = UUID(); version = ticket; starting = true; event("正在验证核心与端口")
        Task { [self] in
            guard version == ticket else { return }
            do {
                guard (1...65535).contains(port) else { throw RelayError("端口应在 1 至 65535 之间。") }
                // 切换网卡或快速重连时，必须等原看护回收核心和路由，而不只是等端口空闲。
                if let retiringSession {
                    try await retiringSession.waitForExit()
                    guard version == ticket else { return }
                    self.retiringSession = nil
                }
                _ = try relayLoopbackPort(port)
                var controllerPort = try relayLoopbackPort()
                while controllerPort == port { controllerPort = try relayLoopbackPort() }
                let dir = sessionsRoot.appendingPathComponent("session-" + ticket.uuidString)
                let watch = RelayCoreSession(directory: dir, tun: target == .tun)
                defer { if !watch.isRunning { try? FileManager.default.removeItem(at: dir) } }
                let c = RelayCoreConfig(library: library, route: route, port: port, controller: controllerPort,
                                        token: UUID().uuidString + UUID().uuidString, tun: watch.tun, logLevel: coreLogLevel)
                try RelayFiles.store(c.data(), at: dir.appendingPathComponent("config.json"))
                session = watch
                let path = corePath
                AppLog.info("Proxy", "准备启动代理核心",
                            metadata: ["targetAccess": target.rawValue,
                                       "route": route.rawValue,
                                       "port": String(port),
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
                try await local.activateGroups(for: c.library, selected: "REJECT", timeout: 5)
                appliedSelection = "REJECT"
                try await local.requireMixedPort(c.port, tun: c.tun)
                guard version == ticket else { return }
                // 选择组已加载，后续热重载通过已认证的本机接口传入配置。
                try FileManager.default.removeItem(at:dir.appendingPathComponent("config.json"))
                if target == .system { try systemSettings.enable(c.port) }
                access = target; starting = false; active = true; needsRecovery = systemSettings.pending()
                consecutiveControlFailures = 0
                switch target {
                case .local: event("本机端口已连接")
                case .system: event("已开启系统代理")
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
    private func startMonitoring(_ ticket: UUID) {
        health = RelayHealth()
        frozenUntil = [:]
        consecutiveControlFailures = 0
        systemSleeping = false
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
                if !systemSleeping {
                    do {
                        let stats = try await api.request("/connections", deadline: 6)
                        guard !Task.isCancelled, version == ticket else { return }
                        guard let upload = stats["uploadTotal"] as? NSNumber, let download = stats["downloadTotal"] as? NSNumber else {
                            throw RelayError("核心未提供流量统计")
                        }
                        if trafficFailureStreak > 0 {
                            AppLog.info("Proxy", "核心流量接口已恢复", metadata: ["previousFailures": String(trafficFailureStreak)])
                            trafficFailureStreak = 0
                        }
                        consecutiveControlFailures = 0
                        traffic.record(upload: upload.int64Value, download: download.int64Value,
                                       time: ProcessInfo.processInfo.systemUptime)
                        let open = (stats["connections"] as? [[String: Any]] ?? []).compactMap(RelayRequestRecord.init)
                        let ids = Set(open.map(\.id))
                        let closed = connections.filter { !ids.contains($0.id) }.map { old in
                            var copy = old; copy.open = false; return copy
                        }
                        let next = Array((open.sorted { $0.started > $1.started } + closed).prefix(150))
                        if next != connections { connections = next }
                    } catch {
                        guard !Task.isCancelled, version == ticket else { return }
                        trafficFailureStreak += 1
                        if trafficFailureStreak == 1 || trafficFailureStreak == 5 || trafficFailureStreak % 30 == 0 {
                            AppLog.warn("Proxy", "读取核心流量统计失败",
                                        metadata: ["streak": String(trafficFailureStreak), "error": error.localizedDescription])
                        }
                        traffic.unavailable()
                    }
                }
                trafficHistory = Array((trafficHistory + [traffic]).suffix(60))
                try? await Task.sleep(for: .seconds(1))
            }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled, let self, version == ticket {
                let started = Date()
                if !systemSleeping {
                    await probe()
                }
                // 最早到期的冻结节点可以提前唤醒探测，修改探测间隔也在一秒内生效。
                repeat {
                    let next = started.addingTimeInterval(Double(max(1, probeInterval)))
                    let thaw = library.queue.compactMap { self.frozenUntil[$0] }.filter { $0 > started }.min() ?? .distantFuture
                    let delay = min(next, thaw).timeIntervalSinceNow
                    guard delay > 0 else { break }
                    try? await Task.sleep(for: .seconds(min(1, delay)))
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
        wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.version == ticket else { return }
                self.systemSleeping = false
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
        guard active else { return }
        revision = UUID()
        health = RelayHealth()
        frozenUntil = [:]
        nodeLatencies = [:]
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

    func probeAllQueueNodes() async {
        let ids = health.probeOrder(queue: library.queue, current: nil, returnToPreferred: true, now: .now)
        await probeStandbys(ids)
    }

    private func probeStandbys(_ ids: [String]) async {
        guard active, let api, !ids.isEmpty, !probingAll, !applying else { return }
        let ticket = version, probeRevision = revision
        probingAll = true
        defer { if version == ticket, revision == probeRevision { probingAll = false } }
        for offset in stride(from: 0, to: ids.count, by: Self.probeBatchSize) {
            let batch = ids[offset..<min(offset + Self.probeBatchSize, ids.count)]
            guard await probeBatch(batch, using: api, ticket: ticket, revision: probeRevision) != nil else { return }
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
        let order = health.probeOrder(queue: ids, current: selectedNode, returnToPreferred: returnToPreferred, now: .now)
        if route == .direct {
            status = "已连接 · 直连"
            await probeStandbys(order)
            return
        }
        var next: String?
        var delay: Int?
        var tested = 0
        for offset in stride(from: 0, to: order.count, by: Self.probeBatchSize) {
            let end = min(offset + Self.probeBatchSize, order.count)
            let batch = order[offset..<end]
            guard let results = await probeBatch(batch, using: api, ticket: ticket, revision: probeRevision),
                  probeIsCurrent(ticket, revision: probeRevision) else { return }
            tested = end
            if let selected = batch.first(where: { (results[$0] ?? -1) >= 0 }) {
                next = selected
                delay = results[selected]
                break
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
            // 已选定出口即可通行，剩余节点分批后台探测，不阻塞当前节点下一轮故障检测。
            if tested < order.count, !probingAll {
                let remaining = Array(order.dropFirst(tested))
                standbyLoop?.cancel()
                standbyLoop = Task { await self.probeStandbys(remaining) }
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
                stop(reason: "本机核心失去响应")
            }
        }
    }
    func stop(reason: String = "已断开") { _ = disconnect(reason: reason, changingAccess: false) }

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
        probingAll = false
        nodeLatencies.removeAll()
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }; wake = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }; sleepObserver = nil
        accessError = nil
        api?.close(); api = nil; config = nil; session = nil
        active = false; starting = false; needsRecovery = systemSettings.pending(); selectedNode = nil; latency = nil
        let waiting = previous?.tun == true && previous?.isRunning == true && reason == "已断开"
        event(waiting ? "正在回收虚拟网卡与路由" : result)
        if let previous, retiringSession === previous {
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
        guard active, systemSettings.pending() else { return true }
        do { try systemSettings.checkOwnership() } catch { return true }
        do { try systemSettings.restore(false); needsRecovery = false; return true }
        catch {
            let alert = NSAlert()
            alert.messageText = "暂时无法恢复系统代理"
            alert.informativeText = "本机端口会继续服务。请在网络代理窗口处理恢复设置后退出。"
            alert.addButton(withTitle:"返回代理设置")
            alert.runModal(); show(); return false
        }
    }
    func closeWindow() {
        window?.orderOut(nil)
        scheduled?.cancel(); scheduled = nil
        subscriptionVersion = UUID()
        subscriptionTask?.cancel(); subscriptionTask = nil
        transfers?.invalidateAndCancel(); transfers = nil
        syncing = false
    }
    func shutdown() {
        closeWindow()
        window?.contentView = nil
        window?.close(); window = nil
        if active || starting { stop() }
    }
}
