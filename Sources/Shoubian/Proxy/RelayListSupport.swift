import Foundation

/// 只搜索界面展示的文字，不把地址、密钥或节点配置加入搜索范围。
struct RelaySearch {
    private let terms: [String]
    var isEmpty: Bool { terms.isEmpty }

    init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func matches(_ text: String) -> Bool {
        terms.allSatisfy { text.localizedStandardContains($0) }
    }

    func matches(_ node: RelayNode, source: String = "") -> Bool {
        terms.allSatisfy { term in
            node.name.localizedStandardContains(term) || node.kind.localizedStandardContains(term)
                || node.region?.localizedStandardContains(term) == true || source.localizedStandardContains(term)
        }
    }

    func matches(_ rule: RelayRule) -> Bool {
        isEmpty || matches(rule.wire + " " + rule.kind.title + " " + rule.action.rawValue)
    }

    func matches(_ connection: RelayRequestRecord) -> Bool {
        isEmpty || matches([connection.target, connection.ruleSummary, connection.outbound?.rawValue ?? "",
                            connection.open ? "进行中" : "已结束"].joined(separator: " "))
    }
}

/// 筛选时只调整可见节点占据的位置，保持隐藏节点的相对顺序。移出节点时按标识删除。
struct RelayQueueOrder {
    let queue: [String]
    let visible: [String]

    func replacingVisible(with edited: [String]) -> [String] {
        let displayed = Set(visible)
        let kept = Set(edited)
        guard kept.count == edited.count, kept.isSubset(of: displayed),
              queue.filter(displayed.contains) == visible else { return queue }
        var next = edited.makeIterator()
        return queue.compactMap { id in
            guard displayed.contains(id) else { return id }
            return kept.contains(id) ? next.next() : nil
        }
    }
}

/// 在多次搜索之间保留勾选，批量加入时按原订阅顺序排列。
struct RelayNodeSelection {
    var selected = Set<String>()

    mutating func toggle(_ id: String) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    mutating func toggleAll(_ visible: [String]) {
        if selected.isSuperset(of: visible) { selected.subtract(visible) }
        else { selected.formUnion(visible) }
    }

    func ordered(in nodes: [RelayNode]) -> [String] {
        nodes.compactMap { selected.contains($0.id) ? $0.id : nil }
    }
}

/// 节点标识可跨订阅刷新保持稳定，预览只展示变更类型，避免把连接参数带到界面上。
struct RelaySubscriptionChanges {
    let added: Set<String>
    let changed: Set<String>
    let removed: [RelayNode]
    let removedIDs: Set<String>
    var isEmpty: Bool { added.isEmpty && changed.isEmpty && removed.isEmpty }

    init(previous: [RelayNode], next: [RelayNode]) {
        let known = Dictionary(previous.map { ($0.id, $0.config) }, uniquingKeysWith: { first, _ in first })
        let current = Set(next.map(\.id))
        added = current.subtracting(known.keys)
        changed = Set(next.compactMap { node in
            guard let config = known[node.id], config != node.config else { return nil }
            return node.id
        })
        removed = previous.filter { !current.contains($0.id) }
        removedIDs = Set(removed.map(\.id))
    }
}

enum RelayLogFilter {
    private static let issueKeywords = [
        "失败", "超时", "错误", "不可用", "待恢复", "退出", "异常", "无法", "未能",
        "未响应", "失去响应", "无效", "待核对", "已变更", "拒绝", "缺少", "未支持", "不支持",
        "未返回", "超过 2 MiB", "订阅服务返回 HTTP", "格式有误", "未保存"
    ]

    static func filter(_ entries: [String], search: RelaySearch, issuesOnly: Bool) -> [String] {
        guard issuesOnly || !search.isEmpty else { return entries }
        return entries.filter { entry in
            search.matches(entry) && (!issuesOnly || issueKeywords.contains(where: entry.contains))
        }
    }
}

/// 最终规则表按原顺序编号。中英文都可查找，保留原始行供复制和排查。
struct RelayEffectiveRule: Identifiable {
    let id: Int
    let wire: String
    let searchable: String

    init(index: Int, wire: String) {
        id = index + 1
        self.wire = wire
        let parts = wire.split(separator: ",")
        let kind = parts.first.flatMap { RelayRuleKind(rawValue: String($0)) }?.title ?? "兜底"
        let target = parts.last == "no-resolve" ? parts.dropLast().last : parts.last
        let action = target.flatMap { RelayRuleAction(wire: String($0)) }?.rawValue ?? ""
        searchable = [wire, kind, action].joined(separator: " ")
    }
}
