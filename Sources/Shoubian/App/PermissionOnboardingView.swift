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
        case .accessibility: "用于识别选中文字、排列窗口与实现剪贴板一键直接粘贴。"
        case .screenCapture: "用于区域截图、OCR 文字提取、截图翻译、屏幕录制与内录系统声音。"
        case .microphone: "用于快捷录音、录屏时录制解说声音以及试音电平检测。"
        }
    }

    var features: [String] {
        switch self {
        case .accessibility: ["划词翻译", "窗口贴靠与分屏", "剪贴板直接粘贴", "插入点精准定位"]
        case .screenCapture: ["区域截图与贴图", "截图取字 OCR", "截图翻译", "录屏与系统内录"]
        case .microphone: ["一键快捷录音", "录屏麦克风解说", "输入电平试音"]
        }
    }

    var instructions: [String] {
        switch self {
        case .accessibility:
            return [
                "点击下方「授权并打开系统设置」，如弹出系统提示请点“打开系统设置”。",
                "在「辅助功能」列表中找到「Puar」，打开右侧开关。",
                "若开关已开启但仍显示未授权，请先点减号移除旧项，再将当前应用拖入列表。"
            ]
        case .screenCapture:
            return [
                "点击下方「请求屏幕录制权限」，将 Puar 登记到系统隐私列表并打开设置页。",
                "在「录屏与系统录音」列表中找到「Puar」，打开右侧开关。",
                "授权后本向导会自动检测生效并进入下一步（若系统提示重新打开可选择稍后或重启）。"
            ]
        case .microphone:
            return [
                "点击下方「请求麦克风授权」。",
                "在系统弹出的权限提示框中点击「允许」即可立即生效。",
                "如之前误选了拒绝，系统设置会自动打开「麦克风」页，勾选「Puar」即可。"
            ]
        }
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

    private var nextMissingStep: PermissionGuideStep? {
        let all = PermissionGuideStep.allCases
        if let after = all.first(where: { $0.rawValue > currentStep.rawValue && !$0.isGranted(in: state) }) {
            return after
        }
        return all.first(where: { !$0.isGranted(in: state) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection
            stepNavigationBar
            if allGranted {
                allReadyCard
            } else {
                activeStepCard(currentStep)
            }
            launchAtLoginCard
            Spacer(minLength: 0)
            footerSection
        }
        .padding(22)
        .frame(width: 580, height: 610)
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .tint(HandworkStyle.accent)
        .onAppear { login.refresh() }
        .onDisappear { autoAdvanceTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
        .modifier(ObservePermissionChanges(window: window) {
            let latest = read()
            guard latest != state else { return }
            let justGrantedCurrent = !currentStep.isGranted(in: state) && currentStep.isGranted(in: latest)
            state = latest
            if latest.missingCount == 0 {
                PermissionOnboardingStore.markCompletedOnce(in: defaults)
            }
            if justGrantedCurrent {
                scheduleAutoAdvance(for: latest)
            }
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
                Text("先开通必要的系统权限，截图翻译、划词、剪贴板粘贴与录屏录音即可顺畅生效。")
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
                        .animation(.easeInOut(duration: 0.25), value: grantedCount)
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
                            Text("步骤 \(step.rawValue + 1)：\(step.title)")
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

                // 开通后可用的功能标签
                HStack(spacing: 6) {
                    ForEach(step.features, id: \.self) { feature in
                        Text(feature)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(HandworkStyle.softAccent, in: Capsule())
                    }
                }

                HandworkDivider()

                // 分步操作指引
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(step.instructions.enumerated()), id: \.offset) { index, text in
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
                                currentStep = next
                            } label: {
                                Label("继续下一项：\(next.shortTitle)", systemImage: "arrow.right")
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
                        .disabled(step == .microphone && requestingMicrophone)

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
                Text("全部 3 项系统权限均已就绪")
                    .font(HandworkStyle.sectionTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text("截图翻译、划词、剪贴板自动粘贴、窗口排列与录屏录音现已全部可用。")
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
                        : "登录 macOS 时静默在菜单栏自动启动，随时呼出工具",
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
            Toggle("缺少权限时启动自动提示", isOn: Binding(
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
                Button("稍后再说，进入工作台") {
                    onFinish()
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }
        }
    }

    private func primaryButtonTitle(for step: PermissionGuideStep) -> String {
        switch step {
        case .accessibility: return "授权并打开系统设置"
        case .screenCapture: return "请求屏幕录制权限"
        case .microphone: return state.microphone == .notDetermined ? "立即请求麦克风授权" : "打开麦克风系统设置"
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
                    state = read()
                    requestingMicrophone = false
                    if state.microphone == .authorized {
                        scheduleAutoAdvance(for: state)
                    }
                }
            } else {
                PermissionState.openPrivacyPane("Privacy_Microphone")
            }
        }
    }

    /// 当用户刚刚完成当前项授权后，短暂停顿展示成功状态并自动引导至下一项未开通权限。
    private func scheduleAutoAdvance(for latest: PermissionState) {
        autoAdvanceTask?.cancel()
        guard let next = PermissionGuideStep.allCases.first(where: { $0.rawValue > currentStep.rawValue && !$0.isGranted(in: latest) })
                ?? PermissionGuideStep.allCases.first(where: { !$0.isGranted(in: latest) }) else {
            return
        }
        autoAdvanceTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            currentStep = next
        }
    }
}
