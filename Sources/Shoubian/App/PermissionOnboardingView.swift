import AppKit
import AVFoundation
import SwiftUI

/// 权限引导偏好存储与首次启动判断逻辑。
enum PermissionOnboardingStore {
    static let autoShowKey = "permissions.onboarding.autoShow"
    static let completedOnceKey = "permissions.onboarding.completedOnce"

    static func autoShowEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoShowKey) as? Bool ?? true
    }

    static func setAutoShow(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: autoShowKey)
    }

    static func hasCompletedOnce(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedOnceKey)
    }

    static func markCompletedOnce(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedOnceKey)
    }

    static func shouldShowOnLaunch(state: PermissionState, defaults: UserDefaults = .standard) -> Bool {
        state.missingCount > 0 && autoShowEnabled(in: defaults)
    }
}

/// 分步权限引导步骤定义。
enum PermissionGuideStep: Int, CaseIterable, Identifiable {
    case accessibility = 0
    case screenCapture = 1
    case microphone = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .accessibility: "辅助功能"
        case .screenCapture: "屏幕与系统声音"
        case .microphone: "麦克风"
        }
    }

    var shortTitle: String {
        switch self {
        case .accessibility: "辅助功能"
        case .screenCapture: "屏幕录制"
        case .microphone: "麦克风"
        }
    }

    var icon: String {
        switch self {
        case .accessibility: "hand.raised.fill"
        case .screenCapture: "display"
        case .microphone: "mic.fill"
        }
    }

    var summary: String {
        switch self {
        case .accessibility: "用于划词翻译、直接粘贴和排列窗口。"
        case .screenCapture: "用于截图、取字、屏幕翻译和录制画面与系统声音。"
        case .microphone: "用于录音和录屏解说。仅录系统声音时可跳过。"
        }
    }

    func instructions(for state: PermissionState) -> [String] {
        guard !isGranted(in: state) else { return [] }
        switch self {
        case .accessibility:
            return ["打开系统设置，在「辅助功能」中找到 Puar 并打开开关。",
                    "如果列表里没有 Puar，可从访达将它拖入列表。"]
        case .screenCapture:
            return ["在「录屏与系统录音」中允许 Puar 录制屏幕。",
                    "如果系统提示重新打开，请先保存手头的工作。"]
        case .microphone:
            switch state.microphone {
            case .notDetermined: return ["点击「请求麦克风权限」，在系统提示中选择「允许」。"]
            case .restricted: return ["这台 Mac 限制了麦克风权限，可联系管理员或先跳过。"]
            default: return ["打开系统设置，在「麦克风」中允许 Puar 使用麦克风。"]
            }
        }
    }

    /// 从当前步骤向后查找，手动跳过最后一项时允许回到前面的未授权项。
    func nextMissing(in state: PermissionState) -> Self? {
        let steps = Self.allCases
        return steps.first { $0.rawValue > rawValue && !$0.isGranted(in: state) }
            ?? steps.first { $0 != self && !$0.isGranted(in: state) }
    }

    func grant(in state: PermissionState) -> PermissionState.Grant {
        switch self {
        case .accessibility: state.accessibilityGrant
        case .screenCapture: state.screenGrant
        case .microphone: state.microphoneGrant
        }
    }

    func isGranted(in state: PermissionState) -> Bool {
        grant(in: state) == .allowed
    }
}

/// 独立的权限分步引导面板：启动缺失权限时弹出，逐步引导开启权限并集成开机自启动设置。
struct PermissionOnboardingView: View {
    static let preferredSize = NSSize(width: 580, height: 540)
    let window: () -> NSWindow?
    var read: () -> PermissionState = PermissionState.current
    var defaults: UserDefaults = .standard
    let onFinish: () -> Void

    @ObservedObject private var login = LaunchAtLoginManager.shared
    @State private var state: PermissionState
    @State private var currentStep: PermissionGuideStep
    @State private var requestingMicrophone = false
    @State private var autoShowOnLaunch: Bool
    @State private var autoAdvanceTask: Task<Void, Never>?
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        window: @escaping () -> NSWindow?,
        read: @escaping () -> PermissionState = PermissionState.current,
        defaults: UserDefaults = .standard,
        onFinish: @escaping () -> Void
    ) {
        self.window = window
        self.read = read
        self.defaults = defaults
        self.onFinish = onFinish
        let initial = read()
        _state = State(initialValue: initial)
        _currentStep = State(initialValue: PermissionGuideStep.allCases.first { !$0.isGranted(in: initial) } ?? .accessibility)
        _autoShowOnLaunch = State(initialValue: PermissionOnboardingStore.autoShowEnabled(in: defaults))
    }

    private var grantedCount: Int {
        PermissionGuideStep.allCases.filter { $0.isGranted(in: state) }.count
    }

    private var allGranted: Bool {
        state.missingCount == 0
    }

    private var nextMissingStep: PermissionGuideStep? { currentStep.nextMissing(in: state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection
            stepNavigationBar
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if allGranted {
                        allReadyCard
                    } else {
                        activeStepCard(currentStep)
                    }
                    launchAtLoginCard
                }
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            footerSection
        }
        .padding(.horizontal, 20)
        .padding(.top, 10).padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .tint(HandworkStyle.accent)
        .onAppear { login.refresh() }
        .onDisappear { autoAdvanceTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
        .modifier(ObservePermissionChanges(window: window) {
            updatePermissions(read())
        })
    }

    private var headerSection: some View {
        HStack(spacing: 14) {
            HandworkBrandMark(size: 46)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(PermissionOnboardingStore.hasCompletedOnce(in: defaults) ? "完善系统权限" : "欢迎使用 " + PuarBrand.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                    HandworkBadge(
                        text: allGranted ? "全部就绪" : "已完成 \(grantedCount) / 3",
                        tone: allGranted ? .accent : .warning,
                        dot: true
                    )
                }
                Text(allGranted ? "需要调整时，可在系统设置中管理权限。" : "按需开启，稍后也能在 Puar 设置中调整。")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var stepNavigationBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HandworkStyle.stroke)
                    Capsule()
                        .fill(HandworkStyle.accent)
                        .frame(width: geo.size.width * CGFloat(grantedCount) / CGFloat(PermissionGuideStep.allCases.count))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: grantedCount)
                }
            }
            .frame(height: 5)

            HStack(spacing: 8) {
                ForEach(PermissionGuideStep.allCases) { step in
                    let granted = step.isGranted(in: state)
                    let selected = !allGranted && currentStep == step
                    Button {
                        autoAdvanceTask?.cancel()
                        currentStep = step
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(granted ? HandworkStyle.accent : (selected ? HandworkStyle.softAccent : HandworkStyle.canvas))
                                    .frame(width: 20, height: 20)
                                if granted {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(HandworkStyle.onAccent)
                                } else {
                                    Text("\(step.rawValue + 1)")
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                                }
                            }
                            Text(step.shortTitle)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? HandworkStyle.inkAccent : (granted ? HandworkStyle.textPrimary : HandworkStyle.textSecondary))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(selected ? HandworkStyle.softAccent : HandworkStyle.surface, in: HandworkStyle.shape(10))
                        .overlay {
                            HandworkStyle.shape(10).strokeBorder(
                                selected ? HandworkStyle.accent.opacity(0.6) : (granted ? HandworkStyle.accent.opacity(0.28) : HandworkStyle.stroke),
                                lineWidth: selected ? 1.2 : HandworkStyle.hairline(scale)
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(allGranted)
                    .accessibilityLabel(step.title)
                    .accessibilityValue(step.grant(in: state).label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func activeStepCard(_ step: PermissionGuideStep) -> some View {
        let grant = step.grant(in: state)
        let granted = grant == .allowed

        return HandworkCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        HandworkStyle.shape(12)
                            .fill(granted ? HandworkStyle.softAccent : HandworkStyle.warningSoft)
                        Image(systemName: granted ? "checkmark.shield.fill" : step.icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(granted ? HandworkStyle.inkAccent : HandworkStyle.warningInk)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(step.title)
                                .font(HandworkStyle.sectionTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)
                            HandworkBadge(text: grant.label, tone: grant.tone, dot: true)
                        }
                        Text(step.summary)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                if !granted {
                    HandworkDivider()
                }

                // 分步操作指引
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(step.instructions(for: state).enumerated()), id: \.offset) { index, text in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .frame(width: 18, height: 18)
                                .background(HandworkStyle.softAccent, in: Circle())
                            Text(text)
                                .font(HandworkStyle.bodyFont)
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                HStack(spacing: 8) {
                    if granted {
                        if let next = nextMissingStep {
                            Button {
                                autoAdvanceTask?.cancel()
                                currentStep = next
                            } label: {
                                Label("继续设置\(next.shortTitle)", systemImage: "arrow.right")
                            }
                            .buttonStyle(HandworkPrimaryButtonStyle())
                        }
                    } else {
                        Button {
                            triggerPermission(for: step)
                        } label: {
                            Label(primaryButtonTitle(for: step), systemImage: step == .microphone && state.microphone == .notDetermined ? "checkmark.circle" : "gearshape")
                        }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .disabled(step == .microphone && (requestingMicrophone || grant == .restricted))

                        if step != .microphone {
                            Button("在访达中显示 Puar") {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .help("如列表已有旧项，移除后可直接从访达拖入当前应用")
                        }
                    }
                    Spacer()
                    if !granted, let next = nextMissingStep, next != step {
                        Button("跳过此项") {
                            autoAdvanceTask?.cancel()
                            currentStep = next
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private var allReadyCard: some View {
        HandworkCard(padding: 22) {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(HandworkStyle.softAccent)
                        .frame(width: 60, height: 60)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
                Text("系统权限已就绪")
                    .font(HandworkStyle.sectionTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text("现在可以截图、录音，或在其他应用中使用划词翻译。")
                    .font(HandworkStyle.bodyFont)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
    }

    private var launchAtLoginCard: some View {
        HandworkCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                PreferenceRow(
                    "开机自启动",
                    detail: login.requiresApproval
                        ? "已登记登录项，需在系统「登录项与扩展」中允许"
                        : "登录后在菜单栏启动",
                    icon: "power.circle"
                ) {
                    if login.requiresApproval {
                        Button("去允许") { login.openSystemLoginItems() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    Toggle("开机自启动", isOn: Binding(
                        get: { login.isEnabled },
                        set: { login.setEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(HandworkSwitchToggleStyle())
                    .disabled(login.isUpdating)
                }
                if !login.statusMessage.isEmpty {
                    HandworkStatusBanner(tone: .warning, message: login.statusMessage)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: 10) {
            Toggle("启动时提醒缺少的权限", isOn: Binding(
                get: { autoShowOnLaunch },
                set: {
                    autoShowOnLaunch = $0
                    PermissionOnboardingStore.setAutoShow($0, in: defaults)
                }
            ))
            .toggleStyle(.checkbox)
            .font(HandworkStyle.caption)
            .foregroundStyle(HandworkStyle.textSecondary)

            Spacer()

            if allGranted {
                Button("开始使用 " + PuarBrand.name) {
                    PermissionOnboardingStore.markCompletedOnce(in: defaults)
                    onFinish()
                }
                .buttonStyle(HandworkPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            } else {
                Button("稍后设置") {
                    onFinish()
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func primaryButtonTitle(for step: PermissionGuideStep) -> String {
        switch step {
        case .accessibility: return "打开辅助功能设置"
        case .screenCapture: return "请求屏幕录制权限"
        case .microphone:
            if requestingMicrophone { return "正在请求…" }
            if state.microphone == .restricted { return "麦克风受限" }
            return state.microphone == .notDetermined ? "请求麦克风权限" : "打开麦克风设置"
        }
    }

    private func triggerPermission(for step: PermissionGuideStep) {
        switch step {
        case .accessibility:
            PermissionState.openAccessibilitySettings()
        case .screenCapture:
            PermissionState.requestAndOpenScreenCapture()
        case .microphone:
            if state.microphone == .notDetermined {
                guard !requestingMicrophone else { return }
                requestingMicrophone = true
                Task { @MainActor in
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    requestingMicrophone = false
                    updatePermissions(read())
                }
            } else {
                PermissionState.openPrivacyPane("Privacy_Microphone")
            }
        }
    }

    /// 系统轮询和麦克风请求回调可能同时返回，只有当前步骤刚刚完成时才自动前进。
    private func updatePermissions(_ latest: PermissionState) {
        guard latest != state else { return }
        let completed = !currentStep.isGranted(in: state) && currentStep.isGranted(in: latest)
        let wasReady = allGranted
        state = latest
        if latest.missingCount == 0 {
            autoAdvanceTask?.cancel()
            PermissionOnboardingStore.markCompletedOnce(in: defaults)
        } else if wasReady, let missing = PermissionGuideStep.allCases.first(where: { !$0.isGranted(in: latest) }) {
            currentStep = missing
        } else if completed {
            autoAdvanceTask?.cancel()
            let step = currentStep
            autoAdvanceTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard currentStep == step, step.isGranted(in: state), let next = nextMissingStep else { return }
                currentStep = next
            }
        }
    }
}
