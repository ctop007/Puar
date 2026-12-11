import AppKit
import Observation
import SwiftUI

/// 单个待办优先级档位的自适应配色（兼顾浅色与深色模式可读性）。
struct TodoPriorityColorPalette: Equatable {
    let rgb: UInt32
    let tier: TodoPriority
    let nsFill: NSColor
    let nsInk: NSColor
    let nsSoft: NSColor
    let nsRowTint: NSColor
    let nsBorder: NSColor

    var fill: Color { Color(nsColor: nsFill) }
    var ink: Color { Color(nsColor: nsInk) }
    var soft: Color { Color(nsColor: nsSoft) }
    var rowTint: Color { Color(nsColor: nsRowTint) }
    var border: Color { Color(nsColor: nsBorder) }

    init(rgb: UInt32, tier: TodoPriority) {
        self.rgb = rgb
        self.tier = tier
        let base = AccentPalette.color(rgb)
        func tone(_ light: NSColor, _ dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }
        func mix(_ first: NSColor, _ other: NSColor, _ fraction: CGFloat) -> NSColor {
            let a = first.usingColorSpace(.sRGB) ?? first
            let b = other.usingColorSpace(.sRGB) ?? other
            func channel(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * fraction }
            return NSColor(srgbRed: channel(a.redComponent, b.redComponent),
                           green: channel(a.greenComponent, b.greenComponent),
                           blue: channel(a.blueComponent, b.blueComponent), alpha: 1)
        }
        func luminance(_ value: NSColor) -> CGFloat {
            let srgb = value.usingColorSpace(.sRGB) ?? value
            func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(srgb.redComponent) + 0.7152 * linear(srgb.greenComponent) + 0.0722 * linear(srgb.blueComponent)
        }

        // 确保浅色和深色模式下徽章文字与指示色均具备清晰对比度。
        var lightFill = base
        var darkFill = base
        while luminance(lightFill) > 0.26 { lightFill = mix(lightFill, .black, 0.10) }
        while luminance(darkFill) < 0.32 { darkFill = mix(darkFill, .white, 0.12) }

        var lightInk = lightFill
        var darkInk = darkFill
        while luminance(lightInk) > 0.16 { lightInk = mix(lightInk, .black, 0.12) }
        while luminance(darkInk) < 0.44 { darkInk = mix(darkInk, .white, 0.14) }

        // 按 1-3 档递减背景浓度，让梯度在列表中一眼可辨。
        let lightTintAlpha: CGFloat
        let darkTintAlpha: CGFloat
        switch tier {
        case .high:
            lightTintAlpha = 0.12
            darkTintAlpha = 0.21
        case .medium:
            lightTintAlpha = 0.085
            darkTintAlpha = 0.155
        case .low:
            lightTintAlpha = 0.055
            darkTintAlpha = 0.11
        case .none:
            lightTintAlpha = 0
            darkTintAlpha = 0
        }

        nsFill = tone(lightFill, darkFill)
        nsInk = tone(lightInk, darkInk)
        nsSoft = tone(mix(lightFill, .white, 0.87), mix(darkFill, AccentPalette.color(0x181C1B), 0.78))
        nsRowTint = tone(lightFill.withAlphaComponent(lightTintAlpha), darkFill.withAlphaComponent(darkTintAlpha))
        nsBorder = tone(lightFill.withAlphaComponent(0.32), darkFill.withAlphaComponent(0.40))
    }
}

/// 预设的 1-3 档待办优先级颜色梯度方案。
struct TodoPriorityGradientPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let high: UInt32
    let medium: UInt32
    let low: UInt32

    static let `default` = TodoPriorityGradientPreset(
        id: "classic", name: "经典红橙蓝",
        high: 0xD93D45, medium: 0xD97A18, low: 0x2B74D9
    )

    static let all: [TodoPriorityGradientPreset] = [
        .default,
        TodoPriorityGradientPreset(id: "warm", name: "赤橙金梯度", high: 0xC92A2A, medium: 0xE6771C, low: 0xC9A218),
        TodoPriorityGradientPreset(id: "cool", name: "靛蓝青梯度", high: 0x6246EA, medium: 0x2563EB, low: 0x0D9488),
        TodoPriorityGradientPreset(id: "berry", name: "酒红珊瑚暖", high: 0xB91C4A, medium: 0xE05A47, low: 0xD99B26)
    ]

    func rgb(for priority: TodoPriority) -> UInt32 {
        switch priority {
        case .high: high
        case .medium: medium
        case .low: low
        case .none: 0x8C9690
        }
    }
}

/// 全局待办优先级颜色梯度管理器，支持预设切换与每档颜色独立自定义。
@Observable
final class TodoPriorityTheme {
    static let shared = TodoPriorityTheme()
    private let defaults: UserDefaults
    private(set) var highRGB: UInt32
    private(set) var mediumRGB: UInt32
    private(set) var lowRGB: UInt32

    private static let highKey = "todo.priority.rgb.high"
    private static let mediumKey = "todo.priority.rgb.medium"
    private static let lowKey = "todo.priority.rgb.low"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func load(_ key: String, fallback: UInt32) -> UInt32 {
            guard let saved = defaults.object(forKey: key) as? NSNumber else { return fallback }
            let value = saved.int64Value
            return (0...0xFFFFFF).contains(value) ? UInt32(value) : fallback
        }
        highRGB = load(Self.highKey, fallback: TodoPriorityGradientPreset.default.high)
        mediumRGB = load(Self.mediumKey, fallback: TodoPriorityGradientPreset.default.medium)
        lowRGB = load(Self.lowKey, fallback: TodoPriorityGradientPreset.default.low)
    }

    func rgb(for priority: TodoPriority) -> UInt32 {
        switch priority {
        case .high: highRGB
        case .medium: mediumRGB
        case .low: lowRGB
        case .none: 0x8C9690
        }
    }

    func palette(for priority: TodoPriority) -> TodoPriorityColorPalette? {
        guard priority != .none else { return nil }
        return TodoPriorityColorPalette(rgb: rgb(for: priority), tier: priority)
    }

    func setColor(_ rgb: UInt32, for priority: TodoPriority) {
        guard rgb <= 0xFFFFFF else { return }
        switch priority {
        case .high:
            guard highRGB != rgb else { return }
            highRGB = rgb
            defaults.set(Int(rgb), forKey: Self.highKey)
        case .medium:
            guard mediumRGB != rgb else { return }
            mediumRGB = rgb
            defaults.set(Int(rgb), forKey: Self.mediumKey)
        case .low:
            guard lowRGB != rgb else { return }
            lowRGB = rgb
            defaults.set(Int(rgb), forKey: Self.lowKey)
        case .none:
            break
        }
    }

    func applyPreset(_ preset: TodoPriorityGradientPreset) {
        setColor(preset.high, for: .high)
        setColor(preset.medium, for: .medium)
        setColor(preset.low, for: .low)
    }

    func resetToDefault() {
        applyPreset(.default)
    }

    var activePreset: TodoPriorityGradientPreset? {
        TodoPriorityGradientPreset.all.first {
            $0.high == highRGB && $0.medium == mediumRGB && $0.low == lowRGB
        }
    }

    var isDefault: Bool { activePreset == .default }
}

/// 生成带实心圆点的菜单图标，便于在原生下拉菜单中直观分辨各档优先级颜色。
@MainActor
private func priorityMenuDotImage(for priority: TodoPriority, theme: TodoPriorityTheme) -> NSImage {
    let size = NSSize(width: 10, height: 10)
    return NSImage(size: size, flipped: false) { rect in
        let inset = rect.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(ovalIn: inset)
        if let palette = theme.palette(for: priority) {
            palette.nsFill.setFill()
            path.fill()
        } else {
            HandworkStyle.nsTextTertiary.setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }
        return true
    }
}

/// 待办行内可点击的优先级选择菜单（支持在状态栏、工作台与时间轴中一键设置 1-3 档优先级）。
struct TodoPriorityMenuButton: View {
    let priority: TodoPriority
    var compact = false
    var rowHovered = false
    let onSelect: (TodoPriority) -> Void
    var onCustomize: (() -> Void)? = nil
    private let theme = TodoPriorityTheme.shared
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let palette = theme.palette(for: priority)
        Menu {
            ForEach(TodoPriority.levels) { level in
                Button {
                    onSelect(level)
                } label: {
                    HStack {
                        Image(nsImage: priorityMenuDotImage(for: level, theme: theme))
                        Text(level.title + (priority == level ? " ✓" : ""))
                    }
                }
            }
            Button {
                onSelect(.none)
            } label: {
                HStack {
                    Image(nsImage: priorityMenuDotImage(for: .none, theme: theme))
                    Text(TodoPriority.none.title + (priority == .none ? " ✓" : ""))
                }
            }
            if let onCustomize {
                Divider()
                Button("自定义颜色梯度…", action: onCustomize)
            }
        } label: {
            if let palette {
                HStack(spacing: compact ? 3 : 4) {
                    Circle().fill(palette.fill).frame(width: compact ? 6 : 7, height: compact ? 6 : 7)
                    Text(compact ? priority.shortLabel : "\(priority.shortLabel)·\(priority.levelName)")
                        .font(.system(size: compact ? 10 : 10.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(palette.ink)
                .padding(.horizontal, compact ? 6 : 8)
                .frame(height: compact ? 19 : 23)
                .background(palette.soft, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(hovered ? palette.fill : palette.border,
                                           lineWidth: HandworkStyle.hairline(scale))
                }
            } else if !compact {
                HStack(spacing: 4) {
                    Image(systemName: "flag").font(.system(size: 10, weight: .medium))
                    Text("优先级").lineLimit(1)
                }
                .font(HandworkStyle.caption.weight(.medium))
                .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 23)
                .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(hovered ? HandworkStyle.accent : HandworkStyle.stroke,
                                           lineWidth: HandworkStyle.hairline(scale))
                }
            } else {
                Image(systemName: "flag")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(hovered ? HandworkStyle.softAccent : .clear, in: Circle())
                    .opacity(hovered || rowHovered ? 1 : 0.35)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovered = $0 }
        .help(priority == .none ? "设置优先级（1-3档）" : "优先级：\(priority.title)，点击切换")
        .accessibilityLabel("优先级：" + priority.title)
    }
}

/// 1-3 档优先级颜色梯度自定义面板（同时用于设置页与弹出配置面板）。
struct TodoPriorityColorEditor: View {
    var compact = false
    private let theme = TodoPriorityTheme.shared
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("梯度预设")
                        .font(compact ? HandworkStyle.caption.weight(.semibold) : HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Spacer(minLength: 4)
                    if !theme.isDefault {
                        Button("恢复默认") { theme.resetToDefault() }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .font(HandworkStyle.caption)
                            .controlSize(.small)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 112 : 126), spacing: 7)], spacing: 7) {
                    ForEach(TodoPriorityGradientPreset.all) { preset in
                        let selected = theme.activePreset == preset
                        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
                        Button {
                            theme.applyPreset(preset)
                        } label: {
                            HStack(spacing: 6) {
                                HStack(spacing: 3) {
                                    Circle().fill(Color(nsColor: AccentPalette.color(preset.high))).frame(width: 9, height: 9)
                                    Circle().fill(Color(nsColor: AccentPalette.color(preset.medium))).frame(width: 9, height: 9)
                                    Circle().fill(Color(nsColor: AccentPalette.color(preset.low))).frame(width: 9, height: 9)
                                }
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                }
                            }
                            .padding(.horizontal, 9).frame(height: 30)
                            .background(selected ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: shape)
                            .overlay {
                                shape.strokeBorder(selected ? HandworkStyle.accent : HandworkStyle.stroke,
                                                   lineWidth: selected ? 1.2 : HandworkStyle.hairline(scale))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("预设：" + preset.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            HandworkDivider()

            VStack(alignment: .leading, spacing: 7) {
                Text("自定义各档颜色")
                    .font(compact ? HandworkStyle.caption.weight(.semibold) : HandworkStyle.rowTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                ForEach(TodoPriority.levels) { level in
                    tierRow(for: level)
                }
            }
        }
        .padding(compact ? 14 : 16)
        .frame(width: compact ? 290 : nil)
    }

    private func tierRow(for level: TodoPriority) -> some View {
        let palette = theme.palette(for: level)
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        return HStack(spacing: 8) {
            Capsule()
                .fill(palette?.fill ?? HandworkStyle.accent)
                .frame(width: 4, height: 18)
            Image(systemName: "circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette?.fill ?? HandworkStyle.textSecondary)
            Text(level.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
            Spacer(minLength: 4)
            Text(level.shortLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette?.ink ?? HandworkStyle.textSecondary)
                .padding(.horizontal, 7).frame(height: 20)
                .background(palette?.soft ?? HandworkStyle.surfaceElevated, in: Capsule())
            ColorPicker(level.title, selection: Binding(
                get: { Color(nsColor: AccentPalette.color(theme.rgb(for: level))) },
                set: { if let rgb = AccentPalette.value(of: NSColor($0)) { theme.setColor(rgb, for: level) } }
            ), supportsOpacity: false)
            .labelsHidden()
            .accessibilityLabel("自定义" + level.title + "颜色")
            .help("点击自定义" + level.title + "颜色")
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(palette?.rowTint ?? .clear, in: shape)
        .overlay {
            shape.strokeBorder(palette?.border.opacity(0.65) ?? HandworkStyle.stroke,
                               lineWidth: HandworkStyle.hairline(scale))
        }
    }
}

/// 跨视图复用的待办拖动重排状态机，避免依赖 AppKit 跨窗体拖拽会话而与状态栏非激活面板冲突。
@MainActor
final class TodoDragReorderState: ObservableObject {
    @Published private(set) var draggingID: UUID?
    @Published private(set) var dropTargetID: UUID?
    @Published private(set) var dropAfter = false
    @Published private(set) var dragOffsetY: CGFloat = 0
    private var frames: [UUID: CGRect] = [:]
    private var dragStartMidY: CGFloat = 0

    func updateFrame(_ frame: CGRect, for id: UUID) {
        // 拖动进行中不覆盖起始位置，避免视觉偏移影响目标命中计算。
        if draggingID == id { return }
        frames[id] = frame
    }

    func pruneFrames(keeping ids: Set<UUID>) {
        frames = frames.filter { ids.contains($0.key) }
    }

    func updateDrag(id: UUID, translationY: CGFloat, orderedIDs: [UUID]) {
        if draggingID != id {
            draggingID = id
            dragStartMidY = frames[id]?.midY ?? 0
        }
        dragOffsetY = translationY
        let currentY = dragStartMidY + translationY
        guard let fromIndex = orderedIDs.firstIndex(of: id) else { return }

        var bestID: UUID?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for candidate in orderedIDs {
            guard let frame = frames[candidate] else { continue }
            let distance = abs(currentY - frame.midY)
            if distance < bestDistance {
                bestDistance = distance
                bestID = candidate
            }
        }
        if let bestID, bestID != id, let toIndex = orderedIDs.firstIndex(of: bestID) {
            dropTargetID = bestID
            dropAfter = toIndex > fromIndex
        } else {
            dropTargetID = nil
            dropAfter = false
        }
    }

    func finishDrag(commit: (UUID, UUID) -> Void) {
        let source = draggingID
        let target = dropTargetID
        draggingID = nil
        dropTargetID = nil
        dropAfter = false
        dragOffsetY = 0
        if let source, let target, source != target {
            commit(source, target)
        }
    }

    func cancel() {
        draggingID = nil
        dropTargetID = nil
        dropAfter = false
        dragOffsetY = 0
    }
}

/// 拖动重排时的插入位置高亮线。
struct TodoDropIndicator: View {
    let visible: Bool

    var body: some View {
        if visible {
            HStack(spacing: 3) {
                Circle().fill(HandworkStyle.accent).frame(width: 5, height: 5)
                Rectangle().fill(HandworkStyle.accent).frame(height: 2)
            }
            .padding(.horizontal, 4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
