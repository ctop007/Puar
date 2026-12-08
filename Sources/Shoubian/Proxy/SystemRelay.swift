import Foundation
import SystemConfiguration
import Security

struct RelayJournal {
    let service: String
    let original: [String: Any]
    let owned: [String: Any]
    static let keys = ["HTTPEnable","HTTPProxy","HTTPPort","HTTPSEnable","HTTPSProxy","HTTPSPort","SOCKSEnable","SOCKSProxy","SOCKSPort","ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"]
    init(service: String, current: [String: Any], port: Int) {
        self.service = service
        var original = current.filter { Self.keys.contains($0.key) }
        var owned: [String: Any] = ["HTTPEnable":1,"HTTPProxy":"127.0.0.1","HTTPPort":port,
                                    "HTTPSEnable":1,"HTTPSProxy":"127.0.0.1","HTTPSPort":port,
                                    "SOCKSEnable":1,"SOCKSProxy":"127.0.0.1","SOCKSPort":port,
                                    "ProxyAutoConfigEnable":0,"ProxyAutoDiscoveryEnable":0]
        if current["ExceptionsList"] == nil || (current["ExceptionsList"] as? [String])?.isEmpty == true {
            original["ExceptionsList"] = current["ExceptionsList"]
            owned["ExceptionsList"] = ["127.0.0.1", "localhost", "*.local"]
        }
        self.original = original
        self.owned = owned
    }
    init(data: Data) throws {
        guard let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let service = object["service"] as? String, let original = object["original"] as? [String:Any],
              let owned = object["owned"] as? [String:Any], Set(owned.keys).subtracting(["ExceptionsList"]) == Set(Self.keys),
              Set(original.keys).isSubset(of: owned.keys) else { throw RelayError("系统代理恢复文件无效。") }
        self.service = service; self.original = original; self.owned = owned
    }
    func data() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["service":service,"original":original,"owned":owned], format: .binary, options: 0)
    }
    func matches(_ current: [String:Any], _ expected: [String:Any]) -> Bool {
        NSDictionary(dictionary: current.filter { Self.keys.contains($0.key) })
            .isEqual(to: expected.filter { Self.keys.contains($0.key) })
    }
    func restored(_ current: [String:Any], force: Bool = false) throws -> [String:Any] {
        guard matches(current, original) || force || matches(current, owned) else {
            throw RelayError("系统代理已被其他软件更改，已保留现状。")
        }
        var result = current
        for key in Self.keys { result[key] = original[key] }
        // 若用户后来编辑过例外列表，只还原代理端口等仍由 Puar 接管的设置。
        if let inserted = owned["ExceptionsList"] as? [String], current["ExceptionsList"] as? [String] == inserted {
            result["ExceptionsList"] = original["ExceptionsList"]
        }
        return result
    }
}

/// 进程级复用系统网络授权引用，在未安装免密助手服务时也能避免短时间内重复弹出授权框。
private final class NetworkAuthorizationCache: @unchecked Sendable {
    static let shared = NetworkAuthorizationCache()
    private let lock = NSLock()
    private var cached: AuthorizationRef?

    func acquire() throws -> AuthorizationRef {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cached {
            // 先尝试非交互刷新权限，若仍在授权有效期内则直接复用且不弹窗。
            let status = copyRights(existing, flags: [.extendRights, .preAuthorize])
            if status == errAuthorizationSuccess { return existing }
            // 凭证已过期，需交互重新授权。
            let interactive = copyRights(existing, flags: [.interactionAllowed, .extendRights, .preAuthorize])
            if interactive == errAuthorizationSuccess { return existing }
            AuthorizationFree(existing, [])
            cached = nil
            throw authorizationError(for: interactive)
        }
        var auth: AuthorizationRef?
        let status = "system.preferences.network".withCString { name in
            var right = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &right) { item in
                var rights = AuthorizationRights(count: 1, items: item)
                return AuthorizationCreate(&rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], &auth)
            }
        }
        guard status == errAuthorizationSuccess, let auth else {
            throw authorizationError(for: status)
        }
        cached = auth
        return auth
    }

    func invalidate() {
        lock.lock()
        if let existing = cached {
            AuthorizationFree(existing, [])
            cached = nil
        }
        lock.unlock()
    }

    private func copyRights(_ auth: AuthorizationRef, flags: AuthorizationFlags) -> OSStatus {
        "system.preferences.network".withCString { name in
            var right = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &right) { item in
                var rights = AuthorizationRights(count: 1, items: item)
                return AuthorizationCopyRights(auth, &rights, nil, flags, nil)
            }
        }
    }

    private func authorizationError(for status: OSStatus) -> RelayError {
        RelayError(status == errAuthorizationCanceled ? "已取消网络设置授权，请重试并允许更改。" :
                   "未取得网络设置权限，请使用管理员账户授权后重试。")
    }
}

enum SystemRelay {
    static var file: URL { RelayFiles.root.appendingPathComponent("system-restore.plist") }
    static var pending: Bool { FileManager.default.fileExists(atPath: file.path) }
    static func primary() throws -> String {
        guard let store = SCDynamicStoreCreate(nil, "Puar" as CFString, nil, nil) else { throw RelayError("无法读取网络服务。") }
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let current = SCDynamicStoreCopyValue(store, key as CFString) as? [String:Any], let id = current["PrimaryService"] as? String { return id }
        }
        throw RelayError("没有活动网络服务。")
    }
    private static func transaction(_ service: String, _ change: ([String:Any]) throws -> [String:Any]) throws {
        let auth = try NetworkAuthorizationCache.shared.acquire()
        guard let prefs = SCPreferencesCreateWithAuthorization(nil, "Puar" as CFString, nil, auth) else {
            NetworkAuthorizationCache.shared.invalidate()
            throw RelayError("系统未允许修改网络设置，请使用管理员账户授权后重试。")
        }
        try changePreferences(prefs, service: service, apply: true, change)
    }
    static func changePreferences(_ prefs: SCPreferences, service: String, apply: Bool,
                                  _ change: ([String:Any]) throws -> [String:Any]) throws {
        guard SCPreferencesLock(prefs, false) else { throw RelayError("无法锁定网络设置，请完成管理员授权并关闭其他正在配置网络的应用后重试。") }
        defer { SCPreferencesUnlock(prefs) }
        guard try stage(prefs, service:service, change) else { return }
        guard SCPreferencesCommitChanges(prefs), !apply || SCPreferencesApplyChanges(prefs)
        else { throw RelayError("未能应用网络设置，恢复快照已保留。") }
    }
    static func stage(_ prefs: SCPreferences, service: String, _ change: ([String:Any]) throws -> [String:Any]) throws -> Bool {
        guard let network = SCNetworkServiceCopy(prefs, service as CFString),
              let proto = SCNetworkServiceCopyProtocol(network, kSCNetworkProtocolTypeProxies) else { throw RelayError("原网络服务已移除，请核对系统网络设置。") }
        let current = SCNetworkProtocolGetConfiguration(proto) as? [String:Any] ?? [:]
        let next = try change(current)
        if NSDictionary(dictionary: current).isEqual(to: next) { return false }
        guard SCNetworkProtocolSetConfiguration(proto,next as CFDictionary) else { throw RelayError("未能写入代理配置，已保留原快照。") }
        return true
    }
    static func enable(port: Int, service: String, helper: RelayHelperClient? = .shared) throws {
        guard !pending else { throw RelayError("上次系统代理设置待恢复，请先在网络代理窗口处理。") }
        if let helper, helper.status(timeout: 0.5).isReady {
            AppLog.info("SystemProxy", "通过免密授权服务开启系统代理", metadata: ["service": service, "port": String(port)])
            let journalData = try helper.setSystemProxy(service: service, port: port)
            do {
                try RelayFiles.store(journalData, at: file)
            } catch {
                AppLog.error("SystemProxy", "保存系统代理快照失败，正在回滚", metadata: ["error": error.localizedDescription])
                try? helper.restoreSystemProxy(service: service, journalData: journalData, force: true)
                throw error
            }
            return
        }
        AppLog.info("SystemProxy", "通过系统网络授权开启系统代理", metadata: ["service": service, "port": String(port)])
        var savedSnapshot = false
        do {
            try transaction(service) { current in
                guard !pending, try primary() == service else { throw RelayError("当前网络服务已变化，请重新开启系统代理。") }
                let journal = RelayJournal(service: service, current: current, port: port)
                try RelayFiles.store(journal.data(), at: file)
                savedSnapshot = true
                return current.merging(journal.owned) { _, v in v }
            }
        } catch {
            AppLog.error("SystemProxy", "开启系统代理失败", metadata: ["error": error.localizedDescription])
            if savedSnapshot { try restore(helper: helper) }
            throw error
        }
    }
    private static func current(_ serviceID: String) throws -> [String:Any] {
        guard let prefs = SCPreferencesCreate(nil,"Puar" as CFString,nil),
              let service = SCNetworkServiceCopy(prefs,serviceID as CFString),
              let proto = SCNetworkServiceCopyProtocol(service,kSCNetworkProtocolTypeProxies)
        else { throw RelayError("原网络服务不可用，请核对设置。") }
        return SCNetworkProtocolGetConfiguration(proto) as? [String:Any] ?? [:]
    }
    static func restore(force: Bool = false, helper: RelayHelperClient? = .shared) throws {
        guard pending else { return }
        let journalData = try Data(contentsOf: file)
        let journal = try RelayJournal(data: journalData)
        let snapshot = try current(journal.service)
        // 先在不弹出提示的情况下检查，实际修改前再持写锁复核。
        let restored = try journal.restored(snapshot, force: force)
        if !NSDictionary(dictionary: snapshot).isEqual(to: restored) {
            if let helper, helper.status(timeout: 0.5).isReady {
                AppLog.info("SystemProxy", "通过免密授权服务恢复系统代理",
                            metadata: ["service": journal.service, "force": String(force)])
                try helper.restoreSystemProxy(service: journal.service, journalData: journalData, force: force)
            } else {
                AppLog.info("SystemProxy", "通过系统网络授权恢复系统代理",
                            metadata: ["service": journal.service, "force": String(force)])
                try transaction(journal.service) { try journal.restored($0, force: force) }
            }
        }
        try FileManager.default.removeItem(at: file)
    }
    static func checkOwnership() throws {
        guard pending else { return }
        let journal = try RelayJournal(data: Data(contentsOf: file))
        guard let prefs = SCPreferencesCreate(nil,"Puar" as CFString,nil),
              let service = SCNetworkServiceCopy(prefs,journal.service as CFString),
              let proto = SCNetworkServiceCopyProtocol(service,kSCNetworkProtocolTypeProxies),
              journal.matches(SCNetworkProtocolGetConfiguration(proto) as? [String:Any] ?? [:],journal.owned),
              try primary() == journal.service else { throw RelayError("网络服务或系统代理已变化，已停止写入设置。") }
    }
    static func keepExternal() throws { if pending { try FileManager.default.removeItem(at: file) } }
    static func invalidateCachedAuthorization() { NetworkAuthorizationCache.shared.invalidate() }
}

struct RelaySystemSettings {
    var pending: () -> Bool
    var enable: (Int) throws -> Void
    var restore: (Bool) throws -> Void
    var checkOwnership: () throws -> Void
    var keepExternal: () throws -> Void
    var authorizeTun: RelayCoreSession.Authorization
    var helperClient: RelayHelperClient?

    /// 生产环境默认配置：启用特权免密助手，未安装时自动回退系统授权。
    init() {
        self.pending = { SystemRelay.pending }
        self.enable = { try SystemRelay.enable(port: $0, service: SystemRelay.primary(), helper: .shared) }
        self.restore = { try SystemRelay.restore(force: $0, helper: .shared) }
        self.checkOwnership = SystemRelay.checkOwnership
        self.keepExternal = SystemRelay.keepExternal
        self.authorizeTun = RelayCoreSession.authorization
        self.helperClient = .shared
    }

    /// 供测试注入隔离桩的构造器，默认不连接宿主机上的特权助手。
    init(pending: @escaping () -> Bool,
         enable: @escaping (Int) throws -> Void = { try SystemRelay.enable(port: $0, service: SystemRelay.primary(), helper: nil) },
         restore: @escaping (Bool) throws -> Void = { try SystemRelay.restore(force: $0, helper: nil) },
         checkOwnership: @escaping () throws -> Void = SystemRelay.checkOwnership,
         keepExternal: @escaping () throws -> Void = SystemRelay.keepExternal,
         authorizeTun: @escaping RelayCoreSession.Authorization = RelayCoreSession.authorization,
         helperClient: RelayHelperClient? = nil) {
        self.pending = pending
        self.enable = enable
        self.restore = restore
        self.checkOwnership = checkOwnership
        self.keepExternal = keepExternal
        self.authorizeTun = authorizeTun
        self.helperClient = helperClient
    }
}
