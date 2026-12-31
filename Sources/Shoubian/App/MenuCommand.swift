import Foundation

enum MenuCommand: Hashable {
    case tool(ToolAction), quickTask, workspace, settings, open(WorkspaceCommand)

    private var command: WorkspaceCommand {
        switch self {
        case .tool(let tool): .tool(tool)
        case .quickTask: .create(.todo)
        case .workspace: .page(.home)
        case .settings: .settings
        case .open(let target): target
        }
    }

    var title: String {
        switch self {
        case .quickTask: "快速记待办"
        case .workspace: "打开主界面"
        default: command.title
        }
    }

    var symbol: String { self == .workspace ? "app-window-mac" : command.symbol }

    func rank(in search: CommandSearch, shortcut: String? = nil) -> Int? {
        if self == .quickTask || self == .workspace {
            return search.rank(.init(title: title, keywords: self == .quickTask ? "添加待办 新建待办 任务" : "工作台 首页 home"))
        }
        return command.rank(in: search, shortcut: shortcut)
    }

    func matches(_ terms: [Substring]) -> Bool {
        rank(in: CommandSearch(terms.joined(separator: " "))) != nil
    }
}
