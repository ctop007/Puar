import AppKit

enum ClipPresentation: String, CaseIterable {
    case caret, shelf

    var title: String { self == .caret ? "跟随输入框" : "屏幕边缘" }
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
