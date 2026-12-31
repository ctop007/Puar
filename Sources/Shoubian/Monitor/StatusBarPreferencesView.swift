import AppKit
import SwiftUI

// ── 偏好设置 -> 状态栏页 ──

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
                icon: "panel-top",
                enabled: $controller.enabled
            )
            PreferenceRule()
            PreferenceSwitch(
                title: "打开主界面时显示状态栏",
                detail: "关闭后，当工作台主窗口处于前台展开状态时自动收起菜单栏图标",
                icon: "app-window-mac",
                enabled: $controller.showWhenMainOpen
            )
            .disabled(!controller.enabled)
            PreferenceRule()
            PreferenceSwitch(
                title: "开机时显示状态栏",
                detail: "启动 Puar 时立即在菜单栏挂载状态栏图标",
                icon: "power",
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
                    HandworkIcon("shield-check", size: 12.5, weight: .medium)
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
                HandworkIcon("wifi", size: 11.5, weight: .medium)
                Text("A")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 3.5)
                    .padding(.vertical, 0.5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2.5)
                            .strokeBorder(HandworkStyle.textSecondary.opacity(0.55), lineWidth: 1)
                    }
                HandworkIcon("search", size: 11, weight: .medium)
                HandworkIcon("sliders-horizontal", size: 11, weight: .medium)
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
                        HandworkIcon(kind.symbol, size: 11.5, weight: .medium)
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
                HandworkIcon("check", size: 9.5, weight: .bold)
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
                HandworkIcon("chevron-left", size: 10, weight: .bold)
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
                HandworkIcon("chevron-right", size: 10, weight: .bold)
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
