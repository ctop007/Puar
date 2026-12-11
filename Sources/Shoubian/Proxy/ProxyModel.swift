import Foundation
import CryptoKit
import Security

struct RelayError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
enum RelayRoute: String, CaseIterable, Codable { case rule = "规则", global = "全局", direct = "直连"
    var coreValue: String { switch self { case .rule: return "rule"; case .global: return "global"; case .direct: return "direct" } }
}
enum RelayAccess: String, CaseIterable, Codable { case local = "仅本地端口", system = "系统代理", tun = "虚拟网卡" }
struct RelayNode: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let kind: String
    var region: String?
    let config: Data
    var coreName: String { "n-" + id }

    func matchesName(_ expression: NSRegularExpression) -> Bool {
        expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }
}
struct RelaySource: Identifiable, Codable {
    let id: UUID
    var address: URL?
    var name: String
    var nodes: [RelayNode]
    var rules: [String]
    var originalRules: [String]?
    var clientOptions: [String]?
    var ipv6: Bool?
    var unifiedDelay: Bool?
    var updated: Date
}
struct RelayNodeGroup: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var nodeIDs: [String]
    var followedSource: UUID?
    var matchPattern: String?
    /// 当前组内用户手动选定的首选节点 ID；为空时默认使用队列首位节点。
    var preferredNodeID: String? = nil

    static func validatePattern(_ pattern: String) throws -> NSRegularExpression {
        guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RelayError("请输入用于匹配节点名称的正则表达式。")
        }
        do { return try NSRegularExpression(pattern: pattern, options: .caseInsensitive) }
        catch { throw RelayError("正则表达式无效，请检查括号、方括号和转义符。") }
    }

    func matchedNodeIDs(in nodes: [RelayNode]) throws -> [String] {
        guard let matchPattern else {
            var valid = Set(nodes.map(\.id))
            return nodeIDs.filter { valid.remove($0) != nil }
        }
        let expression = try Self.validatePattern(matchPattern)
        let matches = nodes.filter { $0.matchesName(expression) }.map(\.id)
        // 先保留仍命中的原优先级，再按订阅顺序补入新节点。
        var remaining = Set(matches)
        let retained = nodeIDs.filter { remaining.remove($0) != nil }
        return retained + matches.filter { remaining.remove($0) != nil }
    }
}

enum RelayPriorityMove {
    case up, down

    func apply(to ids: [String], selected: Set<String>) -> [String] {
        var result = ids
        let offset = self == .up ? -1 : 1
        let positions = self == .up ? stride(from: 1, to: ids.count, by: 1) : stride(from: ids.count - 2, to: -1, by: -1)
        for i in positions where selected.contains(result[i]) && !selected.contains(result[i + offset]) {
            result.swapAt(i, i + offset)
        }
        return result
    }
}

struct RelayLibrary: Codable {
    var sources = [RelaySource]()
    var groups: [RelayNodeGroup]
    var selectedGroupID: UUID
    var rules = [RelayRule]()
    var appendedRules = [RelayRule]()
    var excludedRules = [String]()
    var presetActions = [String: RelayRuleAction]()
    var fallback: RelayRuleAction?
    var nodes: [RelayNode] { sources.flatMap(\.nodes) }
    var selectedGroup: RelayNodeGroup? { groups.first { $0.id == selectedGroupID } }
    var queue: [String] {
        get { selectedGroup?.nodeIDs ?? [] }
        set {
            if let i = groups.firstIndex(where: { $0.id == selectedGroupID }), groups[i].nodeIDs != newValue {
                if groups[i].matchPattern != nil {
                    guard newValue.count == groups[i].nodeIDs.count, Set(newValue) == Set(groups[i].nodeIDs) else { return }
                }
                groups[i].nodeIDs = newValue
                groups[i].followedSource = nil
                if let preferred = groups[i].preferredNodeID, !newValue.contains(preferred) {
                    groups[i].preferredNodeID = nil
                }
            }
        }
    }

    /// 当前节点组的首选出口节点；若用户曾手动切换则优先使用该节点，否则取队列第 1 项。
    var preferredNodeID: String? {
        get {
            guard let group = selectedGroup else { return nil }
            if let preferred = group.preferredNodeID, group.nodeIDs.contains(preferred) { return preferred }
            return group.nodeIDs.first
        }
        set {
            guard let i = groups.firstIndex(where: { $0.id == selectedGroupID }) else { return }
            if let value = newValue, groups[i].nodeIDs.contains(value) {
                groups[i].preferredNodeID = value
            } else {
                groups[i].preferredNodeID = nil
            }
        }
    }

    var networkSettings: (ipv6: Bool, unifiedDelay: Bool) {
        let anchorID = preferredNodeID ?? queue.first
        let source = anchorID.flatMap { id in sources.first { $0.nodes.contains { $0.id == id } } }
        return (source?.ipv6 ?? true, source?.unifiedDelay ?? true)
    }

    init() {
        let group = RelayNodeGroup(id: UUID(), name: "默认节点组", nodeIDs: [])
        groups = [group]
        selectedGroupID = group.id
    }

    private enum CodingKeys: String, CodingKey {
        case version, sources, queue, groups, selectedGroupID, rules, appendedRules, excludedRules, presetActions, fallback
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decode([RelaySource].self, forKey: .sources)
        if let saved = try c.decodeIfPresent([RelayNodeGroup].self, forKey: .groups), let first = saved.first {
            groups = saved
            let selected = try c.decodeIfPresent(UUID.self, forKey: .selectedGroupID)
            selectedGroupID = saved.first { $0.id == selected }?.id ?? first.id
        } else { queue = try c.decode([String].self, forKey: .queue) }
        rules = try c.decodeIfPresent([RelayRule].self, forKey: .rules) ?? []
        appendedRules = try c.decodeIfPresent([RelayRule].self, forKey: .appendedRules) ?? []
        excludedRules = try c.decodeIfPresent([String].self, forKey: .excludedRules) ?? []
        presetActions = try c.decodeIfPresent([String: RelayRuleAction].self, forKey: .presetActions) ?? [:]
        fallback = try c.decodeIfPresent(RelayRuleAction.self, forKey: .fallback)
        syncGroupNodes()
        // 仅迁移旧版自动生成且未调整的默认队列。后续加载尊重用户保存的组成员。
        if !c.contains(.version), groups[0].matchPattern == nil, groups[0].name == "默认节点组", let first = sources.first,
           !first.nodes.isEmpty, groups[0].nodeIDs == first.nodes.map(\.id) {
            groups[0].followedSource = first.id
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(2, forKey: .version)
        try c.encode(sources, forKey: .sources)
        try c.encode(queue, forKey: .queue)
        try c.encode(groups, forKey: .groups)
        try c.encode(selectedGroupID, forKey: .selectedGroupID)
        try c.encode(rules, forKey: .rules)
        if !appendedRules.isEmpty { try c.encode(appendedRules, forKey: .appendedRules) }
        if !excludedRules.isEmpty { try c.encode(excludedRules, forKey: .excludedRules) }
        try c.encode(presetActions, forKey: .presetActions)
        try c.encodeIfPresent(fallback, forKey: .fallback)
    }

    mutating func syncGroupNodes() {
        let nodes = self.nodes
        let valid = Set(nodes.map(\.id))
        for i in groups.indices {
            if groups[i].matchPattern != nil, let matched = try? groups[i].matchedNodeIDs(in: nodes) {
                groups[i].nodeIDs = matched
                groups[i].followedSource = nil
            } else {
                groups[i].nodeIDs.removeAll { !valid.contains($0) }
            }
            if let preferred = groups[i].preferredNodeID, !groups[i].nodeIDs.contains(preferred) {
                groups[i].preferredNodeID = nil
            }
        }
    }

    mutating func replace(_ source: RelaySource) {
        if let i = sources.firstIndex(where: { $0.id == source.id }) {
            let previous = Set(sources[i].nodes.map(\.id))
            let additions = source.nodes.map(\.id).filter { !previous.contains($0) }
            sources[i] = source
            for index in groups.indices where groups[index].matchPattern == nil && groups[index].followedSource == source.id {
                groups[index].nodeIDs.append(contentsOf: additions)
            }
        } else {
            sources.append(source)
            if sources.count == 1, let i = groups.firstIndex(where: { $0.id == selectedGroupID }), groups[i].matchPattern == nil {
                groups[i].nodeIDs = source.nodes.map(\.id)
                groups[i].followedSource = source.id
            }
        }
        syncGroupNodes()
    }
}

enum RelayImport {
    static let limit = 2 * 1024 * 1024
    static func remote(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else {
            throw RelayError("请输入服务方的 HTTPS 订阅地址。")
        }
        return url
    }
    static func parse(_ data: Data, source: UUID, address: URL?, name: String) throws -> RelaySource {
        guard data.count <= limit else { throw RelayError("订阅超过 2 MiB。") }
        let json: Data
        var clientOptions: [String]?
        if let links = try RelayShareLinks.nodes(in: data) {
            clientOptions = links.clientOptions.sorted()
            json = try JSONSerialization.data(withJSONObject: ["proxies": links.rows])
        } else { json = try configurationJSON(data) }
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let rows = object["proxies"] as? [[String: Any]], !rows.isEmpty, rows.count <= 512 else {
            throw RelayError("需要含 proxies 的 Mihomo YAML 或 JSON 配置（1 至 512 个节点）。")
        }
        let kinds = ["http","socks5","ss","trojan","vmess","vless","hysteria2"]
        let keys = ["tcp-fast-open","tfo","mptcp","tls-fingerprint","authenticated-length","xudp","global-padding","type","server","port","username","password","cipher","uuid","alterId","tls","servername","sni","udp","network","skip-cert-verify","flow","client-fingerprint","packet-encoding"]
        var names = Set<String>()
        let nodes = try rows.enumerated().map { index, row -> RelayNode in
            guard let rawName = row["name"] as? String, !rawName.isEmpty,
                  let kind = row["type"] as? String, kinds.contains(kind),
                  let server = row["server"] as? String, !server.isEmpty,
                  let port = (row["port"] as? Int) ?? (row["port"] as? String).flatMap(Int.init), (1...65535).contains(port) else {
                throw RelayError("第 \(index + 1) 个节点的名称、协议、主机或端口无效。")
            }
            // 订阅中偶发重名节点时自动追加序号去重，避免整份订阅无法导入。
            var name = rawName
            if !names.insert(name).inserted {
                var suffix = 2
                while !names.insert("\(rawName) (\(suffix))").inserted { suffix += 1 }
                name = "\(rawName) (\(suffix))"
            }
            let nodeKeys = kind == "hysteria2" ? keys + ["ports","obfs","obfs-password","fingerprint"] : keys
            var safe = row.filter { nodeKeys.contains($0.key) && ($0.value is String || $0.value is NSNumber) }
            safe["port"] = port
            if let options = row["ws-opts"] as? [String: Any] {
                var ws = [String:Any]()
                ws["path"] = options["path"] as? String
                ws["headers"] = options["headers"] as? [String:String]
                safe["ws-opts"] = ws
            }
            if let options = row["grpc-opts"] as? [String: String] { safe["grpc-opts"] = options.filter { $0.key == "grpc-service-name" } }
            if let options = row["reality-opts"] as? [String:String] { safe["reality-opts"] = options.filter { ["public-key","short-id"].contains($0.key) } }
            // 遇到不兼容的传输设置直接拒绝，以免改变认证或路由行为。
            if let alpn = row["alpn"] as? [String] { safe["alpn"] = alpn }
            if ["ss","trojan","hysteria2"].contains(kind), (row["password"] as? String)?.isEmpty != false { throw RelayError("第 \(index + 1) 个节点缺少认证参数。") }
            if kind == "ss", (row["cipher"] as? String)?.isEmpty != false { throw RelayError("第 \(index + 1) 个节点缺少加密方式。") }
            if ["vmess","vless"].contains(kind), UUID(uuidString:row["uuid"] as? String ?? "") == nil { throw RelayError("第 \(index + 1) 个节点缺少有效的 UUID。") }
            let supported = Set(nodeKeys + ["name","region","country","alpn","ws-opts","grpc-opts","reality-opts"])
            guard Set(row.keys).isSubset(of: supported) else { throw RelayError("第 \(index + 1) 个节点含当前版本未支持的参数。") }
            let hash = SHA256.hash(data: Data((source.uuidString + "/" + name).utf8)).prefix(16)
            return RelayNode(id: hash.map { String(format: "%02x", $0) }.joined(), name: name, kind: kind, region: row["region"] as? String ?? row["country"] as? String,
                             config: try JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys]))
        }
        // 解析订阅中的策略组定义，避免把指向 DIRECT / REJECT 的自定义策略组错映射为代理。
        let groupActions = parseProxyGroupActions(object["proxy-groups"] as? [[String: Any]] ?? [])
        // 仅导入自包含规则，启动配置中排除外部规则源和脚本。
        var rules = [String]()
        var originalRules = [String]()
        for rule in (object["rules"] as? [String] ?? []) {
            guard let entry = try? RelayRuleText(rule) else { continue }
            originalRules.append(rule.trimmingCharacters(in: .whitespaces))
            let action = resolveImportedRuleAction(target: entry.target, groupActions: groupActions)
            rules.append(entry.wire(action: action))
        }
        return RelaySource(id: source, address: address, name: name, nodes: nodes, rules: rules,
                           originalRules: originalRules == rules ? nil : originalRules,
                           clientOptions: clientOptions, ipv6: object["ipv6"] as? Bool,
                           unifiedDelay: object["unified-delay"] as? Bool, updated: Date())
    }

    /// 根据订阅内 proxy-groups 的默认出口推断各策略组的实际行为（直连、拦截或代理）。
    private static func parseProxyGroupActions(_ groups: [[String: Any]]) -> [String: RelayRuleAction] {
        var resolved = [String: RelayRuleAction]()
        for group in groups {
            guard let name = group["name"] as? String, !name.isEmpty,
                  let proxies = group["proxies"] as? [String], let first = proxies.first else { continue }
            if let action = RelayRuleAction(wire: first) {
                resolved[name] = action
            }
        }
        return resolved
    }

    /// 将订阅规则中的目标策略名称映射为本机核心出口动作。
    private static func resolveImportedRuleAction(target: String, groupActions: [String: RelayRuleAction]) -> RelayRuleAction {
        if let exact = RelayRuleAction(wire: target) { return exact }
        if let mapped = groupActions[target] { return mapped }
        let lower = target.trimmingCharacters(in: .whitespaces).lowercased()
        if lower.contains("直连") || lower.contains("domestic") || lower == "direct" { return .direct }
        if lower.contains("拦截") || lower.contains("广告") || lower.contains("adblock") { return .reject }
        return .proxy
    }

    static func configurationJSON(_ data: Data) throws -> Data {
        if (try? JSONSerialization.jsonObject(with: data)) != nil { return data }
        // 固定脚本从标准输入读取数据，Psych.safe_load 禁止构造自定义对象和使用别名。
        let ruby = Process()
        ruby.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        ruby.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        ruby.arguments = ["--disable-gems","-rpsych","-rjson","-e", """
        begin
          print JSON.generate(Psych.safe_load(STDIN.read))
        rescue Psych::SyntaxError => e
          STDERR.print(e.line.to_i)
          exit 2
        rescue StandardError
          exit 3
        end
        """]
        let input = Pipe(), output = Pipe(), error = Pipe()
        ruby.standardInput = input; ruby.standardOutput = output; ruby.standardError = error
        try ruby.run()
        DispatchQueue.global().async {
            try? input.fileHandleForWriting.write(contentsOf: data)
            try? input.fileHandleForWriting.close()
        }
        let json = output.fileHandleForReading.readDataToEndOfFile()
        ruby.waitUntilExit()
        guard ruby.terminationStatus == 0 else {
            let line = Int(String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            throw RelayError(line.map { "第 \($0) 行格式有误。" } ?? "无法解析 YAML，请检查缩进、别名和数据类型。")
        }
        return json
    }
}

enum RelayFiles {
    static var root: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Shoubian/Proxy") }
    private static let libraryFileName = "library.sealed"
    private static let localKeyFileName = ".library-key"

    static func privateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    static func store(_ data: Data, at url: URL) throws {
        try privateDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func readKeychainKey() -> (key: SymmetricKey?, status: OSStatus) {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.tiwei.puar.proxy",
            kSecAttrAccount as String: "library-key"
        ]
        var query = identity
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecSuccess, let bytes = value as? Data, bytes.count == 32 {
            return (SymmetricKey(data: bytes), status)
        }
        return (nil, status)
    }

    private static func readLocalKey(in directory: URL) -> SymmetricKey? {
        let keyURL = directory.appendingPathComponent(localKeyFileName)
        guard let bytes = try? Data(contentsOf: keyURL), bytes.count == 32 else { return nil }
        return SymmetricKey(data: bytes)
    }

    private static func writeLocalKey(_ key: SymmetricKey, in directory: URL) throws {
        let bytes = key.withUnsafeBytes { Data($0) }
        try store(bytes, at: directory.appendingPathComponent(localKeyFileName))
    }

    /// 优先使用目录内受限权限密钥文件（0600），避免应用重新签名安装后触发钥匙串 ACL 锁死。
    private static func resolveKeyForSave(in directory: URL) throws -> SymmetricKey {
        if let existing = readLocalKey(in: directory) { return existing }
        if directory.standardizedFileURL == root.standardizedFileURL,
           let legacy = readKeychainKey().key {
            try? writeLocalKey(legacy, in: directory)
            return legacy
        }
        let fresh = SymmetricKey(size: .bits256)
        try writeLocalKey(fresh, in: directory)
        return fresh
    }

    static func read() throws -> RelayLibrary { try read(from: root) }

    static func read(from directory: URL) throws -> RelayLibrary {
        let url = directory.appendingPathComponent(libraryFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return RelayLibrary() }
        let sealedData = try Data(contentsOf: url)
        let box = try AES.GCM.SealedBox(combined: sealedData)
        if let localKey = readLocalKey(in: directory),
           let clear = try? AES.GCM.open(box, using: localKey) {
            return try JSONDecoder().decode(RelayLibrary.self, from: clear)
        }
        // 兼容旧版本仅存于钥匙串的加密密钥；读取成功后同步到本地私有密钥文件，后续重装不再失效。
        if directory.standardizedFileURL == root.standardizedFileURL {
            let legacy = readKeychainKey()
            if let legacyKey = legacy.key, let clear = try? AES.GCM.open(box, using: legacyKey) {
                try? writeLocalKey(legacyKey, in: directory)
                return try JSONDecoder().decode(RelayLibrary.self, from: clear)
            }
            if legacy.status != errSecItemNotFound && legacy.status != errSecSuccess {
                throw RelayError("无法取得钥匙串密钥（错误码 \(legacy.status)），通常是重新安装或签名变更导致无权访问旧密钥。")
            }
        }
        throw RelayError("无法解密本地订阅库，密钥缺失或文件已损坏。")
    }

    static func save(_ library: RelayLibrary) throws { try save(library, to: root) }

    static func save(_ library: RelayLibrary, to directory: URL) throws {
        let data = try JSONEncoder().encode(library)
        let key = try resolveKeyForSave(in: directory)
        let sealed = try AES.GCM.seal(data, using: key)
        guard let bytes = sealed.combined else { throw RelayError("无法加密订阅文件。") }
        try store(bytes, at: directory.appendingPathComponent(libraryFileName))
    }

    /// 备份无法解密的旧订阅库文件并清理本地密钥，确保原文件不丢失且新订阅可立即正常导入。
    @discardableResult
    static func backupAndReset(in directory: URL = root) throws -> URL? {
        let fm = FileManager.default
        let sealedURL = directory.appendingPathComponent(libraryFileName)
        let keyURL = directory.appendingPathComponent(localKeyFileName)
        var backupURL: URL?
        if fm.fileExists(atPath: sealedURL.path) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            var candidate = directory.appendingPathComponent("\(libraryFileName).backup-\(stamp)")
            if fm.fileExists(atPath: candidate.path) {
                candidate = directory.appendingPathComponent("\(libraryFileName).backup-\(stamp)-\(UUID().uuidString.prefix(6))")
            }
            try fm.moveItem(at: sealedURL, to: candidate)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
            backupURL = candidate
        }
        if fm.fileExists(atPath: keyURL.path) {
            try? fm.removeItem(at: keyURL)
        }
        return backupURL
    }
}
