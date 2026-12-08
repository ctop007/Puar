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
            }
        }
    }

    var networkSettings: (ipv6: Bool, unifiedDelay: Bool) {
        let source = queue.first.flatMap { id in sources.first { $0.nodes.contains { $0.id == id } } }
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
              let rows = object["proxies"] as? [[String: Any]], !rows.isEmpty, rows.count <= 256 else {
            throw RelayError("需要含 proxies 的 Mihomo YAML 或 JSON 配置（1 至 256 个节点）。")
        }
        let kinds = ["http","socks5","ss","trojan","vmess","vless","hysteria2"]
        let keys = ["tcp-fast-open","tfo","mptcp","tls-fingerprint","authenticated-length","xudp","global-padding","type","server","port","username","password","cipher","uuid","alterId","tls","servername","sni","udp","network","skip-cert-verify","flow","client-fingerprint","packet-encoding"]
        var names = Set<String>()
        let nodes = try rows.enumerated().map { index, row -> RelayNode in
            guard let name = row["name"] as? String, !name.isEmpty, names.insert(name).inserted,
                  let kind = row["type"] as? String, kinds.contains(kind),
                  let server = row["server"] as? String, !server.isEmpty,
                  let port = row["port"] as? Int, (1...65535).contains(port) else {
                throw RelayError("第 \(index + 1) 个节点的名称、协议、主机或端口无效，或存在重名。")
            }
            let nodeKeys = kind == "hysteria2" ? keys + ["ports","obfs","obfs-password","fingerprint"] : keys
            var safe = row.filter { nodeKeys.contains($0.key) && ($0.value is String || $0.value is NSNumber) }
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
        // 仅导入自包含规则，启动配置中排除外部规则源和脚本。
        var rules = [String]()
        var originalRules = [String]()
        for rule in (object["rules"] as? [String] ?? []) {
            guard let entry = try? RelayRuleText(rule) else { continue }
            originalRules.append(rule.trimmingCharacters(in: .whitespaces))
            rules.append(entry.wire(action: RelayRuleAction(wire: entry.target) ?? .proxy))
        }
        return RelaySource(id: source, address: address, name: name, nodes: nodes, rules: rules,
                           originalRules: originalRules == rules ? nil : originalRules,
                           clientOptions: clientOptions, ipv6: object["ipv6"] as? Bool,
                           unifiedDelay: object["unified-delay"] as? Bool, updated: Date())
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
    static func privateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    static func store(_ data: Data, at url: URL) throws {
        try privateDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private static func key(create: Bool) throws -> SymmetricKey {
        let identity: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"com.shoubian.toolbox.proxy",kSecAttrAccount as String:"library-key"]
        var query = identity
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecSuccess, let bytes = value as? Data { return SymmetricKey(data: bytes) }
        guard status == errSecItemNotFound, create else { throw RelayError("无法取得钥匙串密钥，已保留订阅文件。") }
        let key = SymmetricKey(size: .bits256)
        var add = identity
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw RelayError("无法保存订阅密钥到钥匙串。") }
        return key
    }
    static func read() throws -> RelayLibrary {
        let url = root.appendingPathComponent("library.sealed")
        guard FileManager.default.fileExists(atPath: url.path) else { return RelayLibrary() }
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: url)), using: key(create: false))
        return try JSONDecoder().decode(RelayLibrary.self, from: clear)
    }
    static func save(_ library: RelayLibrary) throws {
        let data = try JSONEncoder().encode(library)
        let sealed = try AES.GCM.seal(data, using: key(create: true))
        guard let bytes = sealed.combined else { throw RelayError("无法加密订阅文件。") }
        try store(bytes, at: root.appendingPathComponent("library.sealed"))
    }
}
