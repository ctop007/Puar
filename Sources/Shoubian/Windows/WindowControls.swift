import AppKit
import ApplicationServices
import SwiftUI

struct WindowWorkspaceView: View {
    @ObservedObject var manager: WindowManager
    @ObservedObject var keys: Shortcuts
    let openSettings: () -> Void
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if trusted {
                    HandworkBadge(text: "辅助功能已授权", icon: "checkmark.circle.fill", tone: .accent)
                } else {
                    HandworkStatusBanner(tone: .warning, icon: "accessibility",
                                         message: "允许「Puar」使用辅助功能，即可移动和调整其他应用的窗口。",
                                         actionTitle: "打开系统设置…", action: PermissionState.openAccessibilitySettings)
                }
                WindowOptions(manager: manager)
                ForEach(windowLayoutGroups.dropLast(2), id: \.0) { title, commands in
                    layoutGroup(title, commands)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(windowLayoutGroups.suffix(2), id: \.0) { title, commands in
                            layoutGroup(title, commands).frame(minWidth: rowWidth(commands.count) + 28)
                        }
                    }
                    VStack(spacing: 14) {
                        ForEach(windowLayoutGroups.suffix(2), id: \.0) { title, commands in
                            layoutGroup(title, commands)
                        }
                    }
                }
                Button("窗口管理快捷键…", action: openSettings)
                    .buttonStyle(HandworkSecondaryButtonStyle())
            }
            .padding(.horizontal, 1).padding(.bottom, 4)
        }
        .onAppear { trusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    private func rowWidth(_ count: Int) -> CGFloat {
        CGFloat(count) * 90 + CGFloat(count - 1) * 8
    }

    private func layoutGroup(_ title: String, _ commands: [WindowCommand]) -> some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(title: title)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tiles(commands) }.frame(minWidth: rowWidth(commands.count))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) { tiles(commands) }
                }
            }
        }
    }

    private func tiles(_ commands: [WindowCommand]) -> some View {
        ForEach(commands, id: \.self) { command in
            WindowLayoutTile(command: command, chord: keys.chords[.window(command)],
                             error: keys.errors[.window(command)], openSettings: openSettings)
        }
    }
}

private let windowLayoutGroups = Array(zip(["半屏", "四分屏", "三分屏", "跨显示器", "调整"], WindowCommand.groups))

struct WindowOptions: View {
    @ObservedObject var manager: WindowManager
    @State private var runningApps: [NSRunningApplication] = []

    var body: some View {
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
                        Label("添加应用", systemImage: "plus").labelStyle(.titleAndIcon)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityLabel("添加忽略的应用")
                }
                ForEach(manager.ignored.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending },
                        id: \.key) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: "app.dashed").accessibilityHidden(true)
                        Text(entry.value).lineLimit(1)
                        Spacer()
                        Button("取消忽略") { manager.include(entry.key) }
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

private struct WindowLayoutTile: View {
    let command: WindowCommand
    let chord: KeyChord?
    let error: String?
    let openSettings: () -> Void
    @State private var hovered = false
    @State private var showError = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        Button {
            if error != nil { showError = true } else { openSettings() }
        } label: {
            VStack(spacing: 6) {
                WindowLayoutGlyph(command: command).frame(width: 55, height: 32)
                Text(command.title).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
                if error != nil {
                    HandworkBadge(text: "快捷键异常", icon: "exclamationmark.triangle.fill", tone: .warning)
                        .frame(height: 18)
                } else if let chord {
                    HandworkKeycap(text: chord.display)
                } else {
                    Text("未设置").font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                        .frame(height: 18)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: shape)
            .overlay {
                shape.strokeBorder(hovered ? HandworkStyle.accent : HandworkStyle.stroke,
                                   lineWidth: HandworkStyle.hairline(scale))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(error ?? "设置「\(command.title)」的快捷键")
        .accessibilityLabel(command.title)
        .accessibilityValue(error ?? chord?.display ?? "未设置快捷键")
        .popover(isPresented: $showError) {
            if let error {
                HandworkStatusBanner(tone: .warning, message: error, actionTitle: "快捷键设置") {
                    showError = false
                    openSettings()
                }.padding(8).frame(width: 300)
            }
        }
    }
}

struct WindowCommandMenu: View {
    @ObservedObject var model: MenuPanel
    @ObservedObject var manager: WindowManager
    @ObservedObject var keys: Shortcuts

    var body: some View {
        let app = model.prior
        let ignored = manager.ignored[app?.bundleIdentifier ?? ""] != nil
        VStack(alignment: .leading, spacing: 3) {
            Button(action: model.escape) {
                Label("窗口管理", systemImage: "chevron.left")
            }
            .buttonStyle(.plain).accessibilityLabel("返回工具箱").padding(.bottom, 4)
            ForEach(WindowCommand.groups, id: \.self) { group in
                HandworkDivider()
                ForEach(group, id: \.self) { command in
                    WindowCommandRow(command: command, chord: keys.chords[.window(command)],
                                     error: keys.errors[.window(command)]) {
                        model.close()
                        manager.perform(command, on: app)
                    }
                    .disabled(ignored || app == nil || (command.changesDisplay && NSScreen.screens.count < 2))
                }
            }
            HandworkDivider()
            HStack(spacing: 6) {
                if let app, let id = app.bundleIdentifier {
                    let name = app.localizedName ?? id
                    let title = (ignored ? "取消忽略" : "忽略") + "“" + name + "”"
                    Button {
                        if ignored { manager.include(id) } else { manager.ignore(app) }
                    } label: {
                        Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle()).help(title)
                }
                Spacer(minLength: 0)
                Button("窗口管理设置…") {
                    model.close(restore: false)
                    model.app?.showSettings(page: "窗口管理")
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            }
            .controlSize(.small).padding(.top, 5)
        }
    }
}

private struct WindowCommandRow: View {
    let command: WindowCommand
    let chord: KeyChord?
    let error: String?
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        Button(action: action) {
            HStack(spacing: 9) {
                WindowLayoutGlyph(command: command).frame(width: 24, height: 15)
                Text(command.title).font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 4)
                if let error {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(HandworkStyle.warningInk)
                        .help(error).accessibilityLabel(error)
                } else if let chord {
                    HandworkKeycap(text: chord.display)
                }
            }
            .foregroundStyle(hovered && enabled ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
            .padding(.horizontal, 7).frame(height: 24)
            .background(hovered && enabled ? HandworkStyle.softAccent : .clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.opacity(enabled ? 1 : 0.50)
        .accessibilityLabel(command.title).accessibilityValue(error ?? chord?.display ?? "")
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
                var image = context.resolve(Image(systemName: name))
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
                symbol(toRight ? "arrow.right" : "arrow.left", in: target.insetBy(dx: width * 0.18, dy: target.height * 0.2),
                       color: HandworkStyle.onAccent)
            } else if command == .restore {
                let rear = CGRect(x: area.minX, y: area.minY, width: area.width * 0.77, height: area.height * 0.76)
                pane(rear)
                let front = rear.offsetBy(dx: area.width - rear.width, dy: area.height - rear.height)
                pane(front, active: true)
                symbol("arrow.uturn.backward", in: front.insetBy(dx: front.width * 0.24, dy: front.height * 0.18),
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
