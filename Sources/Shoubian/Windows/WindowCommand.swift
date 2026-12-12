import AppKit
import Carbon

enum WindowCommand: String, CaseIterable {
    case left, right, top, bottom
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, leftTwoThirds, middleThird, rightTwoThirds, rightThird
    case nextDisplay, previousDisplay, maximize, center, restore

    static let groups: [[Self]] = [
        [.left, .right, .top, .bottom], [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.leftThird, .leftTwoThirds, .middleThird, .rightTwoThirds, .rightThird],
        [.nextDisplay, .previousDisplay], [.maximize, .center, .restore]
    ]

    private var binding: (title: String, code: Int, key: String) {
        switch self {
        case .left: ("左", kVK_LeftArrow, "←")
        case .right: ("右", kVK_RightArrow, "→")
        case .top: ("上", kVK_UpArrow, "↑")
        case .bottom: ("下", kVK_DownArrow, "↓")
        case .topLeft: ("左上", kVK_ANSI_U, "U")
        case .topRight: ("右上", kVK_ANSI_I, "I")
        case .bottomLeft: ("左下", kVK_ANSI_J, "J")
        case .bottomRight: ("右下", kVK_ANSI_K, "K")
        case .leftThird: ("左 1/3", kVK_ANSI_D, "D")
        case .leftTwoThirds: ("左 2/3", kVK_ANSI_E, "E")
        case .middleThird: ("中 1/3", kVK_ANSI_F, "F")
        case .rightTwoThirds: ("右 2/3", kVK_ANSI_T, "T")
        case .rightThird: ("右 1/3", kVK_ANSI_G, "G")
        case .nextDisplay: ("下一个显示器", kVK_RightArrow, "→")
        case .previousDisplay: ("上一个显示器", kVK_LeftArrow, "←")
        case .maximize: ("最大化", kVK_Return, "↩")
        case .center: ("居中", kVK_ANSI_C, "C")
        case .restore: ("还原", kVK_Delete, "⌫")
        }
    }
    var title: String { binding.title }
    var changesDisplay: Bool { self == .nextDisplay || self == .previousDisplay }
    var chord: KeyChord {
        KeyChord(code: UInt32(binding.code),
                 modifiers: UInt32(controlKey | optionKey | (changesDisplay ? cmdKey : 0)), label: binding.key)
    }

    // 与辅助功能接口一致，所有矩形都使用以主屏左上角为原点的全局逻辑点坐标。
    func destination(for window: CGRect, screens: [CGRect], original: CGRect?) -> CGRect? {
        let screens = screens.filter(\.isWindowArea)
        guard let index = Self.screenIndex(for: window, in: screens) else { return nil }
        let area = screens[index]
        func tile(_ col: Int, _ end: Int, _ columns: Int, _ row: Int = 0, _ last: Int = 1, _ rows: Int = 1) -> CGRect {
            func edge(_ length: CGFloat, _ part: Int, _ total: Int) -> CGFloat {
                (length * CGFloat(part) / CGFloat(total)).rounded()
            }
            let x = edge(area.width, col, columns), y = edge(area.height, row, rows)
            return CGRect(x: area.minX + x, y: area.minY + y,
                          width: edge(area.width, end, columns) - x, height: edge(area.height, last, rows) - y)
        }
        switch self {
        case .left: return tile(0, 1, 2)
        case .right: return tile(1, 2, 2)
        case .top: return tile(0, 1, 1, 0, 1, 2)
        case .bottom: return tile(0, 1, 1, 1, 2, 2)
        case .topLeft: return tile(0, 1, 2, 0, 1, 2)
        case .topRight: return tile(1, 2, 2, 0, 1, 2)
        case .bottomLeft: return tile(0, 1, 2, 1, 2, 2)
        case .bottomRight: return tile(1, 2, 2, 1, 2, 2)
        case .leftThird: return tile(0, 1, 3)
        case .leftTwoThirds: return tile(0, 2, 3)
        case .middleThird: return tile(1, 2, 3)
        case .rightTwoThirds: return tile(1, 3, 3)
        case .rightThird: return tile(2, 3, 3)
        case .maximize: return area
        case .center:
            let size = window.clamped(to: area).size
            return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height).clamped(to: area)
        case .restore:
            guard let original, let home = Self.screenIndex(for: original, in: screens) else { return nil }
            if screens[home].contains(original) { return original }
            // 仍能正常跨屏的窗口按原坐标还原。拔掉屏幕后只剩一条边可见时，整窗移回可用区。
            let visible = screens.map { $0.intersection(original) }.filter { !$0.isEmpty }
            if visible.count > 1, visible.contains(where: { $0.minY <= original.minY + 1 && $0.width >= 50 }),
               visible.reduce(CGRect.null, { $0.union($1) }).contains(original) {
                return original
            }
            return original.clamped(to: visible.isEmpty ? area : screens[home])
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1 else { return nil }
            let next = screens[(index + (self == .nextDisplay ? 1 : screens.count - 1)) % screens.count]
            // 同一条分割线只舍入一次，避免相邻的两个半屏窗口换屏后重叠或漏出缝隙。
            func x(_ edge: CGFloat) -> CGFloat { next.minX + ((edge - area.minX) / area.width * next.width).rounded() }
            func y(_ edge: CGFloat) -> CGFloat { next.minY + ((edge - area.minY) / area.height * next.height).rounded() }
            let left = x(window.minX), top = y(window.minY)
            return CGRect(x: left, y: top, width: max(1, x(window.maxX) - left),
                          height: max(1, y(window.maxY) - top)).clamped(to: next)
        }
    }

    static func screenIndex(for frame: CGRect, in screens: [CGRect]) -> Int? {
        guard frame.isWindowArea else { return nil }
        var best: Int?, largest: CGFloat = -1, closest = CGFloat.infinity
        for (index, screen) in screens.enumerated() where screen.isWindowArea {
            let overlap = screen.intersection(frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            // 屏幕变化后旧坐标可能完全在屏外。选最近的可见区域，不要总飞到最左侧的屏幕。
            let distance = hypot(max(screen.minX - frame.midX, frame.midX - screen.maxX, 0),
                                 max(screen.minY - frame.midY, frame.midY - screen.maxY, 0))
            if area > largest || (area == largest && distance < closest) {
                best = index
                largest = area
                closest = distance
            }
        }
        return best
    }

    static func edge(at point: CGPoint, in bounds: CGRect, retaining previous: Self? = nil) -> Self? {
        guard bounds.containsScreenBoundary(point) else { return nil }
        let left = point.x - bounds.minX, right = bounds.maxX - point.x
        let top = point.y - bounds.minY, bottom = bounds.maxY - point.y
        func hit(within distance: CGFloat, corner: CGFloat) -> Self? {
            guard min(left, right, top, bottom) <= distance else { return nil }
            if left <= corner && top <= corner { return .topLeft }
            if right <= corner && top <= corner { return .topRight }
            if left <= corner && bottom <= corner { return .bottomLeft }
            if right <= corner && bottom <= corner { return .bottomRight }
            if left <= distance { return .left }
            if right <= distance { return .right }
            return top <= distance ? .maximize : .bottom
        }
        if let edge = hit(within: 8, corner: 44) { return edge }
        guard let previous else { return nil }
        // 已显示的目标多保留四个点，吸收松手时的轻微回移。
        let corner: CGFloat
        switch previous {
        case .topLeft, .topRight, .bottomLeft, .bottomRight: corner = 48
        default: corner = 40
        }
        return hit(within: 12, corner: corner) == previous ? previous : nil
    }
}

extension CGRect {
    var isWindowArea: Bool {
        !isEmpty && !isInfinite && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
    }
    fileprivate func containsScreenBoundary(_ point: CGPoint) -> Bool {
        !isEmpty && point.x >= minX - 1 && point.x <= maxX + 1 &&
            point.y >= minY - 1 && point.y <= maxY + 1
    }

    func clamped(to area: CGRect) -> CGRect {
        let w = min(width, area.width), h = min(height, area.height)
        return CGRect(x: min(max(minX, area.minX), area.maxX - w), y: min(max(minY, area.minY), area.maxY - h), width: w, height: h)
    }
}

struct WindowDisplay: Equatable {
    let bounds: CGRect
    let visibleArea: CGRect

    static func containing(_ point: CGPoint, in displays: [Self]) -> Self? {
        // 接缝按半开区间归属实际进入的屏幕，仅在最外沿补一逻辑点的舍入余量。
        displays.first { $0.bounds.contains(point) } ?? displays.first { $0.bounds.containsScreenBoundary(point) }
    }
}
