import Foundation

/// 只索引产品命令，不读剪贴板正文、笔记、订阅或账户信息。
struct CommandSearch {
    private let terms: [String]
    private let phrase: String
    private let shortcutQuery: Binding?
    var isEmpty: Bool { terms.isEmpty }

    init(_ input: String) {
        let normalized = Self.fold(input)
        terms = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        phrase = terms.joined(separator: " ")
        shortcutQuery = Binding(normalized, typed: true)
    }

    // 同一组合的修饰键可以换顺序，主键和修饰键集合都必须匹配，避免把 ⌘1 误当作 ⌘F1。
    private struct Binding {
        static let aliases = ["cmd": "⌘", "command": "⌘", "ctrl": "⌃", "control": "⌃",
                              "alt": "⌥", "option": "⌥", "shift": "⇧", "space": "空格",
                              "return": "↩", "enter": "↩", "tab": "⇥", "delete": "⌫",
                              "left": "←", "right": "→", "up": "↑", "down": "↓"]
        let modifiers: Set<Character>
        let key: String

        init?(_ value: String, typed: Bool = false) {
            let text = typed
                ? value.split { $0.isWhitespace || $0 == "+" }.map { Self.aliases[String($0)] ?? String($0) }.joined()
                : value
            let symbols = text.filter { "⌘⌃⌥⇧".contains($0) }
            guard !symbols.isEmpty else { return nil }
            modifiers = Set(symbols)
            key = text.filter { !symbols.contains($0) }
        }

        func matches(_ binding: Self) -> Bool {
            if key.isEmpty { return modifiers.isSubset(of: binding.modifiers) }
            return key == binding.key && modifiers == binding.modifiers
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "zh_CN"))
    }

    struct Entry {
        let title: String
        let keywords: String
        let spelling: String
        let initials: String

        init(title: String, keywords: String) {
            self.title = CommandSearch.fold(title)
            self.keywords = CommandSearch.fold(keywords)
            let latin = title.applyingTransform(.mandarinToLatin, reverse: false) ?? title
            let syllables = CommandSearch.fold(latin).split(whereSeparator: \.isWhitespace)
            spelling = syllables.joined()
            initials = String(syllables.compactMap(\.first))
        }
    }

    /// 返回值越小越靠前。同分时保留面板的原始顺序，保证回车目标稳定。
    func rank(_ entry: Entry, shortcut: String? = nil) -> Int? {
        guard !isEmpty else { return 0 }
        if entry.title == phrase { return 0 }
        if let shortcutQuery, let shortcut, let binding = Binding(Self.fold(shortcut)),
           shortcutQuery.matches(binding) {
            return shortcutQuery.key.isEmpty ? 1 : 0
        }
        if entry.title.hasPrefix(phrase) || (phrase.count >= 2 && entry.title.hasSuffix(phrase)) { return 1 }
        if terms.allSatisfy({ entry.title.contains($0) }) { return 2 }
        if phrase.count >= 2, entry.spelling == phrase || entry.initials == phrase { return 3 }
        if terms.allSatisfy({ entry.title.contains($0) || entry.keywords.contains($0) }) { return 4 }
        guard terms.allSatisfy({ term in
            entry.title.contains(term) || entry.keywords.contains(term) ||
                (term.count >= 2 && (entry.spelling.contains(term) || entry.initials.contains(term)))
        }) else { return nil }
        return 5
    }

    func ranked<T>(_ items: [T], score: (T) -> Int?) -> [T] {
        guard !isEmpty else { return items }
        return items.compactMap { item in score(item).map { (item, $0) } }
            .sorted { $0.1 < $1.1 }.map(\.0)
    }
}

/// 命令面板和菜单都可以直接打开二级页面，避免用户再切一次标签。
enum WorkspaceDestination: String, CaseIterable {
    case snippets = "常用片段", clipboardHistory = "剪贴板历史", phoneClipboard = "手机剪贴板"
    case notes = "笔记", todos = "待办", completed = "完成历史"
    case nodes = "代理节点", rules = "代理规则", sources = "代理订阅", logs = "代理日志"
    case projectBuildCaches = "项目构建缓存"

    var page: WorkspacePage {
        switch self {
        case .snippets, .clipboardHistory, .phoneClipboard: .clipboard
        case .notes, .todos, .completed: .organizer
        case .nodes, .rules, .sources, .logs: .proxy
        case .projectBuildCaches: .cleaner
        }
    }

    var symbol: String {
        switch self {
        case .snippets: "text.quote"
        case .clipboardHistory: "clock.arrow.circlepath"
        case .phoneClipboard: "iphone.radiowaves.left.and.right"
        case .notes: "note.text"
        case .todos: "checklist"
        case .completed: "checkmark.circle"
        case .nodes: "list.number"
        case .rules: "arrow.triangle.branch"
        case .sources: "tray.and.arrow.down"
        case .logs: "doc.text.magnifyingglass"
        case .projectBuildCaches: "hammer"
        }
    }

    var keywords: String {
        switch self {
        case .snippets: "片段库 常用语 模板 收藏 Clipy snippets"
        case .clipboardHistory: "历史记录 剪切板历史 clipboard history"
        case .phoneClipboard: "手机剪切板 跨端同步 安卓 iOS 悬浮窗"
        case .notes: "笔记本 markdown notes 图床"
        case .todos: "待办清单 任务清单 todo"
        case .completed: "已完成 历史待办"
        case .nodes: "节点队列 选节点 测速 排序 延迟"
        case .rules: "分流规则 直连 匹配 日志规则"
        case .sources: "导入订阅 更新订阅 订阅地址 subscription"
        case .logs: "网络日志 连接日志 日志排查"
        case .projectBuildCaches: "构建垃圾 编译缓存 flutter android ios web c++ cmake cargo gradle deriveddata node_modules"
        }
    }

    @MainActor func open(in app: AppDelegate) {
        guard let action = page.action, app.enabled(action), app.workspaceWindow?.attachedSheet == nil,
              app.navigate(to: page) else { return }
        switch self {
        case .snippets:
            app.clip.workspaceSection = .snippets
        case .clipboardHistory:
            app.clip.workspaceSection = .history
        case .phoneClipboard:
            app.clip.workspaceSection = .phone
        case .notes, .todos, .completed:
            _ = app.organizer.selectWorkspaceSection(rawValue)
        case .nodes: app.workspaceRelay.page = "节点队列"
        case .rules: app.workspaceRelay.page = "规则"
        case .sources: app.workspaceRelay.page = "订阅"
        case .logs: app.workspaceRelay.page = "日志"
        case .projectBuildCaches:
            app.cleaner.activeTab = .projectCaches
        }
    }
}
