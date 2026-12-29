import AppKit
import SwiftUI

enum WorkspacePage: String, CaseIterable, Identifiable {
    case home = "工作台", capture = "截图与贴图", translation = "翻译", recording = "录屏与录音"
    case clipboard = "剪贴板", organizer = "待办与笔记", windows = "窗口管理"
    case brightness = "显示器亮度", cleaner = "空间清理", fanControl = "风扇与散热", proxy = "网络代理", transfer = "局域网快传"
    var id: Self { self }

    var shortcutKey: String {
        let number = Self.allCases.firstIndex(of: self)! + 1
        // ⌘0 已用于从任何窗口回到工作台。
        return number <= 9 ? String(number) : ""
    }
    var shortcutLabel: String { shortcutKey.isEmpty ? "" : "⌘" + shortcutKey }

    enum Section: String, CaseIterable {
        case overview = "总览", creation = "捕捉与创作", organization = "效率整理", system = "系统增强"
    }

    var section: Section {
        switch self {
        case .home: .overview
        case .capture, .translation, .recording: .creation
        case .clipboard, .organizer: .organization
        case .windows, .brightness, .cleaner, .fanControl, .proxy, .transfer: .system
        }
    }

    var action: ToolAction? {
        switch self {
        case .home: nil
        case .capture: .capture
        case .translation: .translate
        case .clipboard: .clipboard
        case .organizer: .todo
        case .recording: .recording
        case .windows: .window(.left)
        case .brightness: .brightness
        case .cleaner: .cleaner
        case .fanControl: .fanControl
        case .proxy: .proxy
        case .transfer: .transfer
        }
    }

    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .capture: "viewfinder"
        case .translation: "character.bubble"
        case .clipboard: "list.clipboard"
        case .organizer: "list.bullet.rectangle"
        case .recording: "waveform"
        case .windows: "rectangle.split.2x1"
        case .brightness: "sun.max"
        case .cleaner: "sparkles"
        case .fanControl: "wind"
        case .proxy: "network"
        case .transfer: "iphone.radiowaves.left.and.right"
        }
    }

    var subtitle: String {
        switch self {
        case .home: "常用工具、待办和最近的笔记"
        case .capture: "框选屏幕，把参考图贴在手边"
        case .translation: "翻译选区、剪贴板或输入的文字"
        case .clipboard: "找回复制过的内容，收藏常用片段"
        case .organizer: "安排待办，整理笔记与完成记录"
        case .recording: "录制画面与声音，继续处理录制草稿"
        case .windows: "排列窗口，调整贴靠与拖动方式"
        case .brightness: "分别调节每一台显示器的亮度"
        case .cleaner: "安全清理系统缓存与多语言项目构建垃圾"
        case .fanControl: "监控芯片温度与转速，智能或满速释放性能"
        case .proxy: "管理连接、节点与订阅"
        case .transfer: "手机扫码或局域网发现，高速传文件到下载目录"
        }
    }
}

struct WorkspaceView: View {
    @ObservedObject var app: AppDelegate
    @State private var restoreFocus: (() -> Void)?
    @State private var pendingCommand: WorkspaceCommand?

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                WorkspaceSidebar(app: app, pins: app.capture.pins, clipboard: app.clip,
                                 organizer: app.organizer, showCommands: showCommands)
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let action = app.workspacePage.action, !app.enabled(action) {
                        HandworkEmptyState(symbol: app.workspacePage.symbol, title: "此模块已关闭",
                                           actionTitle: "启用模块") { app.changeModule(action.module, on: true) }
                            .frame(maxHeight: .infinity)
                    } else {
                        pageContent.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: app.workspacePage == .home ? 1080 : .infinity)
                .padding(.horizontal, 24).padding(.top, 17).padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            .disabled(app.workspacePalettePresented).accessibilityHidden(app.workspacePalettePresented)
            .allowsHitTesting(!app.workspacePalettePresented)

            if app.workspacePalettePresented {
                WorkspaceCommandPalette(app: app, keys: app.shortcuts, dismiss: { closeCommands() },
                                        execute: { closeCommands(then: $0) })
                    .onDisappear(perform: finishCommands)
            }
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .tint(HandworkStyle.accent)
        .onDisappear { restoreFocus = nil; pendingCommand = nil; app.workspacePalettePresented = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(app.workspacePage.rawValue).font(HandworkStyle.pageTitle)
                .foregroundStyle(HandworkStyle.textPrimary).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if app.workspacePage == .home {
                TimelineView(.everyMinute) { context in
                    Text(context.date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().weekday(.wide)))
                        .font(HandworkStyle.bodyFont.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize()
                }
            }
        }
    }

    private func showCommands() {
        guard !app.workspacePalettePresented, app.workspaceWindow?.attachedSheet == nil else { return }
        let window = app.workspaceWindow
        let responder = window?.firstResponder
        let selection = (responder as? NSTextView)?.selectedRange()
        let control: NSView?
        if let editor = responder as? NSTextView, editor.isFieldEditor {
            control = editor.delegate as? NSView
        } else {
            control = responder as? NSView
        }
        restoreFocus = { [weak window, weak control] in
            guard let window, window.isVisible, let control, control.window === window,
                  window.makeFirstResponder(control) else { return }
            if let selection, selection.location != NSNotFound, let editor = window.firstResponder as? NSTextView,
               NSMaxRange(selection) <= (editor.string as NSString).length {
                editor.setSelectedRange(selection)
            }
        }
        app.workspacePalettePresented = true
    }

    private func closeCommands(then command: WorkspaceCommand? = nil) {
        guard app.workspacePalettePresented else { return }
        pendingCommand = command
        app.workspacePalettePresented = false
    }

    private func finishCommands() {
        let restore = restoreFocus
        let command = pendingCommand
        restoreFocus = nil
        pendingCommand = nil
        // 先移除面板，再交还输入焦点或启动需要隐藏工作台的工具。
        DispatchQueue.main.async {
            guard !app.workspacePalettePresented, app.workspaceWindow?.isVisible == true else { return }
            restore?()
            command?.perform(in: app)
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch app.workspacePage {
        case .home: WorkspaceHome(app: app, keys: app.shortcuts, desk: app.organizer)
        case .clipboard: WorkspaceClipboard(controller: app.clip)
        case .organizer: WorkspaceOrganizer(model: app.organizer)
        case .capture:
            WorkspaceCapture(collection: app.capture.pins, keys: app.shortcuts,
                             capture: { app.captureFromWorkspace(.capture) }, ocr: { app.captureFromWorkspace(.regionOCR) },
                             customize: { app.showShortcutSettings(for: .capture) })
        case .translation:
            WorkspaceTranslation(capture: app.capture, region: { app.captureFromWorkspace(.regionTranslation) },
                                 settings: { app.showSettings(page: "翻译") })
        case .recording:
            WorkspaceRecording(model: app.workspaceRecorder) { app.beginRecording(audio: $0, fromWorkspace: true) }
        case .brightness: ScrollView { BrightnessView(model: app.brightness) }
        case .cleaner: WorkspaceCleanerView(model: app.cleaner)
        case .fanControl: WorkspaceFanControlView(fanManager: app.fanControl, metrics: app.systemMetrics)
        case .windows:
            WindowWorkspaceView(manager: app.windows, keys: app.shortcuts) { command in
                if let command { app.showShortcutSettings(for: .window(command)) }
                else { app.showSettings(page: "窗口管理") }
            }
        case .proxy: WorkspaceProxy(model: app.workspaceRelay)
        case .transfer: WorkspaceTransfer(model: app.workspaceTransfer)
        }
    }
}

@MainActor
enum ProxyActivity {
    case connecting, connected

    init?(_ app: AppDelegate) {
        guard app.enabled(.proxy), app.relayStarting || app.relayActive else { return nil }
        self = app.relayStarting ? .connecting : .connected
    }

    var label: String { self == .connecting ? "代理连接中" : "代理已连接" }
    var tone: HandworkTone { self == .connecting ? .warning : .accent }

    var dot: some View {
        Circle().fill(tone.ink).frame(width: 6, height: 6).accessibilityHidden(true)
    }
}

private struct WorkspaceSidebar: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var pins: PinCollection
    @ObservedObject var clipboard: ClipboardController
    @ObservedObject var organizer: OrganizerController
    @ObservedObject private var fanControl = FanControlManager.shared
    @ObservedObject private var updater = AppUpdater.shared
    let showCommands: () -> Void
    @Environment(\.displayScale) private var scale
    @State private var searchHovered = false
    @State private var updateHovered = false

    var body: some View {
        GeometryReader { proxy in
            sidebar(compact: proxy.size.height < 565)
        }
        .frame(width: 188)
        .background(HandworkStyle.surfaceElevated.ignoresSafeArea())
        .overlay(alignment: .trailing) { HandworkDivider(vertical: true).ignoresSafeArea() }
        .onChange(of: app.enabled(.todo), initial: true) { if app.enabled(.todo) { organizer.openStore() } }
    }

    private func sidebar(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HandworkBrandMark(size: compact ? 40 : 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PuarBrand.name)
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(HandworkStyle.textPrimary)
                    HStack(spacing: 5) {
                        Text(verbatim: "v" + SettingsDiagnostics.appVersion)
                            .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
                        if updater.availableRelease != nil {
                            Circle()
                                .fill(HandworkStyle.accent)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.leading, 6).padding(.top, 2).padding(.bottom, compact ? 6 : 10)

            Button(action: showCommands) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    Text("搜索命令").font(HandworkStyle.bodyFont)
                    Spacer(minLength: 2)
                    HandworkKeycap(text: "⌘K")
                }
                .padding(.horizontal, 9).frame(height: 32)
                .background(searchHovered ? HandworkStyle.softAccent : HandworkStyle.surface,
                            in: HandworkStyle.shape(HandworkStyle.Radius.button))
                .overlay {
                    HandworkStyle.shape(HandworkStyle.Radius.button)
                        .strokeBorder(searchHovered ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                                      lineWidth: HandworkStyle.hairline(scale))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(searchHovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            .onHover { searchHovered = $0 }
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel("搜索命令").help("搜索命令或页面（⌘K）")
            .padding(.bottom, compact ? 6 : 14)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 6 : 15) {
                        ForEach(WorkspacePage.Section.allCases, id: \.self) { section in
                            group(section, pages: WorkspacePage.allCases.filter { $0.section == section }, compact: compact)
                        }
                    }.padding(.vertical, 2)
                }
                .onChange(of: app.workspacePage, initial: true) { scroll.scrollTo(app.workspacePage) }
                .onChange(of: compact) { scroll.scrollTo(app.workspacePage) }
            }
            if let release = updater.availableRelease {
                sidebarUpdateBanner(for: release)
                    .padding(.top, 6)
            }
            HandworkDivider().padding(.horizontal, 5).padding(.vertical, compact ? 4 : 7)
            Button { app.showSettings() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "gearshape").frame(width: 19)
                    Text("设置")
                    Spacer(minLength: 2)
                    HandworkKeycap(text: "⌘,")
                }
            }
            .buttonStyle(HandworkSidebarRowStyle(selected: false, compact: compact)).accessibilityLabel("设置").help("设置（⌘,）")
        }
        .padding(.horizontal, 12).padding(.top, compact ? 5 : 10).padding(.bottom, compact ? 5 : 8)
    }

    private func sidebarUpdateBanner(for release: AppReleaseInfo) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        let status: (symbol: String, title: String, badge: String, ready: Bool) = {
            switch updater.state {
            case .downloading(_, let progress, _, let total):
                return ("arrow.down.circle", "正在下载更新", total > 0 ? "\(Int(progress * 100))%" : "…", false)
            case .readyToInstall(_, let file):
                return ("arrow.up.circle.fill", "新版本已就绪", file.pathExtension.lowercased() == "dmg" ? "安装" : "重启", true)
            default:
                return ("arrow.up.circle", "新版本 \(release.tagName)", "更新", false)
            }
        }()
        return Button {
            app.showSettings(page: "关于")
        } label: {
            HStack(spacing: 6) {
                Image(systemName: status.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(status.ready ? HandworkStyle.onAccent : HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
                Text(verbatim: status.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(status.ready ? HandworkStyle.onAccent : HandworkStyle.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(status.badge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(status.ready ? HandworkStyle.onAccent.opacity(0.92) : HandworkStyle.inkAccent)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(
                status.ready
                    ? HandworkStyle.accent
                    : (updateHovered ? HandworkStyle.accent.opacity(0.16) : HandworkStyle.softAccent),
                in: shape
            )
            .overlay {
                if !status.ready {
                    shape.strokeBorder(HandworkStyle.accent.opacity(updateHovered ? 0.55 : 0.28),
                                       lineWidth: HandworkStyle.hairline(scale))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { updateHovered = $0 }
        .accessibilityLabel("软件更新：\(status.title)")
        .help("发现新版本 \(release.tagName)，点击前往更新")
    }

    private func group(_ section: WorkspacePage.Section, pages: [WorkspacePage], compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 2) {
            if section != .overview {
                Text(section.rawValue).font(.system(size: 11, weight: .semibold)).foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.leading, 13).padding(.bottom, compact ? 0 : 3).accessibilityAddTraits(.isHeader)
            }
            ForEach(pages) { page in
                let selected = app.workspacePage == page
                let enabled = page.action.map(app.enabled) ?? true
                let status = statusText(for: page)
                let proxy = page == .proxy ? ProxyActivity(app) : nil
                Button { app.navigate(to: page) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: page.symbol).frame(width: 18).accessibilityHidden(true)
                        Text(page.rawValue).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 0)
                        if !enabled {
                            Image(systemName: "nosign").font(.system(size: 10, weight: .medium))
                                .foregroundStyle(HandworkStyle.textSecondary).accessibilityHidden(true)
                        } else if page == .recording, app.recordActive {
                            WorkspaceRecordingDot(paused: app.recordPaused)
                        } else if let proxy {
                            proxy.dot
                        } else if page == .transfer, app.transferActive {
                            Circle().fill(HandworkStyle.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                        } else if !status.isEmpty {
                            HandworkBadge(text: status, tone: page == .clipboard ? .warning : .neutral)
                        }
                    }
                }
                .buttonStyle(HandworkSidebarRowStyle(selected: selected, compact: compact))
                .accessibilityLabel(page.rawValue).accessibilityValue(enabled ? (proxy?.label ?? (page == .transfer && app.transferActive ? "等待接收" : status)) : "模块已关闭")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(page)
                .accessibilityIdentifier("workspace.nav." + String(describing: page))
                .help([page.shortcutLabel.isEmpty ? page.rawValue : "\(page.rawValue)（\(page.shortcutLabel)）",
                       enabled ? (proxy?.label ?? (page == .transfer && app.transferActive ? "等待接收" : nil)) : "模块已关闭"].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func statusText(for page: WorkspacePage) -> String {
        switch page {
        case .capture where app.enabled(.capture) && !pins.pins.isEmpty: return "\(pins.pins.count) 张"
        case .recording where app.recordActive: return app.recordPaused ? "已暂停" : "录制中"
        case .clipboard where app.enabled(.clipboard) && clipboard.historyEnabled && clipboard.paused: return "已暂停"
        case .organizer where app.enabled(.todo):
            let count = organizer.items.count { $0.kind == .todo && $0.completed == nil }
            return count > 0 ? String(count) : ""
        case .fanControl where app.enabled(.fanControl) && fanControl.mode != .quiet:
            return fanControl.mode.shortTitle
        default: return ""
        }
    }
}

struct WorkspaceRecordingDot: View {
    let paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: paused ? "pause.fill" : "circle.fill")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(paused ? HandworkStyle.warning : HandworkStyle.danger)
            .symbolEffect(.pulse, options: .repeating, isActive: !paused && !reduceMotion)
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}
