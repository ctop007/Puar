import AppKit
import ApplicationServices
import SwiftUI

struct WindowWorkspaceView: View {
    @ObservedObject var manager: WindowManager
    @ObservedObject var keys: Shortcuts
    let openSettings: (WindowCommand?) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowOptions(manager: manager)
                HandworkCard(padding: 14) {
                    VStack(spacing: 12) {
                        HandworkSectionHeader(title: "布局快捷键") {
                            Button("管理…") { openSettings(nil) }
                                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                                .accessibilityLabel("窗口管理快捷键…")
                        }
                        WindowLayoutGrid(keys: keys, mode: .shortcuts) { openSettings($0) }
                    }
                }
            }
            .padding(.horizontal, 1).padding(.bottom, 4)
        }
    }
}

struct WindowOptions: View {
    @ObservedObject var manager: WindowManager
    @State private var runningApps: [NSRunningApplication] = []
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !trusted {
                HandworkStatusBanner(tone: .warning, icon: "accessibility",
                                     message: "允许 Puar 使用辅助功能，才能调整其他应用的窗口。",
                                     actionTitle: "打开系统设置…", action: PermissionState.openAccessibilitySettings)
            }
            options
        }
        .onAppear { trusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    private var options: some View {
        HandworkCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                PreferenceSwitch(title: "拖动以对齐窗口", enabled: $manager.dragEnabled)
                PreferenceRule()
                PreferenceSwitch(title: "取消对齐时恢复原始尺寸", enabled: $manager.restoreOnDrag)
                    .disabled(!manager.dragEnabled)
                PreferenceRule()
                PreferenceRow("忽略的应用") {
                    Menu {
                        let available = runningApps.filter { manager.ignored[$0.bundleIdentifier ?? ""] == nil }
                        if available.isEmpty { Text("没有可添加的运行中应用") }
                        ForEach(available, id: \.processIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "") { manager.ignore(app) }
                        }
                    } label: {
                        HandworkLabel("添加应用", icon: "plus", size: 12).labelStyle(.titleAndIcon)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityLabel("添加忽略的应用")
                }
                ForEach(manager.ignored.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending },
                        id: \.key) { entry in
                    HStack(spacing: 8) {
                        HandworkIcon("square-dashed", size: 13.5).accessibilityHidden(true)
                        Text(verbatim: entry.value).lineLimit(1).truncationMode(.middle).help(entry.value)
                        Spacer()
                        Button("取消忽略") { manager.include(entry.key) }
                            .accessibilityLabel("取消忽略“\(entry.value)”")
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.horizontal, 16).padding(.bottom, 9)
                }
            }
        }
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications).receive(on: RunLoop.main)) { apps in
            var seen = Set<String>()
            runningApps = apps.filter { app in
                guard app.activationPolicy == .regular, app != .current, !app.isTerminated,
                      let id = app.bundleIdentifier else { return false }
                return seen.insert(id).inserted
            }.sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
        }
    }
}

/// 工作台配置快捷键，菜单栏直接执行。两处共用布局和按键顺序。
struct WindowLayoutGrid: View {
    enum Mode: Equatable {
        case shortcuts
        case menu(displays: Int, hasHistory: Bool)

        var compact: Bool { self != .shortcuts }

        func issue(for command: WindowCommand) -> WindowCommandIssue? {
            guard case let .menu(displays, hasHistory) = self else { return nil }
            if command.changesDisplay && displays < 2 { return .oneScreen }
            if command == .restore && !hasHistory { return .noOriginal }
            return nil
        }
    }

    static let groups: [(String, [WindowCommand])] = [
        ("半屏", WindowCommand.groups[0]), ("四分屏", WindowCommand.groups[1]), ("三分屏", WindowCommand.groups[2]),
        ("跨屏", [.previousDisplay, .nextDisplay]), ("调整", WindowCommand.groups[4])
    ]

    @ObservedObject var keys: Shortcuts
    let mode: Mode
    let select: (WindowCommand) -> Void
    @FocusState private var focused: WindowCommand?
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        VStack(spacing: mode.compact ? 7 : 10) {
            ForEach(Self.groups, id: \.0) { title, commands in
                let keyRow = commands.contains { keys.chords[.window($0)] != nil }
                HStack(spacing: mode.compact ? 6 : 8) {
                    if !mode.compact {
                        Text(title).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            .frame(width: 44, alignment: .leading).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(commands, id: \.self) { command in
                        let disabled = mode.issue(for: command)
                        let key = ToolAction.window(command)
                        WindowLayoutTile(command: command, compact: mode.compact, reserveKey: keyRow,
                                         chord: keys.chords[key], error: keys.errors[key], issue: disabled,
                                         focused: focused == command, action: { select(command) })
                            .disabled(disabled != nil)
                            .focused($focused, equals: command)
                    }
                }
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            guard let focused, press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
            if press.key == .return {
                if press.phase == .down, mode.issue(for: focused) == nil { select(focused) }
                return .handled
            }
            let horizontal = (press.key == .leftArrow ? -1 : press.key == .rightArrow ? 1 : 0) * (direction == .rightToLeft ? -1 : 1)
            let vertical = press.key == .upArrow ? -1 : press.key == .downArrow ? 1 : 0
            if let command = Self.neighbor(of: focused, horizontal: horizontal, vertical: vertical, mode: mode) {
                self.focused = command
            }
            return .handled
        }
    }

    // 按相对横向位置在长短不同的行间移动，整行不可用时直接跳过。
    static func neighbor(of command: WindowCommand, horizontal: Int, vertical: Int, mode: Mode) -> WindowCommand? {
        guard let row = groups.firstIndex(where: { $0.1.contains(command) }),
              let index = groups[row].1.firstIndex(of: command) else { return nil }
        if horizontal != 0 {
            let next = index + horizontal
            guard groups[row].1.indices.contains(next) else { return nil }
            let result = groups[row].1[next]
            return mode.issue(for: result) == nil ? result : nil
        }
        guard vertical != 0 else { return nil }
        let column = (Double(index) + 0.5) / Double(groups[row].1.count)
        var next = row + vertical
        while groups.indices.contains(next) {
            let cells = groups[next].1
            let match = Int(column * Double(cells.count))
            let enabled = cells.indices.filter { mode.issue(for: cells[$0]) == nil }
            if let hit = enabled.min(by: { abs($0 - match) < abs($1 - match) }) { return cells[hit] }
            next += vertical
        }
        return nil
    }
}

private struct WindowLayoutTile: View {
    let command: WindowCommand
    let compact: Bool
    let reserveKey: Bool
    let chord: KeyChord?
    let error: String?
    let issue: WindowCommandIssue?
    let focused: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(compact ? HandworkStyle.Radius.button : HandworkStyle.Radius.field)
        let active = (hovered || focused) && issue == nil
        let title = WorkspaceCommand.tool(.window(command)).title
        Button(action: action) {
            VStack(spacing: compact ? 3 : 5) {
                WindowLayoutGlyph(command: command).frame(width: compact ? 30 : 40, height: compact ? 18 : 24)
                Text(command.title).font(.system(size: compact ? 11.5 : 12, weight: .medium))
                    .lineLimit(1).monospacedDigit().foregroundStyle(active ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                if reserveKey {
                    Group {
                        if let chord, error == nil {
                            ViewThatFits(in: .horizontal) {
                                HandworkKeycap(text: chord.display)
                                Text(verbatim: chord.display).font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                                    .lineLimit(1).minimumScaleFactor(0.78).padding(.horizontal, 3)
                                    .background(HandworkStyle.textSecondary.opacity(0.065), in: HandworkStyle.shape(4))
                            }
                        } else { Color.clear }
                    }.frame(height: 16)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.vertical, compact ? 6 : 7)
            .background(active ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: shape)
            .overlay {
                shape.strokeBorder(active ? HandworkStyle.accent : HandworkStyle.stroke, lineWidth: focused ? 1.5 : HandworkStyle.hairline(scale))
            }
            .overlay(alignment: .topTrailing) {
                if error != nil {
                    HandworkIcon("circle-alert", size: 11).foregroundStyle(HandworkStyle.warningInk)
                        .padding(4)
                } else if active && !compact {
                    HandworkIcon(chord == nil ? "plus" : "pencil", size: 10.5).foregroundStyle(HandworkStyle.inkAccent)
                        .padding(5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .focusEffectDisabled()
        .help(issue?.rawValue ?? error ?? (compact ? title : "设置「\(title)」的快捷键"))
        .accessibilityLabel(command.title)
        .accessibilityValue(issue?.rawValue ?? error ?? chord?.display ?? (compact ? "" : "未设置快捷键"))
        .accessibilityHint(compact ? title : "设置「\(title)」的快捷键")
    }
}

struct WindowCommandMenu: View {
    @ObservedObject var model: MenuPanel
    @ObservedObject var manager: WindowManager
    @ObservedObject var keys: Shortcuts
    @State private var displays = NSScreen.screens.count

    var body: some View {
        let app = model.prior
        let ignored = manager.ignored[app?.bundleIdentifier ?? ""] != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: model.escape) {
                    HandworkLabel("窗口管理", icon: "chevron-left", size: 12.5, weight: .semibold)
                }
                .buttonStyle(.plain).accessibilityLabel(model.backLabel).fixedSize()
                Spacer(minLength: 0)
                if let app {
                    Text(verbatim: app.localizedName ?? app.bundleIdentifier ?? "")
                        .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1).truncationMode(.middle).help(app.localizedName ?? "")
                }
            }
            if let app, !app.isTerminated, !app.isHidden {
                if ignored {
                    HandworkStatusBanner(message: "已忽略此应用的窗口")
                } else if app != .current && !AXIsProcessTrusted() {
                    HandworkStatusBanner(tone: .warning, icon: "accessibility", message: "需要辅助功能权限",
                                         actionTitle: "打开系统设置…") {
                        model.close(restore: false)
                        PermissionState.openAccessibilitySettings()
                    }
                } else {
                    WindowLayoutGrid(keys: keys, mode: .menu(displays: displays, hasHistory: manager.hasHistory(in: app))) { command in
                        model.close()
                        manager.perform(command, on: app)
                    }
                }
            } else {
                HandworkStatusBanner(message: WindowCommandIssue.noWindow.rawValue)
            }
            HandworkDivider()
            HStack(spacing: 6) {
                if let app, !app.isTerminated, let id = app.bundleIdentifier {
                    let name = app.localizedName ?? id
                    let title = (ignored ? "取消忽略" : "忽略") + "“" + name + "”"
                    Button {
                        if ignored { manager.include(id) } else { manager.ignore(app) }
                    } label: {
                        Text(ignored ? "取消忽略" : "忽略此应用").lineLimit(1)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle()).help(title).accessibilityLabel(title)
                }
                Spacer(minLength: 0)
                Button("窗口管理设置…") {
                    model.close(restore: false)
                    model.app?.showSettings(page: "窗口管理")
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            }
            .controlSize(.small)
        }
        .onChange(of: ignored) { model.resizeToContent() }
        .onChange(of: keys.chords) { model.resizeToContent() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = NSScreen.screens.count
        }
    }
}

private struct WindowLayoutGlyph: View {
    let command: WindowCommand
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { context, size in
            let line = max(HandworkStyle.hairline(scale), size.height / 27)
            let area = CGRect(origin: .zero, size: size).insetBy(dx: line, dy: line)
            let radius = max(2, area.height * 0.13)
            func pane(_ rect: CGRect, active: Bool = false) {
                let path = Path(roundedRect: rect, cornerRadius: min(radius, rect.height * 0.2))
                if active {
                    context.fill(path, with: .linearGradient(Gradient(colors: [HandworkStyle.accent.opacity(0.72), HandworkStyle.accent]),
                                                             startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                } else {
                    context.fill(path, with: .color(HandworkStyle.surface))
                    context.stroke(path, with: .color(HandworkStyle.strokeStrong), lineWidth: line)
                }
            }
            func symbol(_ name: String, in rect: CGRect, color: Color) {
                var image = context.resolve(Lucide.image(name, size: max(8, min(rect.width, rect.height)), weight: .semibold, exactCanvas: true))
                image.shading = .color(color)
                context.draw(image, in: rect)
            }
            if command.changesDisplay {
                let width = area.width * 0.46
                let left = CGRect(x: area.minX, y: area.height * 0.2, width: width, height: area.height * 0.62)
                let right = left.offsetBy(dx: area.width - width, dy: 0)
                let toRight = command == .nextDisplay
                pane(left, active: !toRight)
                pane(right, active: toRight)
                let target = toRight ? right : left
                symbol(toRight ? "arrow-right" : "arrow-left", in: target.insetBy(dx: width * 0.18, dy: target.height * 0.2),
                       color: HandworkStyle.onAccent)
            } else if command == .restore {
                let rear = CGRect(x: area.minX, y: area.minY, width: area.width * 0.77, height: area.height * 0.76)
                pane(rear)
                let front = rear.offsetBy(dx: area.width - rear.width, dy: area.height - rear.height)
                pane(front, active: true)
                symbol("undo-2", in: front.insetBy(dx: front.width * 0.24, dy: front.height * 0.18),
                       color: HandworkStyle.onAccent)
            } else {
                pane(area)
                let inset = max(line, size.height * 0.085)
                let screen = area.insetBy(dx: inset, dy: inset)
                let window = screen.insetBy(dx: screen.width * 0.22, dy: screen.height * 0.21)
                if let destination = command.destination(for: window, screens: [screen], original: nil) {
                    pane(destination, active: true)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
