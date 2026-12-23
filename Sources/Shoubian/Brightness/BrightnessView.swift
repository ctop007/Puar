import SwiftUI

struct BrightnessView: View {
    @ObservedObject var model: DisplayBrightness
    var compact = false
    var resized: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 14) {
            if !compact {
                HStack(spacing: 12) {
                    if model.isRefreshing {
                        ProgressView().controlSize(.small)
                        Text("正在检测显示器…").font(HandworkStyle.rowTitle)
                    } else {
                        Text("已连接 \(model.rows.count) 台显示器")
                            .font(HandworkStyle.rowTitle.monospacedDigit())
                    }
                    Spacer(minLength: 4)
                    if model.controllableCount > 1 {
                        Toggle("多屏同步调节", isOn: $model.syncEnabled)
                            .toggleStyle(HandworkSwitchToggleStyle()).controlSize(.small)
                            .help("使用同一亮度百分比调节所有可控显示器")
                    }
                    Button(action: model.refresh) { Label("刷新", systemImage: "arrow.clockwise") }
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    .disabled(model.isRefreshing).help("重新检测显示器与背光")
                }
            }
            if model.rows.isEmpty && !model.isRefreshing {
                if compact {
                    HStack {
                        Text("未检测到显示器").font(HandworkStyle.caption)
                        Spacer()
                        Button("刷新", action: model.refresh).controlSize(.small)
                    }
                } else {
                    HandworkCard(padding: 12) {
                        HandworkEmptyState(symbol: "display", title: "未检测到显示器", detail: "请检查显示器连接。")
                    }
                }
            }
            ForEach(model.rows) { row in
                let range = model.syncEnabled ? model.synchronizedRange : row.adjustmentRange
                if compact {
                    MenuBrightnessRow(row: row, range: range, set: { model.set($0, for: row) })
                } else {
                    BrightnessCard(row: row, sharedRange: range, synchronized: model.syncEnabled && model.controllableCount > 1,
                                   set: { model.set($0, for: row) })
                }
            }
        }
        .foregroundStyle(HandworkStyle.textPrimary)
        .onAppear { if !compact && !model.isRefreshing { model.refresh() } }
        .onChange(of: model.rows.map(\.id)) { resized() }
    }
}

struct MenuBrightnessRow: View {
    @ObservedObject var row: BrightnessRow
    let range: ClosedRange<Double>?
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: CGDisplayIsBuiltin(row.id) != 0 ? "laptopcomputer" : "display")
                .frame(width: 17).foregroundStyle(HandworkStyle.textSecondary)
                .accessibilityHidden(true)
            let supportsLUT = row.mode == .software && DisplayColorTable.shared.isSupported(row.id)
            if row.mode == .software {
                Text(supportsLUT ? "显卡 LUT" : "软件").font(.caption2).foregroundStyle(HandworkStyle.warningInk)
            }
            Text(verbatim: row.name)
                .font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                .frame(idealWidth: 100, maxWidth: 100, alignment: .leading)
                .help(row.mode == .software ? "\(row.name) · \(supportsLUT ? "显卡 LUT 调暗" : "软件调暗")" : row.name)
            if row.adjustmentRange != nil, let range {
                BrightnessTrack(value: row.value, range: range, label: row.name + "亮度", set: set, compact: true)
                if row.failed {
                    Button(action: row.retry) {
                        Image(systemName: "arrow.clockwise").foregroundStyle(HandworkStyle.warningInk)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .accessibilityLabel("重试调节" + row.name).help("未能确认亮度，点此重试")
                }
            } else {
                Spacer()
                Text(row.mode == .loading ? "读取中…" : "无法独立调节")
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
        }
        .font(.system(size: 11.5))
        .frame(height: 32)
        .padding(.horizontal, 4)
    }
}

private struct BrightnessCard: View {
    @ObservedObject var row: BrightnessRow
    let sharedRange: ClosedRange<Double>?
    let synchronized: Bool
    let set: (Double) -> Void

    var body: some View {
        HandworkCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: CGDisplayIsBuiltin(row.id) != 0 ? "laptopcomputer" : "display")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: row.name).font(HandworkStyle.cardTitle)
                            .lineLimit(1).truncationMode(.middle)
                            .help(row.mode == .software ? "\(row.name) · \(DisplayColorTable.shared.isSupported(row.id) ? "显卡 LUT 调暗" : "软件调暗")" : row.name)
                        switch row.mode {
                        case .hardware:
                            if row.supportsExtendedRange {
                                Menu {
                                    Toggle("低于背光下限时启用显卡 LUT 深暗", isOn: Binding(
                                        get: { row.extendsHardwareRange }, set: row.setExtendedRange))
                                        .disabled(!row.canChangeRange)
                                } label: {
                                    Text(row.extendsHardwareRange ? "硬件背光 + LUT 深暗" : "仅硬件背光")
                                }
                                .fixedSize().controlSize(.small)
                            } else {
                                HandworkBadge(text: "硬件背光", tone: .accent)
                            }
                        case .software:
                            HandworkBadge(text: DisplayColorTable.shared.isSupported(row.id) ? "显卡 LUT 调暗" : "软件调暗", tone: .warning)
                        default: EmptyView()
                        }
                    }
                    Spacer(minLength: 4)
                    if row.adjustmentRange != nil {
                        presets
                    }
                }
                if let range = row.adjustmentRange {
                    BrightnessTrack(value: row.value, range: sharedRange ?? range,
                                    label: row.name + "亮度", set: set)
                } else if row.mode == .loading {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text("正在读取亮度…").font(HandworkStyle.caption)
                    }.foregroundStyle(HandworkStyle.textSecondary)
                } else {
                    HandworkStatusBanner(tone: .neutral, icon: "display.trianglebadge.exclamationmark",
                                         message: "当前连接无法独立调节亮度")
                }
                if row.failed {
                    HandworkStatusBanner(tone: .warning, message: "未能确认亮度", actionTitle: "重试", action: row.retry)
                }
            }
        }
    }

    private var presets: some View {
        HStack(spacing: 5) {
            ForEach([25, 50, 75, 100], id: \.self) { percent in
                let selected = Int((row.value * 100).rounded()) == percent
                let title = (synchronized ? "所有显示器" : row.name) + "亮度调至 \(percent)%"
                Button { set(Double(percent) / 100) } label: {
                    Text(verbatim: "\(percent)%").monospacedDigit().frame(minWidth: 31)
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                .overlay {
                    if selected {
                        HandworkStyle.shape(HandworkStyle.Radius.button).strokeBorder(HandworkStyle.accent, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel(title).help(title)
            }
        }.fixedSize()
    }
}

private struct BrightnessTrack: View {
    let value: Double
    let range: ClosedRange<Double>
    let label: String
    let set: (Double) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutDirection) private var direction
    @Environment(\.displayScale) private var scale
    @GestureState private var dragging = false
    @State private var hovered = false
    @FocusState private var focused: Bool

    var compact = false
    private var trackHeight: CGFloat { compact ? 22 : 30 }
    private var reversed: Bool { direction == .rightToLeft }

    var body: some View {
        GeometryReader { geometry in
            let diameter = trackHeight - 2
            let travel = max(1, geometry.size.width - trackHeight)
            let fraction = min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
            let fillWidth = trackHeight + travel * fraction
            let capsule = Capsule(style: .continuous)
            let filled = capsule.frame(width: fillWidth)
            ZStack(alignment: .leading) {
                capsule.fill(scheme == .dark ? HandworkStyle.strokeStrong : HandworkStyle.stroke)
                filled.foregroundStyle(Color(white: 0.98))
                    .overlay(alignment: .trailing) {
                        Circle()
                            .fill(.white)
                            .overlay { Circle().strokeBorder(.black.opacity(0.17), lineWidth: HandworkStyle.hairline(scale)) }
                            .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                            .frame(width: diameter, height: diameter)
                            .padding(.trailing, 1)
                    }
                // 低亮度时将读数移到另一端，不让圆形滑块遮住百分比。
                let onFill = fillWidth >= trackHeight + (compact ? 60 : 78)
                readout.foregroundStyle(onFill ? Color(white: 0.24) : HandworkStyle.textPrimary)
                    .frame(maxWidth: .infinity, alignment: onFill ? .leading : .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay {
                capsule.strokeBorder(focused ? HandworkStyle.accent : Color.primary.opacity(hovered || dragging ? 0.28 : 0.14),
                                     lineWidth: focused ? 1.5 : HandworkStyle.hairline(scale))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { drag in
                    let position = min(1, max(0, (drag.location.x - trackHeight / 2) / travel))
                    let level = reversed ? 1 - position : position
                    adjust(range.lowerBound + level * (range.upperBound - range.lowerBound))
                })
        }
        .frame(height: trackHeight)
        .help("可平滑降至 0% 全黑；所有屏幕全黑时按 Esc 恢复至 25%")
        .onHover { hovered = $0 }
        .focusable(true, interactions: .edit).focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { adjust(value + (reversed ? 0.01 : -0.01)); return .handled }
        .onKeyPress(.rightArrow) { adjust(value + (reversed ? -0.01 : 0.01)); return .handled }
        // 外观由轨道绘制，向辅助功能提供原生滑杆的角色、取值范围和百分之一步进。
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: adjust), in: range, step: 0.01) {
                Text(verbatim: label)
            }
            .accessibilityLabel(label)
            .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        }
    }

    private var readout: some View {
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: "sun.max.fill")
            Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
        .font(.system(size: compact ? 10.5 : 12.5, weight: .medium))
        .padding(.horizontal, compact ? 7 : 10)
        .fixedSize()
        .allowsHitTesting(false)
    }

    private func adjust(_ proposed: Double) {
        set(min(range.upperBound, max(range.lowerBound, (proposed * 100).rounded() / 100)))
    }
}
