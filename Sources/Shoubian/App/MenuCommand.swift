import Foundation

enum MenuCommand: Hashable {
    case tool(ToolAction), quickTask, workspace, settings

    var title: String {
        switch self {
        case .tool(let tool): WorkspaceCommand.tool(tool).title
        case .quickTask: "快速记待办"
        case .workspace: "打开主界面"
        case .settings: "设置"
        }
    }

    var symbol: String {
        switch self {
        case .tool(let tool): tool.symbol
        case .quickTask: "plus.circle"
        case .workspace: "macwindow"
        case .settings: "gearshape"
        }
    }

    func matches(_ terms: [Substring]) -> Bool {
        let keywords: String
        switch self {
        case .tool(let tool): return WorkspaceCommand.tool(tool).matches(searchTerms: terms)
        case .quickTask: keywords = "添加待办 新建待办 任务"
        case .workspace: keywords = "工作台 首页"
        case .settings: keywords = "偏好设置"
        }
        let text = title + " " + keywords
        return terms.allSatisfy { text.localizedStandardContains(String($0)) }
    }
}
