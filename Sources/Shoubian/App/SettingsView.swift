import AppKit
import ServiceManagement
import SwiftUI

enum PreferencePage: String, CaseIterable {
    case general = "通用", statusBar = "状态栏", shortcuts = "快捷键", modules = "模块", permissions = "权限"
    case ai = "AI 服务", routing = "智能路由", finder = "右键助手"
    case windows = "窗口管理", clipboard = "剪贴板", translation = "翻译", data = "数据", about = "关于"

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .statusBar: "menubar.rectangle"
        case .shortcuts: "command"
        case .modules: "square.grid.2x2"
        case .permissions: "hand.raised"
        case .windows: "rectangle.split.2x1"
        case .clipboard: "list.clipboard"
        case .ai: "cpu"
        case .routing: "point.3.connected.trianglepath.dotted"
        case .finder: "cursorarrow.click.2"
        case .translation: "character.bubble"
        case .data: "externaldrive"
        case .about: "info.circle"
        }
    }

    var keywords: String {
        switch self {
        case .general: "外观设置 主题色 颜色 跟随系统 浅色 深色 菜单栏 名称 网速 开机自启动 登录时启动 待办优先级 配色 隐藏任务栏图标 程序坞 Dock 最小化 后台 鼠标 滚轮 反转 自然滚动 触控板 方向 水平滚动"
        case .statusBar: "状态栏 菜单栏 系统信息 监控 CPU GPU 内存 磁盘 SSD 温度 风扇转速 RPM 网速 柠檬 开机显示 主界面显示"
        case .shortcuts: "快捷键设置 热键 快捷方式 按键组合 键盘 冲突 shortcut hotkey"
        case .modules: "启用模块 关闭模块 禁用工具"
        case .permissions: "系统授权 隐私 屏幕录制 麦克风 辅助功能 权限引导"
        case .windows: "窗口分屏 贴靠 拖动对齐 还原 忽略应用 窗口快捷键"
        case .clipboard: "剪切板 历史保留时间 排除应用 粘贴 面板位置 快捷剪贴板"
        case .ai: "模型 服务商 接口 API Key 密钥 OpenAI Anthropic Claude Gemini DeepSeek 本地模型"
        case .routing: "网络代理 健康检查 故障切换 节点组 延迟 探测间隔"
        case .finder: "Finder 访达 拷贝路径 复制文件名 指定软件打开 常用软件 新建文件 快传到手机"
        case .translation: "默认译文 目标语言 划词翻译 翻译服务 同时对照 选中图标 翻译小图标 浮标 鼠标选词 EasyDict"
        case .data: "本地存储 导出 备份 系统运行日志 日志目录 恢复默认 重置 数据目录"
        case .about: "关于设置 版本 检查更新 软件更新 升级 诊断信息 反馈 GitHub"
        }
    }

    static func matching(_ query: String) -> [Self] {
        let search = CommandSearch(query)
        return search.ranked(allCases) { WorkspaceCommand.settingsPage($0.rawValue).rank(in: search) }
    }
}

private enum PreferenceGroup: String, CaseIterable {
    case preferences = "偏好", features = "功能", maintenance = "维护"

    var pages: [PreferencePage] {
        switch self {
        case .preferences: [.general, .statusBar, .shortcuts, .modules, .permissions, .ai]
        case .features: [.windows, .clipboard, .translation, .finder, .routing]
        case .maintenance: [.data, .about]
        }
    }
}

struct SettingsView: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var keys: Shortcuts
    @ObservedObject private var login = LaunchAtLoginManager.shared
    @ObservedObject private var updater = AppUpdater.shared
    @State private var recordingKey: ToolAction?
    @State private var shortcutQuery = ""
    @State private var preferenceQuery = ""
    @State private var priorShortcutError: String?
    @State private var diagnosticCopySucceeded: Bool?

    private var page: PreferencePage { PreferencePage(rawValue: app.settingsPage) ?? .general }

    private var notice: (tone: HandworkTone, text: String)? {
        if page == .about, let copied = diagnosticCopySucceeded {
            return copied ? (.accent, "诊断信息已复制到剪贴板。") : (.warning, "未能写入剪贴板，请重试。")
        }
        return app.settingMessage.isEmpty ? nil : (.info, app.settingMessage)
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 730
            let short = bounds.size.height < 550
            let narrowHeight = bounds.size.height < 414
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    preferenceNavigation(short: short)
                    if !narrowHeight {
                        PreferenceRule()
                        openWorkspace
                            .padding(short ? 5 : 8)
                    }
                }
                .background(HandworkStyle.surface, in: HandworkStyle.shape(HandworkStyle.Radius.panel))
                .padding(.leading, 10)
                .padding(.vertical, 10)
                .frame(width: compact ? 151 : 172)

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(page.rawValue)
                            .font(HandworkStyle.pageTitle).foregroundStyle(HandworkStyle.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if narrowHeight { openWorkspace.controlSize(.small) }
                    }
                        .padding(.horizontal, 3)
                        .padding(.top, short ? 10 : 17)
                        .padding(.bottom, short ? 10 : 16)

                    if page == .shortcuts {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                WorkspaceSearch(placeholder: "搜索功能或按键符号", query: $shortcutQuery, findShortcut: true)
                                    .onChange(of: shortcutQuery) { stopRecording() }
                                Button("窗口管理快捷键…") { app.settingsPage = PreferencePage.windows.rawValue }
                                    .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                            }
                            if !keys.errors.isEmpty {
                                HandworkStatusBanner(tone: .warning, message: "有 \(keys.errors.count) 项快捷键需要处理",
                                                     actionTitle: "重新注册", action: app.retryBindings)
                            }
                        }
                        .padding(.horizontal, 3).padding(.bottom, short ? 8 : 12)
                    }

                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) { settingsContent }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 3).padding(.top, 2).padding(.bottom, 16)
                        }
                        .onChange(of: recordingKey) {
                            if let recordingKey { scroll.scrollTo(recordingKey, anchor: .center) }
                        }
                    }
                    .id(page)

                    if let notice {
                        HandworkStatusBanner(tone: notice.tone, message: notice.text)
                            .padding(.horizontal, 3).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, compact ? 13 : 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .tint(HandworkStyle.accent)
        .onChange(of: app.settingsPage) {
            app.settingMessage = ""
            preferenceQuery = ""
            diagnosticCopySucceeded = nil
            if page != .shortcuts { shortcutQuery = "" }
            stopRecording()
        }
        .onChange(of: app.requestedShortcut, initial: true) {
            guard let action = app.requestedShortcut else { return }
            stopRecording()
            preferenceQuery = ""
            shortcutQuery = WorkspaceCommand.tool(action).title
            app.requestedShortcut = nil
        }
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
        .onDisappear(perform: stopRecording)
    }

    private var openWorkspace: some View {
        Button { app.showWorkspace() } label: {
            Label("打开工作台", systemImage: "rectangle.grid.2x2")
                .lineLimit(1).frame(maxWidth: .infinity)
        }
        .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
    }

    private func preferenceNavigation(short: Bool) -> some View {
        let searching = !preferenceQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let matches = searching ? PreferencePage.matching(preferenceQuery) : []
        return VStack(spacing: 0) {
            WorkspaceSearch(placeholder: "搜索设置", query: $preferenceQuery, findShortcut: page != .shortcuts) {
                if let match = matches.first { selectPreference(match) }
            }
            .padding(.horizontal, 8).padding(.top, short ? 6 : 8).padding(.bottom, short ? 2 : 5)
            .onChange(of: preferenceQuery) { stopRecording() }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: short ? 2 : 8) {
                        if searching {
                            if matches.isEmpty {
                                Text("没有匹配的设置")
                                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                                    .frame(maxWidth: .infinity).padding(.top, 12)
                            } else {
                                preferenceRows(matches, selected: matches.first, compact: short)
                            }
                        } else {
                            ForEach(PreferenceGroup.allCases, id: \.self) { group in
                                VStack(alignment: .leading, spacing: short ? 0 : 2) {
                                    if !short {
                                        Text(group.rawValue)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(HandworkStyle.textSecondary)
                                            .padding(.leading, 12).padding(.bottom, 2)
                                            .accessibilityAddTraits(.isHeader)
                                    }
                                    preferenceRows(group.pages, selected: page, compact: short)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 7).padding(.vertical, short ? 2 : 7)
                }
                .onChange(of: page, initial: true) { scroll.scrollTo(page) }
                .onChange(of: preferenceQuery) {
                    if let target = searching ? matches.first : page { scroll.scrollTo(target) }
                }
            }
        }
    }

    private func preferenceRows(_ items: [PreferencePage], selected: PreferencePage?, compact: Bool) -> some View {
        ForEach(items, id: \.self) { item in
            SidebarPreferenceButton(item: item, selected: item == selected, compact: compact,
                                    showsBadge: item == .about && updater.availableRelease != nil) {
                selectPreference(item)
            }.id(item)
        }
    }

    private func selectPreference(_ item: PreferencePage) {
        preferenceQuery = ""
        app.settingsPage = item.rawValue
    }

    @ViewBuilder private var settingsContent: some View {
        switch page {
        case .general:
            PreferenceCard {
                PreferenceRow("外观") {
                    HStack(spacing: 10) {
                        ForEach(["跟随系统", "浅色", "深色"], id: \.self) { name in
                            AppearanceChoice(name: name, selected: app.appearance == name) {
                                app.appearance = name
                                app.applyAppearance()
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
                PreferenceRule()
                PreferenceRow("主题色") { AccentChooser() }
            }
            PreferenceCard {
                PreferenceRow("状态栏系统监控", detail: "在顶部状态栏按需显示 CPU、GPU、内存、磁盘、温度、风扇转速与网速") {
                    Button("状态栏设置…") { app.settingsPage = PreferencePage.statusBar.rawValue }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                }
                PreferenceRule()
                PreferenceSwitch(title: "菜单栏显示名称", enabled: $app.menuTitle)
                PreferenceRule()
                PreferenceSwitch(title: "连接时显示代理网速", enabled: $app.menuRelaySpeed)
                PreferenceRule()
                PreferenceSwitch(
                    title: "最小化或关闭窗口后隐藏程序坞图标",
                    detail: "窗口收起后不在程序坞与切换器显示，可从菜单栏随时打开",
                    enabled: $app.hideDockOnMinimize
                )
                PreferenceRule()
                PreferenceSwitch(
                    title: "开机自启动",
                    detail: login.requiresApproval
                        ? "已登记系统登录项，请在系统设置中允许 Puar"
                        : (login.usingLaunchAgentFallback ? "已通过用户启动项启用" : nil),
                    enabled: Binding(
                        get: { login.isEnabled },
                        set: { login.setEnabled($0) }
                    )
                )
                .disabled(login.isUpdating)
                if login.requiresApproval {
                    PreferenceRule()
                    Button("在登录项设置中允许") { login.openSystemLoginItems() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .padding(14)
                }
                if !login.statusMessage.isEmpty {
                    HandworkStatusBanner(tone: .warning, message: login.statusMessage)
                        .padding(.horizontal, 14).padding(.bottom, 12)
                }
            }
            MouseScrollSettingsCard(
                reverser: app.mouseScroll,
                hostWindow: { [weak app] in app?.settingsWindow }
            )
            PreferenceCard("待办优先级颜色") {
                TodoPriorityColorEditor(compact: false)
            }
        case .statusBar:
            StatusBarPreferencesView(controller: app.systemMetrics)
        case .shortcuts:
            let actions = matchingShortcuts
            if actions.isEmpty {
                HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的快捷键",
                                   actionTitle: "清除搜索") { shortcutQuery = "" }
            } else {
                PreferenceCard {
                    ForEach(actions) { action in
                        if action != actions.first { PreferenceRule() }
                        shortcutRow(action).id(action)
                    }
                }
            }
        case .windows:
            WindowOptions(manager: app.windows)
                .buttonStyle(HandworkSecondaryButtonStyle())
            if WindowCommand.allCases.contains(where: { keys.errors[.window($0)] != nil }) {
                Button("重新注册快捷键", action: app.retryBindings)
                    .buttonStyle(HandworkSecondaryButtonStyle())
            }
            ForEach(WindowCommand.groups, id: \.self) { group in
                PreferenceCard(group.first?.settingsGroupTitle) {
                    ForEach(group, id: \.self) { command in
                        if command != group.first { PreferenceRule() }
                        shortcutRow(.window(command)).id(ToolAction.window(command))
                    }
                }
            }
        case .modules:
            PreferenceCard {
                ForEach(app.modules, id: \.self) { name in
                    if name != app.modules.first { PreferenceRule() }
                    let feature = WorkspacePage.allCases.first { $0.action?.module == name }
                    PreferenceSwitch(title: moduleTitle(name), icon: feature?.symbol,
                                     enabled: Binding(get: { !app.disabled.contains(name) },
                                                      set: { app.changeModule(name, on: $0) }))
                }
            }
        case .permissions:
            PermissionSettings(
                window: { [weak app] in app?.settingsWindow },
                openGuide: { [weak app] in app?.showPermissionOnboarding(openWorkspaceOnFinish: false) }
            )
        case .clipboard:
            ClipSettings(controller: app.clip, hostWindow: { [weak app] in app?.settingsWindow }, embedded: true,
                         shortcut: keys.chords[.clipboard]?.display ?? "未设置", configureShortcut: { app.showShortcutSettings(for: .clipboard) })
                .onAppear { app.clip.refresh() }
        case .translation:
            PreferenceCard {
                PreferenceRow("划词翻译", detail: "在其他应用中选中文字，按快捷键查看译文。", icon: "text.cursor") {
                    Button(keys.errors[.selectionTranslation] ?? keys.chords[.selectionTranslation]?.display ?? "设置快捷键") {
                        app.showShortcutSettings(for: .selectionTranslation)
                    }
                }
                PreferenceRule()
                PreferenceSwitch(
                    title: "选中文字后显示翻译图标",
                    detail: "鼠标划选或双击选词后在光标旁显示快捷翻译按钮。",
                    icon: "character.bubble",
                    enabled: $app.selectionTranslationIcon
                )
                if app.selectionTranslationIcon && !AXIsProcessTrusted() {
                    PreferenceRule()
                    HStack(spacing: 8) {
                        Text("开启辅助功能权限后才能检测其他应用中选中的文字。")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.warningInk)
                        Spacer()
                        Button("打开辅助功能设置") { PermissionState.openAccessibilitySettings() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            TranslationSettings(manageServices: { app.settingsPage = PreferencePage.ai.rawValue })
        case .finder:
            FinderSettings()
        case .ai:
            AIServiceSettings()
        case .routing:
            RelayRoutingSettings(model: app.workspaceRelay, showsHeading: false, openSubscriptions: { app.showWorkspace(.proxy); WorkspaceDestination.sources.open(in: app) })
        case .data:
            PreferenceCard("本地存储概况") { LocalStorageOverview() }
            PreferenceCard("系统运行日志") {
                PreferenceRow("本地日志目录", detail: AppLog.defaultUserLogDirectory.path, icon: "doc.text.magnifyingglass") {
                    HStack(spacing: 6) {
                        Button("打开日志目录") {
                            NSWorkspace.shared.open(AppLog.ensureLogDirectory())
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        if FileManager.default.fileExists(atPath: AppLog.helperLogDirectory.path) {
                            Button("服务日志") {
                                NSWorkspace.shared.open(AppLog.helperLogDirectory)
                            }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                        }
                    }
                }
            }
            PreferenceCard {
                PreferenceRow("待办与笔记", detail: "支持导出备份，或打开本地 Markdown 与图床同步目录", icon: "square.and.arrow.up") {
                    HStack(spacing: 6) {
                        Button("打开图床目录") { app.organizer.openNotesVaultInFinder() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                        Button("导出…") { app.organizer.export(markdown: false) }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .accessibilityLabel("导出待办与笔记…")
                    }
                }
                PreferenceRule()
                PreferenceRow("剪贴板历史与片段", icon: "list.clipboard") {
                    Button("管理…") { app.showWorkspace(.clipboard) }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .accessibilityLabel("管理历史与片段…")
                        .disabled(!app.enabled(.clipboard))
                }
            }
            PreferenceCard {
                PreferenceRow("偏好设置", detail: "恢复外观、模块和快捷键，保留已有资料。", icon: "arrow.counterclockwise") {
                    Button("恢复默认…", action: app.reset)
                        .buttonStyle(HandworkDestructiveButtonStyle())
                        .accessibilityLabel("恢复默认偏好…")
                }
            }
        case .about:
            AboutSettings(enabledModules: app.modules.filter { !app.disabled.contains($0) }.map(moduleTitle)) {
                diagnosticCopySucceeded = $0
            }
        }
    }

    private func moduleTitle(_ name: String) -> String {
        name == ToolAction.translate.module ? PreferencePage.translation.rawValue : name
    }

    private var matchingShortcuts: [ToolAction] {
        let search = CommandSearch(shortcutQuery)
        guard !search.isEmpty else { return ToolAction.tools }
        return search.ranked(ToolAction.allCases) { action in
            WorkspaceCommand.tool(action).rank(in: search, shortcut: keys.chords[action]?.display)
        }
    }

    private func shortcutRow(_ action: ToolAction) -> some View {
        let chord = keys.chords[action]
        return VStack(alignment: .trailing, spacing: 0) {
            PreferenceRow(page == .shortcuts ? WorkspaceCommand.tool(action).title : action.title, icon: action.settingsSymbol) {
                HStack(spacing: 6) {
                    if !keys.usesDefault(for: action) {
                        Button {
                            stopRecording()
                            if keys.restoreDefault(for: action), !app.hotKeyEnabled(action) { keys.unregister(action) }
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                        .help("恢复默认快捷键（\(action.initial?.display ?? "未设置")）")
                        .accessibilityLabel("恢复「\(action.title)」的默认快捷键")
                    }
                    if recordingKey == action {
                        ChordRecorder(handle: { event in
                            if event.keyCode == 53 { stopRecording(); return }
                            guard let chord = KeyChord(event: event) else {
                                keys.errors[action] = "请同时按住 ⌃、⌥ 或 ⌘"
                                return
                            }
                            accept(chord, for: action)
                        }, detached: {
                            if recordingKey == action { stopRecording() }
                        })
                        .frame(width: 100, height: 28)
                        .background { ShortcutRecordingBackground() }
                    } else {
                        Button {
                            stopRecording()
                            priorShortcutError = keys.errors[action]
                            recordingKey = action
                            keys.recordBinding = { chord in accept(chord, for: action) }
                        } label: {
                            Group {
                                if let chord {
                                    HandworkKeycap(text: chord.display)
                                } else {
                                    Text("设置组合键")
                                        .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                                        .padding(.horizontal, 10).frame(height: 24)
                                        .background(HandworkStyle.surfaceElevated, in: Capsule())
                                        .overlay { Capsule().strokeBorder(HandworkStyle.strokeStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
                                }
                            }
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.title + "，" + (chord?.display ?? "设置组合键"))
                    }
                    Button {
                        stopRecording()
                        _ = keys.set(action, nil)
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("清除快捷键")
                    .accessibilityLabel("清除" + action.title + "快捷键")
                    .disabled(chord == nil && recordingKey != action && keys.errors[action] == nil)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            if let error = keys.errors[action] {
                Text(error).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk)
                    .padding(.trailing, 16).padding(.bottom, 9)
            } else if !app.enabled(action), chord != nil {
                Text("模块已关闭，启用后快捷键生效").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.trailing, 16).padding(.bottom, 9)
            }
        }
    }

    private func accept(_ chord: KeyChord, for action: ToolAction) {
        guard recordingKey == action else { return }
        if keys.set(action, chord) {
            priorShortcutError = nil
            stopRecording()
            keys.sync(app.hotKeyEnabled)
        }
    }

    private func stopRecording() {
        guard let action = recordingKey else { return }
        if keys.errors[action] != priorShortcutError { keys.errors[action] = priorShortcutError }
        priorShortcutError = nil
        recordingKey = nil
        keys.recordBinding = nil
    }
}

private struct SidebarPreferenceButton: View {
    let item: PreferencePage
    let selected: Bool
    let compact: Bool
    var showsBadge = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: item.symbol).frame(width: 18).accessibilityHidden(true)
                Text(item.rawValue).lineLimit(1).minimumScaleFactor(0.91)
                if showsBadge {
                    Spacer(minLength: 2)
                    Circle()
                        .fill(HandworkStyle.accent)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(HandworkSidebarRowStyle(selected: selected, compact: compact))
        .accessibilityLabel(item.rawValue)
        .accessibilityIdentifier("settings.nav." + String(describing: item))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension ToolAction {
    var settingsSymbol: String {
        if case .window(let command) = self { return command.settingsSymbol }
        return symbol
    }
}

private extension WindowCommand {
    var settingsGroupTitle: String {
        switch self {
        case .left, .right, .top, .bottom: "半屏"
        case .topLeft, .topRight, .bottomLeft, .bottomRight: "四分屏"
        case .leftThird, .leftTwoThirds, .middleThird, .rightTwoThirds, .rightThird: "三分屏"
        case .nextDisplay, .previousDisplay: "跨显示器"
        case .maximize, .center, .restore: "调整"
        }
    }

    var settingsSymbol: String {
        switch self {
        case .left: "rectangle.lefthalf.filled"
        case .right: "rectangle.righthalf.filled"
        case .top: "rectangle.tophalf.filled"
        case .bottom: "rectangle.bottomhalf.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .leftThird: "rectangle.leftthird.inset.filled"
        case .leftTwoThirds: "rectangle.lefthalf.inset.filled"
        case .middleThird: "rectangle.center.inset.filled"
        case .rightTwoThirds: "rectangle.righthalf.inset.filled"
        case .rightThird: "rectangle.rightthird.inset.filled"
        case .nextDisplay: "arrow.right.to.line"
        case .previousDisplay: "arrow.left.to.line"
        case .maximize: "arrow.up.left.and.arrow.down.right"
        case .center: "scope"
        case .restore: "arrow.uturn.backward"
        }
    }
}

private struct ShortcutRecordingBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        shape.fill(HandworkStyle.softAccent)
            .overlay {
                shape.strokeBorder(HandworkStyle.accent, lineWidth: 1.5)
                    .phaseAnimator(reduceMotion ? [true] : [true, false]) { border, bright in
                        border.opacity(bright ? 1 : 0.45)
                    } animation: { _ in .easeInOut(duration: 0.95) }
            }
            .accessibilityHidden(true)
    }
}

struct SettingsDiagnostics {
    static let appVersion: String = {
        let bundle = Bundle.main
        let key = "CFBundleShortVersionString"
        if bundle.bundleIdentifier == "com.tiwei.puar", bundle.bundleURL.pathExtension == "app",
           let version = bundle.object(forInfoDictionaryKey: key) as? String {
            return version
        }
        #if DEBUG
        // SwiftPM 调试和界面测试没有正式应用包，读取打包时使用的同一份版本信息。
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Info.plist")
        if let data = try? Data(contentsOf: plist),
           let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let version = info[key] as? String { return version }
        #endif
        return "—"
    }()
    static let systemVersion: String = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }()
    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "未知"
        #endif
    }

    static func copy(enabledModules: [String], permissions: PermissionState, to board: NSPasteboard = .general) -> Bool {
        let modules = enabledModules.isEmpty ? "无" : enabledModules.joined(separator: "、")
        let helperStatus = RelayHelperClient.shared.status(timeout: 0.3).badgeText
        let report = """
        Puar 版本：\(appVersion)
        运行系统：\(systemVersion)
        运行架构：\(architecture)
        已启用模块：\(modules)
        屏幕与系统声音：\(permissions.screenGrant.label)
        麦克风：\(permissions.microphoneGrant.label)
        辅助功能：\(permissions.accessibilityGrant.label)
        免密授权服务：\(helperStatus)
        运行日志目录：\(AppLog.defaultUserLogDirectory.path)
        服务日志目录：\(AppLog.helperLogDirectory.path)
        """
        board.clearContents()
        return board.setString(report, forType: .string)
    }
}

private struct AboutSettings: View {
    let enabledModules: [String]
    let didCopy: (Bool) -> Void
    @ObservedObject private var updater = AppUpdater.shared
    private var installing: Bool {
        if case .installing = updater.state { return true }
        return false
    }

    var body: some View {
        HandworkCard(padding: 18) {
            HStack(spacing: 16) {
                HandworkBrandMark(size: 58)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 9) {
                        Text(PuarBrand.name).font(HandworkStyle.pageTitle).foregroundStyle(HandworkStyle.textPrimary)
                        HandworkBadge(text: "版本 " + SettingsDiagnostics.appVersion, tone: .accent)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        PreferenceCard("软件更新") {
            updateStatusRow
            PreferenceRule()
            PreferenceSwitch(title: "启动时自动检查更新",
                             icon: "arrow.triangle.2.circlepath", enabled: $updater.autoCheckEnabled)
            PreferenceRule()
            PreferenceSwitch(title: "接收预发布版本", detail: "包含尚在测试的版本",
                             icon: "sparkles", enabled: $updater.includePrerelease)
                .disabled(installing)
        }
        PreferenceCard("系统与架构") {
            PreferenceRow("运行系统", detail: "支持 macOS 15 或更高版本", icon: "macwindow") {
                Text(SettingsDiagnostics.systemVersion)
            }
            PreferenceRule()
            PreferenceRow("运行架构", icon: "cpu") { Text(SettingsDiagnostics.architecture) }
            PreferenceRule()
            credit("GitHub 开源仓库", detail: AppUpdater.repositorySlug + " · MIT", url: AppUpdater.repositoryURL)
        }
        .font(HandworkStyle.bodyFont).monospacedDigit().foregroundStyle(HandworkStyle.textSecondary)
        PreferenceCard("开源致谢") {
            credit("BetterDisplay", detail: "亮度调节的交互参考", url: URL(string: "https://github.com/waydabber/BetterDisplay")!)
            PreferenceRule()
            credit("m1ddc", detail: "外接显示器通信参考 · MIT", url: URL(string: "https://github.com/waydabber/m1ddc")!)
            PreferenceRule()
            credit("Mihomo", detail: "内置代理核心 · GPL-3.0", url: URL(string: "https://github.com/MetaCubeX/mihomo/tree/v1.19.34")!)
            PreferenceRule()
            credit("LocalSend", detail: "局域网快传体验参考 · MIT", url: URL(string: "https://github.com/localsend/localsend")!)
        }
        Button {
            didCopy(SettingsDiagnostics.copy(enabledModules: enabledModules, permissions: .current()))
        } label: {
            Label("复制诊断信息", systemImage: "doc.on.doc")
        }
        .buttonStyle(HandworkSecondaryButtonStyle())
        .help("复制 Puar 版本、系统、运行架构、已启用模块与权限状态")
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updater.state {
        case .idle:
            PreferenceRow("检查更新", icon: "arrow.down.circle") {
                Button("立即检查") {
                    Task { await updater.checkForUpdates() }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }
        case .checking:
            PreferenceRow("正在检查更新…", icon: "arrow.down.circle") {
                ProgressView().controlSize(.small)
            }
        case .upToDate:
            PreferenceRow("已是最新版本", icon: "checkmark.circle") {
                Button("重新检查") {
                    Task { await updater.checkForUpdates() }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }
        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                PreferenceRow("发现新版本 \(release.tagName)",
                              detail: release.assetURL == nil ? "请在发行页查看安装方式" : (release.isPrerelease ? "预发布版本" : "正式版本"),
                              icon: "arrow.down.circle.fill") {
                    HStack(spacing: 6) {
                        Link("发行页", destination: release.htmlURL)
                            .buttonStyle(HandworkSecondaryButtonStyle())
                        if release.assetURL != nil {
                            Button("下载更新") { updater.startDownload(release: release) }
                                .buttonStyle(HandworkPrimaryButtonStyle())
                        }
                    }
                }
                if !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(release.notes.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(5)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
            }
        case .downloading(let release, let progress, let received, let total):
            VStack(alignment: .leading, spacing: 8) {
                PreferenceRow("正在下载 \(release.tagName)",
                              detail: total > 0 ? "\(TransferFormatter.byteCount(received)) / \(TransferFormatter.byteCount(total))"
                                  : "已下载 \(TransferFormatter.byteCount(received))",
                              icon: "arrow.down.circle") {
                    Button("取消") { updater.cancelDownload() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                }
                ProgressView(value: total > 0 ? progress : nil)
                    .progressViewStyle(.linear)
                    .tint(HandworkStyle.accent)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        case .readyToInstall(let release, let file):
            let diskImage = file.pathExtension.lowercased() == "dmg"
            PreferenceRow("\(release.tagName) 已下载",
                          detail: diskImage ? "打开后将 Puar 拖到“应用程序”" : nil,
                          icon: "checkmark.seal.fill") {
                Button(diskImage ? "打开安装包" : "安装并重启") { updater.installDownloadedUpdate() }
                    .buttonStyle(HandworkPrimaryButtonStyle())
            }
        case .installing(let status):
            PreferenceRow("正在安装更新", detail: status, icon: "gearshape.2") {
                ProgressView().controlSize(.small)
            }
        case .failed(let message):
            PreferenceRow("更新未完成", detail: message, icon: "exclamationmark.triangle") {
                Button("重试") {
                    Task { await updater.retry() }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }
        }
    }

    private func credit(_ name: String, detail: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                Text(name).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                Spacer(minLength: 4)
                Text(detail).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                Image(systemName: "arrow.up.right").font(HandworkStyle.micro).foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开 " + name + " 项目")
    }
}

private struct AppearanceChoice: View {
    let name: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                GeometryReader { box in
                    ZStack(alignment: .leading) {
                        miniature(dark: name == "深色")
                        if name == "跟随系统" {
                            miniature(dark: true).mask(alignment: .trailing) {
                                Rectangle().frame(width: box.size.width / 2)
                            }
                        }
                    }
                }
                .frame(width: 72, height: 46)
                .clipShape(HandworkStyle.shape(HandworkStyle.Radius.button))
                .overlay { HandworkStyle.shape(HandworkStyle.Radius.button).strokeBorder(HandworkStyle.strokeStrong) }
                .padding(2.5)
                .overlay {
                    HandworkStyle.shape(HandworkStyle.Radius.field)
                        .strokeBorder(selected ? HandworkStyle.accent : Color.clear, lineWidth: 2)
                }
                Text(name)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func miniature(dark: Bool) -> some View {
        let rail = dark ? Color(white: 0.20) : Color(white: 0.97)
        let canvas = dark ? Color(white: 0.15) : Color(white: 0.91)
        let line = dark ? Color(white: 0.32) : Color(white: 0.8)
        return GeometryReader { box in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(HandworkStyle.accent.opacity(0.85)).frame(height: 4)
                    Capsule().fill(line).frame(height: 3)
                    Capsule().fill(line).frame(height: 3)
                }
                .padding(.horizontal, 4)
                .frame(width: max(16, box.size.width * 0.28), height: box.size.height)
                .background(rail)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(rail).frame(height: 9)
                    RoundedRectangle(cornerRadius: 2).fill(rail).frame(height: 6)
                }
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvas)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ChordRecorder: NSViewRepresentable {
    var handle: (NSEvent) -> Void
    var detached: () -> Void
    final class Input: NSTextField {
        var handle: ((NSEvent) -> Void)?
        var detached: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { handle?(event) }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }; handle?(event); return true
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:nil)
            NotificationCenter.default.addObserver(self,selector:#selector(resigned),name:NSWindow.didResignKeyNotification,object:window)
            DispatchQueue.main.async { [weak self,weak window] in
                guard let self, self.window === window else { return }
                window?.makeFirstResponder(self)
            }
        }
        @objc private func resigned() { detached?() }
    }
    func makeNSView(context:Context) -> Input {
        let field = Input(labelWithString: "请按组合键…")
        field.alignment = .center
        field.font = .systemFont(ofSize: 12, weight: .semibold)
        field.textColor = HandworkStyle.nsInkAccent
        field.handle = handle
        field.detached = detached
        field.setAccessibilityLabel("录入组合键")
        return field
    }
    func updateNSView(_ nsView:Input,context:Context) { nsView.handle = handle; nsView.detached = detached }
}
