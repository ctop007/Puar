import AppKit

/// 仿 Magpie 风格的纤细无轨悬浮滚动条，统一替代系统较宽的经典白底滑槽。
final class HandworkSlimScroller: NSScroller {
    private var hovered = false
    private var tracking: NSTrackingArea?

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        8
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // 保持滑槽完全透明，仅渲染纤细胶囊滑块，避免挤压或割裂内容区域。
    }

    override func drawKnob() {
        guard knobProportion < 0.999 else { return }
        let knob = rect(for: .knob)
        guard knob.width > 0.5, knob.height > 0.5 else { return }
        let vertical = bounds.height >= bounds.width
        let thickness: CGFloat = hovered ? 5.5 : 4.0
        let pill: NSRect
        if vertical {
            let insetY: CGFloat = knob.height > 14 ? 2 : 0
            let height = max(14, knob.height - insetY * 2)
            let width = min(thickness, max(3, knob.width - 2))
            let x = knob.midX - width / 2
            let y = min(max(knob.minY + insetY, bounds.minY + 1), max(bounds.minY + 1, bounds.maxY - height - 1))
            pill = NSRect(x: x, y: y, width: width, height: min(height, bounds.height - 2))
        } else {
            let insetX: CGFloat = knob.width > 14 ? 2 : 0
            let width = max(14, knob.width - insetX * 2)
            let height = min(thickness, max(3, knob.height - 2))
            let y = knob.midY - height / 2
            let x = min(max(knob.minX + insetX, bounds.minX + 1), max(bounds.minX + 1, bounds.maxX - width - 1))
            pill = NSRect(x: x, y: y, width: min(width, bounds.width - 2), height: height)
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = isDark
            ? NSColor(white: 1, alpha: hovered ? 0.40 : 0.24)
            : NSColor(white: 0, alpha: hovered ? 0.36 : 0.22)
        color.setFill()
        let radius = min(pill.width, pill.height) / 2
        NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
        super.mouseExited(with: event)
    }
}

/// 只配置调用方持有的滚动视图，避免影响菜单栏、系统面板和其他窗口的创建。
@MainActor
enum HandworkSlimScrollInstaller {
    static func apply(to scrollView: NSScrollView) {
        // 避免干扰系统文件选择/保存面板内部视图，仅美化应用自身窗口内的滚动视图。
        if let window = scrollView.window, window is NSOpenPanel || window is NSSavePanel {
            return
        }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if scrollView.hasVerticalScroller, !(scrollView.verticalScroller is HandworkSlimScroller) {
            let previous = scrollView.verticalScroller
            let slim = HandworkSlimScroller()
            if let previous {
                slim.controlSize = previous.controlSize
                slim.isHidden = previous.isHidden
            }
            scrollView.verticalScroller = slim
        }
        if scrollView.hasHorizontalScroller, !(scrollView.horizontalScroller is HandworkSlimScroller) {
            let previous = scrollView.horizontalScroller
            let slim = HandworkSlimScroller()
            if let previous {
                slim.controlSize = previous.controlSize
                slim.isHidden = previous.isHidden
            }
            scrollView.horizontalScroller = slim
        }
    }
}
