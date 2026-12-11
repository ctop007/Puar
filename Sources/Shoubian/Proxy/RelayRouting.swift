import Foundation
import Darwin

struct RelayHealth {
    private(set) var frozenUntil = [String: Date]()

    func probeOrder(queue: [String], preferred: String? = nil, current: String?, returnToPreferred: Bool, now: Date) -> [String] {
        var candidates = queue.filter { (frozenUntil[$0] ?? .distantPast) <= now }
        if let preferred, let index = candidates.firstIndex(of: preferred), index != 0 {
            candidates.remove(at: index)
            candidates.insert(preferred, at: 0)
        }
        if !returnToPreferred, let current, let index = candidates.firstIndex(of: current) {
            candidates.remove(at: index)
            candidates.insert(current, at: 0)
        }
        return candidates
    }

    mutating func record(_ delays: [String: Int], now: Date, freezeSeconds: Int) {
        for (id, delay) in delays {
            frozenUntil[id] = delay < 0 ? now.addingTimeInterval(Double(freezeSeconds)) : nil
        }
    }

    mutating func unfreeze(_ id: String) { frozenUntil[id] = nil }

    mutating func retain(_ ids: Set<String>) { frozenUntil = frozenUntil.filter { ids.contains($0.key) } }
}

enum RelayRuleAction: String, Codable, CaseIterable {
    case direct = "直连", proxy = "代理", reject = "拦截"

    init?(wire: String) {
        switch wire.trimmingCharacters(in: .whitespaces).uppercased() {
        case "DIRECT": self = .direct
        case "SHOUBIAN", "PROXY": self = .proxy
        case "REJECT", "REJECT-DROP": self = .reject
        default: return nil
        }
    }

    var wire: String {
        switch self {
        case .direct: "DIRECT"
        case .proxy: "SHOUBIAN"
        case .reject: "REJECT"
        }
    }
}

enum RelayRuleKind: String, CaseIterable, Codable {
    case domain = "DOMAIN", suffix = "DOMAIN-SUFFIX", keyword = "DOMAIN-KEYWORD", regex = "DOMAIN-REGEX"
    case ipv4 = "IP-CIDR", ipv6 = "IP-CIDR6"

    var isIP: Bool { self == .ipv4 || self == .ipv6 }

    var title: String {
        switch self {
        case .domain: "完整域名"
        case .suffix: "域名后缀"
        case .keyword: "域名关键词"
        case .regex: "域名正则"
        case .ipv4: "IPv4 网段"
        case .ipv6: "IPv6 网段"
        }
    }
}

struct RelayRule: Identifiable, Equatable, Codable {
    let id: UUID
    let kind: RelayRuleKind
    let value: String
    let action: RelayRuleAction
    let noResolve: Bool

    init(kind: RelayRuleKind, value: String, action: RelayRuleAction, noResolve: Bool? = nil, id: UUID = UUID()) throws {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\0"), text.rangeOfCharacter(from: .newlines) == nil else {
            throw RelayError("请填写有效的匹配内容。")
        }
        guard kind.isIP || noResolve != true else { throw RelayError("只有 IP 网段可以使用 no-resolve。") }
        if kind == .regex {
            // Mihomo 会去掉逗号两侧的空格，再把正则参数拼回去。
            text = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ",")
            guard (try? NSRegularExpression(pattern: text)) != nil else { throw RelayError("域名正则表达式无效。") }
        } else {
            text = text.lowercased()
            guard text.utf8.count <= 253 else { throw RelayError("请填写有效的匹配内容。") }
        }
        if kind.isIP {
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            let isV4 = kind == .ipv4
            let bits = isV4 ? 32 : 128
            let prefix = parts.count == 2 ? Int(parts[1]) : bits
            var storage = in6_addr()
            guard parts.count <= 2, let prefix, (0...bits).contains(prefix),
                  inet_pton(isV4 ? AF_INET : AF_INET6, String(parts[0]), &storage) == 1 else {
                throw RelayError("请输入有效的 IP 地址或 CIDR 网段。")
            }
            text = String(parts[0]) + "/" + String(prefix)
        } else if kind != .regex {
            if text.last == "." { text.removeLast() }
            let labels = text.split(separator: ".", omittingEmptySubsequences: false)
            guard !text.isEmpty, text.utf8.allSatisfy({ byte in
                (97...122).contains(byte) || (48...57).contains(byte) || [45, 46, 95].contains(byte)
            }), labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }) else {
                throw RelayError("请输入域名或关键词，例如 example.com。")
            }
        }
        self.id = id; self.kind = kind; self.value = text; self.action = action
        self.noResolve = noResolve ?? kind.isIP
    }

    private enum CodingKeys: String, CodingKey { case id, kind, value, action, noResolve }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(RelayRuleKind.self, forKey: .kind)
        value = try c.decode(String.self, forKey: .value)
        action = try c.decode(RelayRuleAction.self, forKey: .action)
        let saved = try c.decodeIfPresent(Bool.self, forKey: .noResolve)
        noResolve = kind.isIP && (saved ?? true)
    }

    var wire: String { "\(kind.rawValue),\(value),\(action.wire)" + (noResolve ? ",no-resolve" : "") }

    static func forConnection(_ target: String, action: RelayRuleAction) throws -> Self {
        var addr = in6_addr()
        let kind: RelayRuleKind
        if inet_pton(AF_INET, target, &addr) == 1 { kind = .ipv4 }
        else if inet_pton(AF_INET6, target, &addr) == 1 { kind = .ipv6 }
        else { kind = .domain }
        return try RelayRule(kind: kind, value: target, action: action)
    }
}

struct RelayRuleText {
    let kind: RelayRuleKind?
    let value: String
    let target: String
    let noResolve: Bool

    init(_ line: String) throws {
        let invalid = RelayError("规则格式有误，请检查匹配值和策略。")
        guard !line.contains("\0"), line.rangeOfCharacter(from: .newlines) == nil else { throw invalid }
        let parts = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let type = parts[0].uppercased()
        if type == "MATCH" {
            guard parts.count == 2, !parts[1].isEmpty else { throw invalid }
            kind = nil; value = ""; target = parts[1]; noResolve = false
            return
        }
        guard let kind = RelayRuleKind(rawValue: type) else { throw RelayError("不支持规则类型「\(type)」。") }
        guard parts.count >= 3 else { throw invalid }
        if kind == .regex {
            value = parts.dropFirst().dropLast().joined(separator: ",")
            target = parts[parts.count - 1]
            noResolve = false
        } else {
            guard parts.count == 3 || (parts.count == 4 && parts[3] == "no-resolve") else { throw invalid }
            value = parts[1]; target = parts[2]; noResolve = parts.count == 4
        }
        guard !value.isEmpty, !target.isEmpty else { throw invalid }
        self.kind = kind
    }

    func wire(action: RelayRuleAction) -> String {
        guard let kind else { return "MATCH," + action.wire }
        return "\(kind.rawValue),\(value),\(action.wire)" + (noResolve ? ",no-resolve" : "")
    }
}

struct RelayTraffic: Equatable {
    var uploadRate: Double = 0
    var downloadRate: Double = 0
    var uploadTotal: Int64 = 0
    var downloadTotal: Int64 = 0
    var available = false
    private var sampleTime: TimeInterval?

    mutating func record(upload: Int64, download: Int64, time: TimeInterval) {
        let elapsed = time - (sampleTime ?? time)
        if available && elapsed > 0 {
            uploadRate = Double(max(0, upload - uploadTotal)) / elapsed
            downloadRate = Double(max(0, download - downloadTotal)) / elapsed
        } else { uploadRate = 0; downloadRate = 0 }
        uploadTotal = upload; downloadTotal = download; available = true; sampleTime = time
    }

    mutating func unavailable() { available = false; uploadRate = 0; downloadRate = 0 }
}

struct RelayRequestRecord: Identifiable, Equatable {
    let id: String
    let target: String
    let started: String
    let rule: String
    let rulePayload: String
    let outbound: RelayRuleAction?
    var open: Bool

    /// 供界面展示的命中规则描述（包含具体匹配值）。
    var ruleSummary: String {
        guard !rulePayload.isEmpty else { return rule }
        return "\(rule)(\(rulePayload))"
    }

    init?(_ raw: [String: Any]) {
        guard let id = raw["id"] as? String, let meta = raw["metadata"] as? [String: Any] else { return nil }
        let host = meta["host"] as? String ?? ""
        let target = host.isEmpty ? meta["destinationIP"] as? String ?? "" : host
        guard !target.isEmpty else { return nil }
        self.id = id; self.target = target; self.started = raw["start"] as? String ?? ""
        rule = raw["rule"] as? String ?? ""
        rulePayload = raw["rulePayload"] as? String ?? ""
        outbound = Self.resolveOutbound(chains: raw["chains"] as? [String] ?? [])
        open = true
    }

    /// 根据 Mihomo 连接链识别实际出口策略（直连、代理或拦截）。
    static func resolveOutbound(chains: [String]) -> RelayRuleAction? {
        for item in chains {
            let upper = item.trimmingCharacters(in: .whitespaces).uppercased()
            if upper == "DIRECT" { return .direct }
            if upper == "REJECT" || upper == "REJECT-DROP" { return .reject }
        }
        if !chains.isEmpty { return .proxy }
        return nil
    }
}
