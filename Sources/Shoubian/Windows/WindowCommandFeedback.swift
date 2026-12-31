import AppKit
import SwiftUI

enum WindowCommandIssue: String {
    case noWindow = "请先选中一个可移动的普通窗口"
    case changed = "前台应用已切换，请重新选择窗口"
    case oneScreen = "请先连接另一台显示器"
    case noOriginal = "这个窗口还没有可还原的位置"
    case notResizable = "当前窗口不支持此布局"
}

/// 快捷键可能在其他应用中触发。只短暂说明失败原因，不抢焦点、不接收点击。
@MainActor
final class WindowCommandFeedback {
    private var expiry: Task<Void, Never>?
    private var panel: NSPanel?

    func dismiss() {
        expiry?.cancel()
        expiry = nil
        panel?.close()
        panel = nil
    }

    func show(_ issue: WindowCommandIssue) {
        dismiss()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let content = NSHostingView(rootView: HStack(spacing: 7) {
            HandworkIcon("app-window-mac", size: 14.5, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
            Text(verbatim: issue.rawValue).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(HandworkStyle.surfaceElevated, in: Capsule())
        .overlay { Capsule().strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(screen.backingScaleFactor)) }
        .fixedSize())
        let size = content.fittingSize
        let frame = CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 28, width: size.width, height: size.height)
        let notice = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        notice.level = .floating
        notice.ignoresMouseEvents = true
        notice.hidesOnDeactivate = false
        notice.isReleasedWhenClosed = false
        notice.isExcludedFromWindowsMenu = true
        notice.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        notice.isOpaque = false
        notice.backgroundColor = .clear
        notice.contentView = content
        panel = notice
        notice.orderFrontRegardless()
        NSAccessibility.post(element: notice, notification: .announcementRequested,
                             userInfo: [.announcement: issue.rawValue, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            notice.close()
            if self?.panel === notice { self?.panel = nil; self?.expiry = nil }
        }
    }
}
