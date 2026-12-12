import AppKit

enum ClipPresentation: String, CaseIterable {
    case caret, shelf

    var title: String { self == .caret ? "跟随输入框" : "屏幕边缘" }
}

/// 快捷剪贴板“片段”页的分类筛选展示样式。
enum ClipSnippetFilterStyle: String, CaseIterable {
    case topTabs = "topTabs"
    case sideIcons = "sideIcons"

    var title: String {
        switch self {
        case .topTabs: "顶部标签"
        case .sideIcons: "侧边图标"
        }
    }
}

/// 为片段分组的侧边图标栏提供语义清晰的 SF Symbol 图标映射。
enum SnippetGroupIcon {
    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("ai") || lower.contains("提示") || lower.contains("模型") || lower.contains("prompt") {
            return "sparkles"
        }
        if lower.contains("密码") || lower.contains("账号") || lower.contains("key") || lower.contains("token") || lower.contains("密钥") {
            return "key.fill"
        }
        if lower.contains("服务器") || lower.contains("命令") || lower.contains("终端") || lower.contains("脚本") || lower.contains("shell") || lower.contains("ssh") {
            return "terminal.fill"
        }
        if lower.contains("常用") || lower.contains("收藏") || lower.contains("置顶") {
            return "star.fill"
        }
        if lower.contains("flutter") || lower.contains("代码") || lower.contains("开发") || lower.contains("swift") || lower.contains("包") || lower.contains("安卓") || lower.contains("ios") {
            return "chevron.left.forwardslash.chevron.right"
        }
        if lower.contains("个人") || lower.contains("私") || lower.contains("我的") {
            return "person.fill"
        }
        if lower.contains("科技") || lower.contains("公司") || lower.contains("工作") || lower.contains("项目") || lower.contains("团队") {
            return "building.2.fill"
        }
        if lower.contains("链接") || lower.contains("网址") || lower.contains("url") {
            return "link"
        }
        return "folder.fill"
    }
}

enum ClipPanelEdge: String, CaseIterable {
    case bottom, top, left, right

    var isHorizontal: Bool { self == .bottom || self == .top }

    var title: String {
        switch self {
        case .bottom: "底部"
        case .top: "顶部"
        case .left: "左侧"
        case .right: "右侧"
        }
    }

    func frame(in visible: CGRect) -> CGRect {
        let height = min(270, visible.height)
        let width = min(320, visible.width)
        switch self {
        case .bottom, .top:
            return CGRect(x: visible.minX, y: self == .bottom ? visible.minY : visible.maxY - height,
                          width: visible.width, height: height)
        case .left, .right:
            return CGRect(x: self == .left ? visible.minX : visible.maxX - width, y: visible.minY,
                          width: width, height: visible.height)
        }
    }
}
