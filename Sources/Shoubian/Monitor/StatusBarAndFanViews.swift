import AppKit
import SwiftUI

// ── 1. 偏好设置 -> 状态栏页 ──

/// 状态栏开关、采样策略、拟真 macOS 菜单栏实时预览与 8 宫格指标定制页面。
@MainActor
struct StatusBarPreferencesView: View {
    @ObservedObject var controller: SystemMetricsController

    init(controller: SystemMetricsController) {
        self.controller = controller
    }

    init() {
        self.controller = SystemMetricsController.shared
    }

    private var selectedCadence: Binding<MetricsSampleCadence> {
        Binding(
            get: { MetricsSampleCadence.nearest(to: controller.sampleInterval) },
            set: { controller.sampleInterval = $0.rawValue }
        )
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 112, maximum: 152), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            coreSwitchesCard
            metricsCustomizationCard
        }
        .onAppear { controller.beginInteractivePreview() }
        .onDisappear { controller.endInteractivePreview() }
    }

    private var coreSwitchesCard: some View {
        PreferenceCard("核心开关与采样策略") {
            PreferenceSwitch(
                title: "启用状态栏",
                detail: "在 macOS 顶部菜单栏显示 Puar 快捷入口与实时系统指标",
                icon: "menubar.rectangle",
                enabled: $controller.enabled
            )
            PreferenceRule()
            PreferenceSwitch(
                title: "打开主界面时显示状态栏",
                detail: "关闭后，当工作台主窗口处于前台展开状态时自动收起菜单栏图标",
                icon: "macwindow",
                enabled: $controller.showWhenMainOpen
            )
            .disabled(!controller.enabled)
            PreferenceRule()
            PreferenceSwitch(
                title: "开机时显示状态栏",
                detail: "启动 Puar 时立即在菜单栏挂载状态栏图标",
                icon: "power.circle",
                enabled: $controller.showAtLaunch
            )
            .disabled(!controller.enabled)
            PreferenceRule()
            PreferenceRow(
                "刷新频率",
                detail: "推荐均衡 2 秒档：结合 macOS 定时器合并机制，兼顾灵敏感知与极低能耗",
                icon: "timer"
            ) {
                HandworkSegmentedPicker(
                    options: [
                        .init(value: MetricsSampleCadence.agile, title: "敏捷 1秒"),
                        .init(value: MetricsSampleCadence.balanced, title: "均衡 2秒"),
                        .init(value: MetricsSampleCadence.powerSave, title: "省电 5秒")
                    ],
                    selection: selectedCadence,
                    title: "状态栏刷新频率"
                )
                .frame(width: 246)
            }
            .disabled(!controller.enabled)
        }
    }

    private var metricsCustomizationCard: some View {
        PreferenceCard("状态栏展示信息设置") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("点击下方卡片即可勾选或取消上栏信息")
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    HandworkBadge(
                        text: "已选 \(controller.selectedMetrics.count) 项",
                        tone: .accent
                    )
                    Spacer(minLength: 4)
                    if controller.selectedMetrics != [.logo] {
                        Button("仅保留 Logo") {
                            controller.resetSelectedMetricsToDefault()
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }

                MacMenuBarLivePreviewBar(
                    enabled: controller.enabled,
                    items: controller.selectedMetrics.map { controller.liveMetrics.formattedItem(for: $0) }
                )

                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(StatusBarMetricKind.preferenceGridOrder) { kind in
                        let selectedIndex = controller.selectedMetrics.firstIndex(of: kind)
                        MetricTileCard(
                            kind: kind,
                            snapshot: controller.liveMetrics.formattedItem(for: kind),
                            isSelected: selectedIndex != nil,
                            orderNumber: controller.selectedMetrics.count > 1 ? selectedIndex.map { $0 + 1 } : nil
                        ) {
                            controller.toggleMetric(kind)
                        }
                    }
                }
                .opacity(controller.enabled ? 1 : 0.52)
                .disabled(!controller.enabled)

                if controller.selectedMetrics.count > 1 {
                    selectedOrderBar
                }

                HandworkDivider()

                HStack(spacing: 7) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .accessibilityHidden(true)
                    Text("零子进程 Mach / IOKit 内核直读 · 未勾选项零采样 · 息屏与锁屏自动零唤醒")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            .padding(16)
        }
    }

    private var selectedOrderBar: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("显示顺序微调（从左至右对应状态栏排列）")
                .font(HandworkStyle.caption)
                .foregroundStyle(HandworkStyle.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(controller.selectedMetrics.enumerated()), id: \.element) { idx, kind in
                        MetricOrderPill(
                            title: kind.title,
                            index: idx + 1,
                            canMoveLeft: idx > 0,
                            canMoveRight: idx < controller.selectedMetrics.count - 1,
                            moveLeft: { controller.moveMetric(kind, offset: -1) },
                            moveRight: { controller.moveMetric(kind, offset: 1) }
                        )
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(10)
        .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.field))
    }
}

/// 拟真 macOS 顶部菜单栏实时预览条，直观还原上栏后的真实双行排版与系统图标环境。
private struct MacMenuBarLivePreviewBar: View {
    let enabled: Bool
    let items: [StatusBarMetricItemSnapshot]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    private static let previewClockText: String = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE HH:mm"
        return formatter.string(from: Date())
    }()

    var body: some View {
        let barShape = HandworkStyle.shape(HandworkStyle.Radius.field)
        let topColor = scheme == .dark
            ? Color(red: 0.19, green: 0.22, blue: 0.21)
            : Color(red: 0.91, green: 0.93, blue: 0.92)
        let bottomColor = scheme == .dark
            ? Color(red: 0.14, green: 0.17, blue: 0.16)
            : Color(red: 0.86, green: 0.89, blue: 0.88)

        HStack(spacing: 0) {
            Text("菜单栏预览")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(HandworkStyle.inkAccent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(HandworkStyle.softAccent, in: Capsule())
                .padding(.trailing, 10)

            if !enabled {
                Text("状态栏当前已关闭")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            previewMetricBlock(item)
                            if idx < items.count - 1 {
                                if item.kind == .logo || items[idx + 1].kind == .logo {
                                    Spacer().frame(width: 6)
                                } else {
                                    Rectangle()
                                        .fill(HandworkStyle.textPrimary.opacity(0.18))
                                        .frame(width: HandworkStyle.hairline(scale), height: 13)
                                        .padding(.horizontal, 6)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        HandworkStyle.textPrimary.opacity(scheme == .dark ? 0.10 : 0.06),
                        in: HandworkStyle.shape(6)
                    )
                }
            }

            Spacer(minLength: 10)

            // 右侧模拟 macOS 原生系统状态图标群，营造真实顶部菜单栏参照感。
            HStack(spacing: 9) {
                Image(systemName: "wifi")
                    .font(.system(size: 11, weight: .medium))
                Text("A")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 3.5)
                    .padding(.vertical, 0.5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2.5)
                            .strokeBorder(HandworkStyle.textSecondary.opacity(0.55), lineWidth: 1)
                    }
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "switch.2")
                    .font(.system(size: 10.5, weight: .medium))
                Text(verbatim: Self.previewClockText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(HandworkStyle.textSecondary.opacity(0.78))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background {
            barShape.fill(
                LinearGradient(
                    colors: [topColor, bottomColor],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .overlay {
            barShape.strokeBorder(HandworkStyle.strokeStrong.opacity(0.75), lineWidth: HandworkStyle.hairline(scale))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("菜单栏实时效果预览")
        .accessibilityValue(enabled ? items.map(\.accessibilityText).joined(separator: "，") : "已关闭")
    }

    @ViewBuilder
    private func previewMetricBlock(_ item: StatusBarMetricItemSnapshot) -> some View {
        switch item.kind {
        case .logo:
            Image(nsImage: MenuBarIcon.paper)
                .renderingMode(.template)
                .foregroundStyle(HandworkStyle.textPrimary)
                .frame(width: 19, height: 16)

        case .networkSpeed:
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: item.primaryText)
                Text(verbatim: item.secondaryText)
            }
            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
            .foregroundStyle(HandworkStyle.textPrimary)
            .fixedSize()

        default:
            VStack(spacing: -1) {
                Text(verbatim: item.primaryText)
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(verbatim: item.secondaryText)
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            .fixedSize()
        }
    }
}

/// 8 宫格中的单张方形可勾选实时读数卡片。
private struct MetricTileCard: View {
    let kind: StatusBarMetricKind
    let snapshot: StatusBarMetricItemSnapshot
    let isSelected: Bool
    let orderNumber: Int?
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = HandworkStyle.shape(11)
        Button(action: action) {
            VStack(spacing: 0) {
                HStack {
                    if let orderNumber {
                        Text("\(orderNumber)")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 16, height: 16)
                            .background(HandworkStyle.surface.opacity(0.85), in: Circle())
                    } else {
                        Image(systemName: kind.symbol)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isSelected ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    }
                    Spacer()
                    checkboxBadge
                }

                Spacer(minLength: 4)

                centerLivePreview

                Spacer(minLength: 6)

                Text(verbatim: kind.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
            .background {
                if isSelected {
                    shape.fill(
                        LinearGradient(
                            colors: [HandworkStyle.softAccent, HandworkStyle.softAccent.opacity(0.52)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                } else {
                    shape.fill(hovered ? HandworkStyle.canvas : HandworkStyle.surfaceElevated)
                }
            }
            .overlay {
                shape.strokeBorder(
                    isSelected
                        ? HandworkStyle.accent.opacity(0.75)
                        : (hovered ? HandworkStyle.strokeStrong : HandworkStyle.stroke),
                    lineWidth: isSelected ? 1.5 : HandworkStyle.hairline(scale)
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
        .accessibilityLabel(kind.title)
        .accessibilityValue(snapshot.accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var checkboxBadge: some View {
        let boxShape = HandworkStyle.shape(4.5)
        return ZStack {
            if isSelected {
                boxShape.fill(HandworkStyle.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(HandworkStyle.onAccent)
            } else {
                boxShape.fill(HandworkStyle.surface)
                boxShape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: 1.1)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var centerLivePreview: some View {
        switch kind {
        case .logo:
            Image(nsImage: MenuBarIcon.paper)
                .resizable()
                .interpolation(.high)
                .renderingMode(.template)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 22)
                .foregroundStyle(isSelected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)

        case .networkSpeed:
            VStack(alignment: .trailing, spacing: 1.5) {
                Text(verbatim: snapshot.primaryText)
                Text(verbatim: snapshot.secondaryText)
            }
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(HandworkStyle.textPrimary)
            .lineLimit(1)

        default:
            VStack(spacing: 1) {
                Text(verbatim: snapshot.primaryText)
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                Text(verbatim: snapshot.secondaryText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

/// 已勾选项顺序调整胶囊。
private struct MetricOrderPill: View {
    let title: String
    let index: Int
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let moveLeft: () -> Void
    let moveRight: () -> Void
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: 4) {
            Button(action: moveLeft) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9.5, weight: .bold))
                    .frame(width: 16, height: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canMoveLeft ? HandworkStyle.textSecondary : HandworkStyle.textTertiary.opacity(0.4))
            .disabled(!canMoveLeft)
            .accessibilityLabel("\(title)左移")

            Text("\(index). \(title)")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(HandworkStyle.textPrimary)

            Button(action: moveRight) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .frame(width: 16, height: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canMoveRight ? HandworkStyle.textSecondary : HandworkStyle.textTertiary.opacity(0.4))
            .disabled(!canMoveRight)
            .accessibilityLabel("\(title)右移")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(HandworkStyle.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
    }
}

// ── 2. 工作台 -> 风扇与硬件散热页 ──

/// 工作台硬件温度监控、风扇转速仪表盘与三档智能主动散热调校视图。
@MainActor
struct WorkspaceFanControlView: View {
    @ObservedObject var fanManager: FanControlManager
    @ObservedObject var metrics: SystemMetricsController

    init(
        fanManager: FanControlManager,
        metrics: SystemMetricsController
    ) {
        self.fanManager = fanManager
        self.metrics = metrics
    }

    init() {
        self.fanManager = FanControlManager.shared
        self.metrics = SystemMetricsController.shared
    }

    private var needsHelperBanner: Bool {
        (fanManager.mode != .quiet || !fanManager.errorMessage.isEmpty) && fanManager.hasFans && !fanManager.helperReady
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                statusBanners
                hardwareOverviewCard
                presetModesSection
                smartTuningAndSafetyCard
            }
            .padding(1)
        }
        .onAppear {
            metrics.beginInteractivePreview()
            fanManager.refreshHardwareState()
        }
        .onDisappear {
            metrics.endInteractivePreview()
        }
        .onChange(of: metrics.liveMetrics) {
            let live = metrics.liveMetrics
            if live.cpuTemperatureCelsius != nil || !live.fans.isEmpty {
                fanManager.ingestMetrics(
                    temperature: live.cpuTemperatureCelsius ?? fanManager.cpuTemperature,
                    fans: live.fans.isEmpty ? fanManager.fans : live.fans
                )
            }
        }
    }

    @ViewBuilder
    private var statusBanners: some View {
        if fanManager.thermalOverrideActive {
            let passiveSystemAuto = fanManager.mode == .quiet && !fanManager.fans.contains(where: \.manualMode)
            HandworkStatusBanner(
                tone: .warning,
                icon: "thermometer.high",
                message: passiveSystemAuto
                    ? "检测到芯片持续高热（CPU ≥ 88°C）：当前处于安静模式（由 macOS 系统温控自动调度），如需提前拉满风量排热可切换至智能模式或狂暴模式。"
                    : "高温系统调度优先保护已激活（CPU ≥ 88°C）：已自动拉满最高安全转速全力排热，待温度回落至 80°C 以下自动恢复常规策略。"
            )
        }

        if needsHelperBanner {
            HandworkStatusBanner(
                tone: .info,
                icon: "lock.shield",
                message: "智能模式与狂暴模式需要启用 PuarHelper 免密散热控制服务，启用一次后即可免弹窗平顺调速。",
                actionTitle: fanManager.applying ? "正在启用…" : "启用免密散热控制服务"
            ) {
                guard !fanManager.applying else { return }
                Task { await fanManager.enablePrivilegedHelperAndApply() }
            }
        } else if !fanManager.errorMessage.isEmpty {
            HandworkStatusBanner(
                tone: .warning,
                message: fanManager.errorMessage
            )
        }
    }

    // ── 顶部实时硬件状态总览卡 ──

    private var hardwareOverviewCard: some View {
        let effectiveTemp = fanManager.cpuTemperature ?? metrics.liveMetrics.cpuTemperatureCelsius
        let tone = Self.thermalTone(for: effectiveTemp)
        let statusLabel = Self.thermalStageLabel(for: effectiveTemp)

        return HandworkCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    cpuTemperatureGauge(temperature: effectiveTemp, tone: tone, stageLabel: statusLabel)

                    HandworkDivider(vertical: true)
                        .frame(minHeight: 112)

                    if fanManager.hasFans {
                        fanGaugesList
                    } else {
                        fanlessArchitectureNotice
                    }
                }

                HandworkDivider()

                HStack(spacing: 10) {
                    loadMetricChip(
                        title: "CPU 负载",
                        icon: "cpu",
                        value: metrics.liveMetrics.cpuUsagePercent.map { "\($0)%" } ?? "--%"
                    )
                    loadMetricChip(
                        title: "GPU 负载",
                        icon: "square.stack.3d.up",
                        value: metrics.liveMetrics.gpuUsagePercent.map { "\($0)%" } ?? "--%"
                    )
                    loadMetricChip(
                        title: "内存压力",
                        icon: "memorychip",
                        value: metrics.liveMetrics.memoryUsagePercent.map { "\($0)%" } ?? "--%"
                    )
                    Spacer(minLength: 4)
                    Button {
                        metrics.refreshNow()
                        fanManager.refreshHardwareState()
                    } label: {
                        Label("立即刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                }
            }
        }
    }

    private func cpuTemperatureGauge(temperature: Double?, tone: HandworkTone, stageLabel: String) -> some View {
        let progress: Double = {
            guard let t = temperature, t.isFinite else { return 0.2 }
            return min(1.0, max(0.05, (t - 25.0) / 75.0))
        }()

        return HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(HandworkStyle.stroke, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        tone.ink,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tone.ink)
            }
            .frame(width: 58, height: 58)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("CPU 核心温度")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                    HandworkBadge(text: stageLabel, tone: tone, dot: true)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(verbatim: temperature.map { String(format: "%.1f°C", $0) } ?? "--.-°C")
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(
                    fanManager.thermalOverrideActive && (fanManager.mode != .quiet || fanManager.fans.contains(where: \.manualMode))
                        ? "高温满速保护中"
                        : "当前模式：\(fanManager.mode.title)"
                )
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
        }
        .frame(minWidth: 234, alignment: .leading)
    }

    private var fanGaugesList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(fanManager.fans) { fan in
                FanUnitMeterRow(
                    fan: fan,
                    totalFanCount: fanManager.fans.count,
                    targetRPM: fanManager.currentTargetRPMs[fan.index],
                    isUnlockingHandshake: fanManager.isUnlockingThermalControl && !fan.manualMode
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fanlessArchitectureNotice: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(HandworkStyle.softAccent)
                Image(systemName: "leaf.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("无风扇静音被动散热架构")
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    HandworkBadge(text: "0 dB 纯静音", tone: .accent)
                }
                Text("当前 Mac（如 MacBook Air）通过机身一体化铝金属热传导被动散热，无机械风扇部件。Puar 将持续以极低功耗为您监控芯片温度与系统负载。")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadMetricChip(title: String, icon: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(HandworkStyle.inkAccent)
                .accessibilityHidden(true)
            Text(title)
                .font(HandworkStyle.caption)
                .foregroundStyle(HandworkStyle.textSecondary)
            Text(verbatim: value)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(HandworkStyle.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(HandworkStyle.canvas, in: Capsule())
    }

    // ── 三档预设模式大卡片选择器 ──

    private var presetModesSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HandworkSectionHeader(
                title: "散热模式",
                subtitle: fanManager.hasFans
                    ? "根据当前工作场景一键切换静音、提前主动导热或满速排热"
                    : "无风扇机型固定运行于系统原生被动静音模式"
            )

            HStack(alignment: .top, spacing: 12) {
                ForEach(FanPresetMode.allCases) { preset in
                    FanPresetModeCard(
                        preset: preset,
                        isSelected: fanManager.mode == preset,
                        isDisabled: !fanManager.hasFans && preset != .quiet
                    ) {
                        fanManager.selectMode(preset)
                    }
                }
            }
        }
    }

    // ── 智能低温性能释放调校与安全护栏卡 ──

    private var smartTuningAndSafetyCard: some View {
        let previewRPM: String? = {
            guard let primary = fanManager.fans.first else { return nil }
            let safeMin = max(0, primary.minRPM)
            let safeMax = max(safeMin, primary.maxRPM)
            let ratio = fanManager.smartMinimumBoostPercent / 100.0
            let rpm = Int((Double(safeMin) + Double(safeMax - safeMin) * ratio).rounded())
            return "约 \(rpm) RPM 起步"
        }()

        return HandworkCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HandworkSectionHeader(
                    title: "低温主动散热调校",
                    subtitle: "macOS 默认温控往往等到 85°C 以上才大幅提速，提前拉高低温段风量可持续压制机身积热"
                ) {
                    HStack(spacing: 6) {
                        if let previewRPM {
                            HandworkBadge(text: previewRPM, tone: .neutral)
                        }
                        HandworkBadge(
                            text: "下限 \(Int(fanManager.smartMinimumBoostPercent.rounded()))%",
                            icon: "fanblades.fill",
                            tone: .accent
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("低温基础转速提速下限")
                            .font(HandworkStyle.rowTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach([35, 45, 60, 80], id: \.self) { pct in
                                let active = Int(fanManager.smartMinimumBoostPercent.rounded()) == pct
                                Button("\(pct)%") {
                                    fanManager.smartMinimumBoostPercent = Double(pct)
                                }
                                .buttonStyle(HandworkSecondaryButtonStyle())
                                .controlSize(.small)
                                .opacity(active ? 1.0 : 0.78)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Text("25%")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(HandworkStyle.textTertiary)
                        Slider(value: $fanManager.smartMinimumBoostPercent, in: 25...100, step: 5)
                            .accessibilityLabel("低温基础转速提速下限百分比")
                            .accessibilityValue("\(Int(fanManager.smartMinimumBoostPercent.rounded()))%")
                        Text("100%")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }

                    Text("在智能模式下，CPU 处于 35°C~78°C 区间时将按该基准下限沿平滑 S 曲线提前提速，并对系统原生实际转速严格遵循「只升不降」原则。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .disabled(!fanManager.hasFans)
                .opacity(fanManager.hasFans ? 1 : 0.5)

                HandworkDivider()

                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text("高温系统调度优先保护：当 CPU ≥ 88°C 时系统硬件温控自动接管最高散热优先级（回落至 80°C 以下解除），绝不限制峰值排热；进入休眠或退出 Puar 时自动恢复系统默认温控。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HandworkStyle.softAccent.opacity(0.65), in: HandworkStyle.shape(HandworkStyle.Radius.field))
            }
        }
    }

    // ── 温度色彩分级辅助 ──

    static func thermalTone(for celsius: Double?) -> HandworkTone {
        guard let celsius, celsius.isFinite else { return .neutral }
        if celsius >= 80.0 { return .danger }
        if celsius >= 62.0 { return .warning }
        return .accent
    }

    static func thermalStageLabel(for celsius: Double?) -> String {
        guard let celsius, celsius.isFinite else { return "检测中" }
        if celsius >= 88.0 { return "高温保护" }
        if celsius >= 80.0 { return "高热负载" }
        if celsius >= 62.0 { return "温热运行" }
        return "清凉舒畅"
    }
}

/// 单颗风扇的转速仪表与范围进度条。
private struct FanUnitMeterRow: View {
    let fan: FanHardwareUnit
    let totalFanCount: Int
    var targetRPM: Int? = nil
    var isUnlockingHandshake: Bool = false

    private var fanTitle: String {
        if totalFanCount <= 1 {
            return "主散热风扇"
        }
        if totalFanCount == 2 {
            return fan.index == 0 ? "左侧风扇 #1" : "右侧风扇 #2"
        }
        return "散热风扇 #\(fan.index + 1)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(fan.currentRPM > 0 ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    .accessibilityHidden(true)

                Text(verbatim: fanTitle)
                    .font(HandworkStyle.rowTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)

                if isUnlockingHandshake {
                    HandworkBadge(
                        text: "温控握手中…",
                        tone: .info,
                        dot: true
                    )
                } else if fan.manualMode, let targetRPM {
                    HandworkBadge(
                        text: "主动调速 · 目标 \(targetRPM) RPM",
                        tone: .accent
                    )
                } else {
                    HandworkBadge(
                        text: fan.manualMode ? "主动调速" : "系统自动",
                        tone: fan.manualMode ? .accent : .neutral
                    )
                }

                Spacer(minLength: 4)

                if fan.currentRPM == 0 {
                    Text(isUnlockingHandshake ? "等待系统释放温控锁…" : "0 RPM · 静音停转")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isUnlockingHandshake ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                } else {
                    Text("\(fan.currentRPM) RPM")
                        .font(.system(size: 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textPrimary)
                }
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fillWidth = width * fan.loadRatio
                let minMarkerRatio = fan.maxRPM > 0 ? min(1.0, max(0.0, Double(fan.minRPM) / Double(fan.maxRPM))) : 0

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HandworkStyle.canvas)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [HandworkStyle.accent.opacity(0.75), HandworkStyle.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fan.currentRPM > 0 ? max(6, fillWidth) : 0)
                    if minMarkerRatio > 0.05 && minMarkerRatio < 0.95 {
                        Rectangle()
                            .fill(HandworkStyle.strokeStrong)
                            .frame(width: 1.5, height: 7)
                            .offset(x: width * minMarkerRatio)
                    }
                }
            }
            .frame(height: 7)

            HStack {
                Text("最低 \(fan.minRPM) RPM")
                Spacer()
                Text("负载 \(fan.speedPercent)%")
                Spacer()
                Text("最高 \(fan.maxRPM) RPM")
            }
            .font(HandworkStyle.micro)
            .foregroundStyle(HandworkStyle.textTertiary)
        }
        .padding(10)
        .background(HandworkStyle.surfaceElevated, in: HandworkStyle.shape(HandworkStyle.Radius.field))
    }
}

/// 三档模式中的单张大号模式选择卡。
private struct FanPresetModeCard: View {
    let preset: FanPresetMode
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var highlightTone: HandworkTone {
        switch preset {
        case .quiet: .accent
        case .smart: .info
        case .turbo: .warning
        }
    }

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        HandworkStyle.shape(HandworkStyle.Radius.field)
                            .fill(isSelected ? HandworkStyle.accent : highlightTone.fill)
                        Image(systemName: preset.symbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isSelected ? HandworkStyle.onAccent : highlightTone.ink)
                    }
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)

                    Spacer()

                    if isSelected {
                        HandworkBadge(text: "当前生效", tone: .accent, dot: true)
                    }
                }

                Text(verbatim: preset.title)
                    .font(HandworkStyle.cardTitle)
                    .foregroundStyle(isSelected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)

                Text(verbatim: preset.subtitle)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background {
                if isSelected {
                    shape.fill(
                        LinearGradient(
                            colors: [HandworkStyle.softAccent, HandworkStyle.surface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                } else {
                    shape.fill(hovered ? HandworkStyle.surfaceElevated : HandworkStyle.surface)
                }
            }
            .overlay {
                shape.strokeBorder(
                    isSelected
                        ? HandworkStyle.accent.opacity(0.8)
                        : (hovered ? HandworkStyle.strokeStrong : HandworkStyle.stroke),
                    lineWidth: isSelected ? 1.5 : HandworkStyle.hairline(scale)
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85), value: isSelected)
        .accessibilityLabel(preset.title)
        .accessibilityHint(preset.subtitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// ── 3. 菜单栏下拉面板紧凑单行散热快捷条 ──

/// 嵌入菜单栏下拉面板 `MenuContent` 的单行紧凑 CPU 温度、风扇转速与三档胶囊快速切换条。
@MainActor
struct MenuFanQuickStrip: View {
    @ObservedObject var fanManager: FanControlManager
    @ObservedObject var metrics: SystemMetricsController
    var openDetail: (() -> Void)?

    @Environment(\.displayScale) private var scale

    init(
        fanManager: FanControlManager,
        metrics: SystemMetricsController,
        openDetail: (() -> Void)? = nil
    ) {
        self.fanManager = fanManager
        self.metrics = metrics
        self.openDetail = openDetail
    }

    init(openDetail: (() -> Void)? = nil) {
        self.fanManager = FanControlManager.shared
        self.metrics = SystemMetricsController.shared
        self.openDetail = openDetail
    }

    private var currentTemp: Double? {
        fanManager.cpuTemperature ?? metrics.liveMetrics.cpuTemperatureCelsius
    }

    private var currentFans: [FanHardwareUnit] {
        !fanManager.fans.isEmpty ? fanManager.fans : metrics.liveMetrics.fans
    }

    private var primaryRPM: Int? {
        if let maxRPM = currentFans.map(\.currentRPM).max() {
            return maxRPM
        }
        return metrics.liveMetrics.primaryFanRPM
    }

    var body: some View {
        let tone = WorkspaceFanControlView.thermalTone(for: currentTemp)
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)

        HStack(spacing: 7) {
            sensorSummaryButton(tone: tone)

            Spacer(minLength: 4)

            if !currentFans.isEmpty {
                presetCapsuleGroup
            } else {
                HandworkBadge(text: "被动静音", icon: "leaf", tone: .neutral)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(HandworkStyle.surfaceElevated.opacity(0.75), in: shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
        .onAppear {
            fanManager.refreshHardwareState()
        }
    }

    @ViewBuilder
    private func sensorSummaryButton(tone: HandworkTone) -> some View {
        let labelContent = HStack(spacing: 6) {
            Image(systemName: fanManager.thermalOverrideActive ? "thermometer.high" : "thermometer.medium")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone.ink)
                .accessibilityHidden(true)

            Text(verbatim: currentTemp.map { "\(Int($0.rounded()))°C" } ?? "--°C")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(HandworkStyle.textPrimary)

            if let rpm = primaryRPM {
                Text("·")
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .accessibilityHidden(true)
                Image(systemName: "fanblades")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(rpm > 0 ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .accessibilityHidden(true)
                Text(verbatim: "\(rpm) RPM")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
        }

        if let openDetail {
            Button(action: openDetail) {
                labelContent
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开风扇与硬件散热详情")
        } else {
            labelContent
        }
    }

    private var presetCapsuleGroup: some View {
        HStack(spacing: 2) {
            ForEach(FanPresetMode.allCases) { preset in
                let selected = fanManager.mode == preset
                Button {
                    fanManager.selectMode(preset)
                } label: {
                    Text(verbatim: preset.shortTitle)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                        .padding(.horizontal, 7)
                        .frame(height: 21)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(HandworkStyle.softAccent)
                                    .overlay {
                                        Capsule().strokeBorder(
                                            HandworkStyle.accent.opacity(0.45),
                                            lineWidth: HandworkStyle.hairline(scale)
                                        )
                                    }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(preset.title + "：" + preset.subtitle)
                .accessibilityLabel(preset.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(HandworkStyle.canvas, in: Capsule())
    }
}
