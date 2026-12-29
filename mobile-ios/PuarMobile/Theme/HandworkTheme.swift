import Observation
import Photos
import PhotosUI
import PuarShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// ─── 一、跨端共享的 6 套动态品牌主题色管理器

/// Puar iOS 动态主题色总控单例（通过 `SharedAppGroupStorage` 持久化，与 `PuarKeyboardExtension` 实时共享）。
@MainActor
@Observable
final class HandworkThemeManager {
    static let shared = HandworkThemeManager()

    private let storage: SharedAppGroupStorage
    private(set) var accentRGB: UInt32
    private(set) var palette: PuarAccentRGBPalette

    init(storage: SharedAppGroupStorage = SharedAppGroupStorage()) {
        self.storage = storage
        let saved = storage.accentThemeRGB
        self.accentRGB = saved
        self.palette = PuarAccentRGBPalette(rgb: saved)
    }

    /// 切换为指定的 24 位 RGB 主题色并同步写入 App Group。
    func select(_ rgb: UInt32) {
        guard rgb <= 0xFFFFFF, rgb != accentRGB else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        accentRGB = rgb
        palette = PuarAccentRGBPalette(rgb: rgb)
        storage.accentThemeRGB = rgb
    }

    /// 从 App Group 重新同步最新主题色。
    func reloadFromStorage() {
        let latest = storage.accentThemeRGB
        if latest != accentRGB {
            accentRGB = latest
            palette = PuarAccentRGBPalette(rgb: latest)
        }
    }

    var currentPresetName: String {
        PuarThemeAccentPreset.presetName(for: accentRGB)
    }
}

// ─── 二、桌面端 1:1 移植的 HandworkStyle 与 ClipPalette 色彩与排版令牌

/// Puar Handwork 手作设计系统核心令牌（100% 对齐 macOS 桌面端 `HandworkStyle.swift` 与 `ClipPalette.swift`）。
enum HandworkStyle {
    /// 根据浅色与深色十六进制色值生成自适应 iOS 动态 `UIColor`。
    static func dynamicUIColor(light: UInt32, dark: UInt32, alpha: CGFloat = 1.0) -> UIColor {
        UIColor { trait in
            let hex = (trait.userInterfaceStyle == .dark) ? dark : light
            return uiColor(hex: hex, alpha: alpha)
        }
    }

    /// 根据 24 位 RGB 数值构造 `UIColor`。
    static func uiColor(hex: UInt32, alpha: CGFloat = 1.0) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// 根据浅色与深色十六进制色值生成自适应 SwiftUI `Color`。
    static func dynamicColor(light: UInt32, dark: UInt32, alpha: CGFloat = 1.0) -> Color {
        Color(uiColor: dynamicUIColor(light: light, dark: dark, alpha: alpha))
    }

    /// 根据单色十六进制数值构造静态 `Color`。
    static func staticColor(_ hex: UInt32, alpha: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    // ─── 动态主题主色（实时响应 6 套主题色切换）

    @MainActor static var accent: Color {
        let tone = HandworkThemeManager.shared.palette.fill
        return dynamicColor(light: tone.light, dark: tone.dark)
    }

    @MainActor static var accentHover: Color {
        let tone = HandworkThemeManager.shared.palette.hover
        return dynamicColor(light: tone.light, dark: tone.dark)
    }

    @MainActor static var inkAccent: Color {
        let tone = HandworkThemeManager.shared.palette.ink
        return dynamicColor(light: tone.light, dark: tone.dark)
    }

    @MainActor static var softAccent: Color {
        let tone = HandworkThemeManager.shared.palette.soft
        return dynamicColor(light: tone.light, dark: tone.dark)
    }

    @MainActor static var onAccent: Color {
        let tone = HandworkThemeManager.shared.palette.onFill
        return dynamicColor(light: tone.light, dark: tone.dark)
    }

    // ─── 画布、表面、描边与文字层次（全局唯一极简纯净色阶）

    static let canvas = dynamicColor(light: 0xF5F5F5, dark: 0x0E0F10)
    static let paperCanvas = dynamicColor(light: 0xFFFFFF, dark: 0x121315)
    static let surface = dynamicColor(light: 0xFFFFFF, dark: 0x1B1C1E)
    static let surfaceElevated = dynamicColor(light: 0xFAFAFA, dark: 0x222326)
    static let softFill = dynamicColor(light: 0xEAEAEA, dark: 0x262729)
    static let pillTrack = dynamicColor(light: 0xEAEAEA, dark: 0x262729)
    static let pillSelectedSurface = dynamicColor(light: 0xFFFFFF, dark: 0x313236)
    static let stroke = dynamicColor(light: 0xE6E6E6, dark: 0x2A2B2E)
    static let strokeStrong = dynamicColor(light: 0xD0D0D0, dark: 0x3A3B3F)

    static let textPrimary = dynamicColor(light: 0x181C1A, dark: 0xEEF2F0)
    static let textSecondary = dynamicColor(light: 0x5E6862, dark: 0x9CA8A2)
    static let textTertiary = dynamicColor(light: 0x8C9690, dark: 0x6E7A74)

    // ─── 状态与语义色调

    static let danger = dynamicColor(light: 0xD93D45, dark: 0xF0646A)
    static let dangerSoft = dynamicColor(light: 0xFDECEC, dark: 0x3A2123)
    static let dangerInk = dynamicColor(light: 0xB42B34, dark: 0xFF9396)

    static let warning = dynamicColor(light: 0xC97A18, dark: 0xEBA447)
    static let warningSoft = dynamicColor(light: 0xFDF3E3, dark: 0x382B19)
    static let warningInk = dynamicColor(light: 0x8A5310, dark: 0xF1B866)

    static let info = dynamicColor(light: 0x4663D9, dark: 0x7C96FF)
    static let infoSoft = dynamicColor(light: 0xECEFFE, dark: 0x222940)

    // ─── ClipPalette 语义色调（链接靛蓝、图片暖琥珀、片段森绿、创意靛紫、透明棋盘格）

    enum Clip {
        static let linkInk = HandworkStyle.dynamicColor(light: 0x485BA7, dark: 0xACBCFF)
        static let linkTint = HandworkStyle.dynamicColor(light: 0xECEFFE, dark: 0x262D42)

        static let imageInk = HandworkStyle.dynamicColor(light: 0x85571B, dark: 0xEDBF80)
        static let imageTint = HandworkStyle.dynamicColor(light: 0xFAF0DE, dark: 0x3A2E20)

        static let snippetInk = HandworkStyle.dynamicColor(light: 0x386A42, dark: 0xA4DCA6)
        static let snippetTint = HandworkStyle.dynamicColor(light: 0xEDF5E9, dark: 0x29392A)

        static let violetInk = HandworkStyle.dynamicColor(light: 0x6A47A6, dark: 0xC7ADFF)
        static let violetTint = HandworkStyle.dynamicColor(light: 0xF2ECFB, dark: 0x2C243B)

        static let checkerBase = HandworkStyle.dynamicColor(light: 0xF8F8F8, dark: 0x393939)
        static let checkerAlternate = HandworkStyle.dynamicColor(light: 0xDADADA, dark: 0x515151)
    }

    // ─── 连续曲率大圆角、物理像素极细描边与柔和漫反射阴影

    enum Radius {
        static let panel: CGFloat = 22
        static let card: CGFloat = 20
        static let field: CGFloat = 14
        static let button: CGFloat = 12
        static let small: CGFloat = 8
    }

    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    static func hairline(_ displayScale: CGFloat) -> CGFloat {
        1.0 / max(1.0, displayScale)
    }

    static func shadowColor(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .clear : .black.opacity(0.045)
    }

    // ─── 字体层级

    static let pageTitle = Font.system(size: 24, weight: .bold)
    static let sectionTitle = Font.system(size: 16.5, weight: .semibold)
    static let cardTitle = Font.system(size: 14.5, weight: .semibold)
    static let rowTitle = Font.system(size: 14, weight: .medium)
    static let bodyFont = Font.system(size: 13.5)
    static let caption = Font.system(size: 12)
    static let micro = Font.system(size: 11, weight: .semibold).monospacedDigit()
}

/// 兼容旧接口并提供待办 1-3 档优先级梯度色板的命名空间。
enum HandworkTheme {
    static let canvasBackground = HandworkStyle.canvas
    static let cardSurface = HandworkStyle.surface
    static let cardBorder = HandworkStyle.stroke
    static let subtleSurface = HandworkStyle.softFill
    @MainActor static var pineAccent: Color { HandworkStyle.accent }
    @MainActor static var pineSoft: Color { HandworkStyle.softAccent }
    static let inkPrimary = HandworkStyle.textPrimary
    static let inkSecondary = HandworkStyle.textSecondary
    static let inkTertiary = HandworkStyle.textTertiary
    static let warningAmber = HandworkStyle.warning
    static let dangerRed = HandworkStyle.danger

    /// 待办 1-3 档优先级精致配色梯度（1档朱砂红、2档琥珀橙、3档霁青蓝、无优先级温润白）。
    struct PriorityColors: Sendable {
        let badgeFill: Color
        let badgeInk: Color
        let rowTint: Color
        let borderColor: Color
        let dotColor: Color
    }

    static func priorityColors(for priority: TodoPriority) -> PriorityColors {
        switch priority {
        case .high:
            return PriorityColors(
                badgeFill: HandworkStyle.dynamicColor(light: 0xFDECEC, dark: 0x3C2023),
                badgeInk: HandworkStyle.dynamicColor(light: 0xBE2630, dark: 0xFF8F94),
                rowTint: HandworkStyle.dynamicColor(light: 0xFFFBFB, dark: 0x241E1F),
                borderColor: HandworkStyle.dynamicColor(light: 0xF3D0D2, dark: 0x543033),
                dotColor: HandworkStyle.dynamicColor(light: 0xD93D45, dark: 0xF0646A)
            )
        case .medium:
            return PriorityColors(
                badgeFill: HandworkStyle.dynamicColor(light: 0xFDF3E3, dark: 0x3A2B19),
                badgeInk: HandworkStyle.dynamicColor(light: 0x9C580B, dark: 0xF4BA6A),
                rowTint: HandworkStyle.dynamicColor(light: 0xFFFDFA, dark: 0x24211D),
                borderColor: HandworkStyle.dynamicColor(light: 0xF1DFC2, dark: 0x524027),
                dotColor: HandworkStyle.dynamicColor(light: 0xC97A18, dark: 0xEBA447)
            )
        case .low:
            return PriorityColors(
                badgeFill: HandworkStyle.dynamicColor(light: 0xECEFFE, dark: 0x222A42),
                badgeInk: HandworkStyle.dynamicColor(light: 0x3A56C4, dark: 0x9EB2FF),
                rowTint: HandworkStyle.dynamicColor(light: 0xFBFDFF, dark: 0x1E2229),
                borderColor: HandworkStyle.dynamicColor(light: 0xD4DDF8, dark: 0x364366),
                dotColor: HandworkStyle.dynamicColor(light: 0x4663D9, dark: 0x7C96FF)
            )
        case .none:
            return PriorityColors(
                badgeFill: HandworkStyle.softFill,
                badgeInk: HandworkStyle.textSecondary,
                rowTint: HandworkStyle.surface,
                borderColor: HandworkStyle.stroke,
                dotColor: HandworkStyle.textTertiary
            )
        }
    }
}

// ─── 三、高定语义色调枚举

/// Handwork 徽章、提示横幅与图标底座的统一语义色调。
enum HandworkTone: Sendable {
    case accent
    case neutral
    case warning
    case danger
    case info
    case link
    case media
    case snippet
    case violet

    @MainActor var ink: Color {
        switch self {
        case .accent: HandworkStyle.inkAccent
        case .neutral: HandworkStyle.textSecondary
        case .warning: HandworkStyle.warningInk
        case .danger: HandworkStyle.dangerInk
        case .info: HandworkStyle.info
        case .link: HandworkStyle.Clip.linkInk
        case .media: HandworkStyle.Clip.imageInk
        case .snippet: HandworkStyle.Clip.snippetInk
        case .violet: HandworkStyle.Clip.violetInk
        }
    }

    @MainActor var fill: Color {
        switch self {
        case .accent: HandworkStyle.softAccent
        case .neutral: HandworkStyle.softFill
        case .warning: HandworkStyle.warningSoft
        case .danger: HandworkStyle.dangerSoft
        case .info: HandworkStyle.infoSoft
        case .link: HandworkStyle.Clip.linkTint
        case .media: HandworkStyle.Clip.imageTint
        case .snippet: HandworkStyle.Clip.snippetTint
        case .violet: HandworkStyle.Clip.violetTint
        }
    }

    var defaultSymbol: String {
        switch self {
        case .accent: "checkmark.circle.fill"
        case .neutral, .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "exclamationmark.octagon.fill"
        case .link: "link"
        case .media: "photo"
        case .snippet: "bookmark.fill"
        case .violet: "sparkles"
        }
    }
}

// ─── 四、桌面端 1:1 复刻的 iOS 高定 Handwork 原子组件库

/// 1. `HandworkCard`：20pt 连续曲率无框纯白大圆角浮卡（浅色模式零生硬外框，以柔和漫反射微阴影自然浮出；深色模式配微弱内高光描边）。
struct HandworkCard<Content: View>: View {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = HandworkStyle.Radius.card
    var elevated: Bool = false
    var customFill: Color? = nil
    var customStroke: Color? = nil
    let content: Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    init(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = HandworkStyle.Radius.card,
        elevated: Bool = false,
        fill: Color? = nil,
        stroke: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.customFill = fill
        self.customStroke = stroke
        self.content = content()
    }

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let resolvedFill = customFill ?? (elevated ? HandworkStyle.surfaceElevated : HandworkStyle.surface)
        let hairline = HandworkStyle.hairline(scale)

        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(resolvedFill)
                .shadow(
                    color: HandworkStyle.shadowColor(for: scheme),
                    radius: elevated ? 11 : 8,
                    y: elevated ? 3.5 : 2
                )
        }
        .overlay {
            if let customStroke {
                shape.strokeBorder(customStroke, lineWidth: hairline)
                    .allowsHitTesting(false)
            } else if scheme == .dark {
                shape.strokeBorder(Color.white.opacity(0.05), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 2. `HandworkSegmentedPicker`：全圆角无边框柔和浮选胶囊轨（选中项纯净浮白胶囊配微投影，数字计数轻巧伴随无灰框）。
struct HandworkSegmentedPicker<Selection: Hashable>: View {
    struct Option: Identifiable {
        let value: Selection
        let title: String
        var icon: String? = nil
        var count: Int? = nil
        var id: Selection { value }
    }

    let options: [Option]
    @Binding var selection: Selection
    var title: String = "分段选择"

    @Namespace private var indicatorNamespace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                let selected = (selection == option.value)
                Button {
                    guard selection != option.value else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    selection = option.value
                } label: {
                    HStack(spacing: 4) {
                        if let icon = option.icon {
                            Image(systemName: icon)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: option.title)
                            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                        if let count = option.count {
                            Text(String(count))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(selected ? HandworkStyle.textSecondary : HandworkStyle.textTertiary)
                        }
                    }
                    .foregroundStyle(selected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background {
                        if selected {
                            Capsule()
                                .fill(HandworkStyle.pillSelectedSurface)
                                .shadow(
                                    color: scheme == .dark ? .clear : .black.opacity(0.065),
                                    radius: 4.5,
                                    y: 1.5
                                )
                                .matchedGeometryEffect(id: "handwork_seg_indicator", in: indicatorNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityValue(option.count.map { "\($0) 项" } ?? "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3.5)
        .background(HandworkStyle.pillTrack, in: Capsule())
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// 3. `HandworkSearchField`：小米笔记标志性全圆角无边框胶囊搜索栏（高度 42pt，柔和浅灰/深炭填充，零生硬外框）。
struct HandworkSearchField: View {
    let placeholder: String
    @Binding var text: String
    var surfaceFill: Color = HandworkStyle.pillTrack
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8.5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isFocused ? HandworkStyle.accent : HandworkStyle.textTertiary)
                .accessibilityHidden(true)

            TextField(placeholder, text: $text)
                .font(.system(size: 14.5))
                .foregroundStyle(HandworkStyle.textPrimary)
                .focused($isFocused)
                .submitLabel(.search)
                .onSubmit { onSubmit?() }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索内容")
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 42)
        .background(surfaceFill, in: Capsule())
        .animation(.easeOut(duration: 0.16), value: isFocused)
    }
}

/// 3b. `HandworkSoftField`：无边框大圆角柔和填充通用输入胶囊。
struct HandworkSoftField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String? = nil
    var isSecure: Bool = false
    var keyboardType: UIKeyboardType = .default
    var submitLabel: SubmitLabel = .done
    var surfaceFill: Color = HandworkStyle.pillTrack
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)

        HStack(spacing: 8.5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isFocused ? HandworkStyle.accent : HandworkStyle.textTertiary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }

            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(.system(size: 14.5))
            .foregroundStyle(HandworkStyle.textPrimary)
            .keyboardType(keyboardType)
            .focused($isFocused)
            .submitLabel(submitLabel)
            .onSubmit { onSubmit?() }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14.5))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空输入")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 42)
        .background(surfaceFill, in: shape)
        .animation(.easeOut(duration: 0.16), value: isFocused)
    }
}

/// 4. `HandworkFilterPill`：全圆角无边框软胶囊筛选芯片（未选中纯白无框带微影，选中柔和淡底 + 主题色半粗体）。
struct HandworkFilterPill: View {
    let title: String
    let isSelected: Bool
    var icon: String? = nil
    var dotColor: Color? = nil
    var count: Int? = nil
    var activeTone: HandworkTone = .accent
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let activeInk = activeTone.ink
        let activeFill = activeTone.fill

        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? activeInk : HandworkStyle.textSecondary)
                }

                Text(verbatim: title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? activeInk : HandworkStyle.textSecondary)
                    .lineLimit(1)

                if let count {
                    Text(String(count))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isSelected ? activeInk.opacity(0.85) : HandworkStyle.textTertiary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7.5)
            .background {
                Capsule()
                    .fill(isSelected ? activeFill : HandworkStyle.surface)
                    .shadow(
                        color: (isSelected || scheme == .dark) ? .clear : .black.opacity(0.038),
                        radius: 4,
                        y: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 5. `HandworkIconTile`：38~44pt `.continuous` 柔和色块衬底 SF Symbol 图标底座。
struct HandworkIconTile: View {
    let symbol: String
    var tone: HandworkTone = .accent
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 11
    var symbolSize: CGFloat = 17
    var customFill: Color? = nil
    var customInk: Color? = nil

    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let ink = customInk ?? tone.ink
        let fill = customFill ?? tone.fill

        ZStack {
            shape.fill(fill)
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 6. `HandworkEmptyState`：空气感双层主题色弥散光晕圆环 + 精致图标 + 温润标题/副标题 + 主行动按钮。
struct HandworkEmptyState: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                HandworkStyle.accent.opacity(0.16),
                                HandworkStyle.accent.opacity(0.05),
                                HandworkStyle.accent.opacity(0.0)
                            ],
                            center: .center,
                            startRadius: 16,
                            endRadius: 46
                        )
                    )
                    .frame(width: 92, height: 92)

                Circle()
                    .fill(HandworkStyle.softAccent)
                    .frame(width: 60, height: 60)

                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent)
            }
            .accessibilityHidden(true)

            Text(verbatim: title)
                .font(.system(size: 17.5, weight: .semibold))
                .foregroundStyle(HandworkStyle.textPrimary)

            if let detail {
                Text(verbatim: detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 296)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }
}

/// 精致胶囊状态徽章（同时兼容语义 `tone` 与自定义背景/前景色）。
struct HandworkBadge: View {
    let text: String
    var icon: String? = nil
    var tone: HandworkTone = .accent
    var dot: Bool = false
    var customBackground: Color? = nil
    var customForeground: Color? = nil

    init(
        text: String,
        icon: String? = nil,
        tone: HandworkTone = .accent,
        dot: Bool = false
    ) {
        self.text = text
        self.icon = icon
        self.tone = tone
        self.dot = dot
    }

    init(text: String, background: Color, foreground: Color, icon: String? = nil) {
        self.text = text
        self.icon = icon
        self.customBackground = background
        self.customForeground = foreground
    }

    var body: some View {
        let fg = customForeground ?? tone.ink
        let bg = customBackground ?? tone.fill

        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            } else if dot {
                Circle()
                    .fill(fg)
                    .frame(width: 5.5, height: 5.5)
                    .accessibilityHidden(true)
            }
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(HandworkStyle.micro)
        .foregroundStyle(fg)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(bg, in: Capsule())
    }
}

/// 分区标题栏（左侧标题 + 可选计数徽章 + 副标题，右侧自定义操作区）。
struct HandworkSectionHeader<Trailing: View>: View {
    let title: String
    let count: Int?
    let subtitle: String?
    let trailing: Trailing

    init(
        title: String,
        count: Int? = nil,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.count = count
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    init(title: String, count: Int? = nil, subtitle: String? = nil) where Trailing == EmptyView {
        self.init(title: title, count: count, subtitle: subtitle) { EmptyView() }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(verbatim: title)
                        .font(HandworkStyle.sectionTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    if let count {
                        HandworkBadge(text: String(count), tone: .neutral)
                    }
                }
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
    }
}

/// 物理像素极细分割线。
struct HandworkDivider: View {
    var vertical: Bool = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let line = HandworkStyle.hairline(scale)
        Rectangle()
            .fill(HandworkStyle.stroke)
            .frame(width: vertical ? line : nil, height: vertical ? nil : line)
            .accessibilityHidden(true)
    }
}

// ─── 五、Handwork 按钮与开关高定样式

struct HandworkPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        HandworkButtonSurface(configuration: configuration, kind: .primary, compact: compact)
    }
}

struct HandworkSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        HandworkButtonSurface(configuration: configuration, kind: .secondary, compact: compact)
    }
}

struct HandworkDestructiveButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        HandworkButtonSurface(configuration: configuration, kind: .destructive, compact: compact)
    }
}

private struct HandworkButtonSurface: View {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    let configuration: ButtonStyleConfiguration
    let kind: Kind
    let compact: Bool

    @Environment(\.isEnabled) private var enabled
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pressed = enabled && configuration.isPressed
        let shape = Capsule()

        let fill: Color = {
            if !enabled && kind == .primary { return HandworkStyle.softFill }
            switch kind {
            case .primary: return pressed ? HandworkStyle.accentHover : HandworkStyle.accent
            case .secondary: return pressed ? HandworkStyle.stroke : HandworkStyle.softFill
            case .destructive: return pressed ? HandworkStyle.danger.opacity(0.22) : HandworkStyle.dangerSoft
            }
        }()

        let ink: Color = {
            if !enabled && kind == .primary { return HandworkStyle.textTertiary }
            switch kind {
            case .primary: return HandworkStyle.onAccent
            case .secondary: return HandworkStyle.textPrimary
            case .destructive: return HandworkStyle.dangerInk
            }
        }()

        configuration.label
            .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(minHeight: compact ? 32 : 40)
            .background(fill, in: shape)
            .scaleEffect(pressed ? 0.975 : 1.0)
            .opacity(enabled ? 1.0 : 0.55)
            .animation(.easeOut(duration: 0.14), value: pressed)
    }
}

/// 6 套桌面端同款主题色圆点选择器（`HandworkAccentChooser`）。
struct HandworkAccentChooser: View {
    @Bindable var themeManager = HandworkThemeManager.shared

    var body: some View {
        HStack(spacing: 10) {
            ForEach(PuarThemeAccentPreset.allPresets) { preset in
                let selected = (preset.rgb == themeManager.accentRGB)
                Button {
                    themeManager.select(preset.rgb)
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(HandworkStyle.staticColor(preset.rgb))
                                .frame(width: 24, height: 24)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(2.5)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    selected ? HandworkStyle.inkAccent : Color.clear,
                                    lineWidth: 1.5
                                )
                        }

                        Text(preset.name)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.name)主题色")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

// ─── 六、桌面端 ClipPalette 1:1 复刻的透明棋盘格与真实圆角色块预览

/// 棋盘格透明通道背景网格（当颜色值 alpha < 1 时渲染）。
struct ClipboardTransparencyGrid: View {
    var side: CGFloat = 7
    var base: Color = HandworkStyle.Clip.checkerBase
    var ink: Color = HandworkStyle.Clip.checkerAlternate

    var body: some View {
        Canvas { context, size in
            var squares = Path()
            let rows = Int(ceil(size.height / side))
            let cols = Int(ceil(size.width / side))
            for row in 0..<rows {
                for column in stride(from: row % 2, to: cols, by: 2) {
                    squares.addRect(
                        CGRect(
                            x: CGFloat(column) * side,
                            y: CGFloat(row) * side,
                            width: side,
                            height: side
                        )
                    )
                }
            }
            context.fill(squares, with: .color(ink))
        }
        .background(base)
        .accessibilityHidden(true)
    }
}

/// 剪贴板颜色色块高清圆角预览（支持 `#RRGGBB` / `rgba(...)` 实色与半透明棋盘格）。
struct ClipSwatchPreview: View {
    let swatch: ClipColorSwatchValue
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 10
    var checkSize: CGFloat = 6

    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let swatchColor = Color(
            .sRGB,
            red: Double(swatch.red) / 255.0,
            green: Double(swatch.green) / 255.0,
            blue: Double(swatch.blue) / 255.0,
            opacity: swatch.alpha
        )

        swatchColor
            .frame(width: size, height: size)
            .background {
                if swatch.alpha < 0.9995 {
                    ClipboardTransparencyGrid(side: checkSize)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    HandworkStyle.textPrimary.opacity(0.20),
                    lineWidth: HandworkStyle.hairline(scale)
                )
            }
            .accessibilityHidden(true)
    }
}

// ─── 七、跨模块共用的全屏双指缩放灯箱查看器（支持保存系统相册与原生分享）

/// 全屏高清图片双指缩放、平移、保存系统相册与 `ShareLink` 导出灯箱。
struct HandworkImageLightboxModal: View {
    let title: String
    let fileURL: URL?
    let fallbackImage: UIImage?
    let onClose: () -> Void

    @State private var currentScale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var saveFeedback: String?

    init(title: String = "高清原图预览", fileURL: URL? = nil, fallbackImage: UIImage? = nil, onClose: @escaping () -> Void) {
        self.title = title
        self.fileURL = fileURL
        self.fallbackImage = fallbackImage
        self.onClose = onClose
    }

    private var resolvedUIImage: UIImage? {
        if let fileURL, let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            return img
        }
        return fallbackImage
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let uiImg = resolvedUIImage {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(currentScale)
                    .offset(offset)
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            if currentScale > 1.05 {
                                currentScale = 1.0
                                lastScale = 1.0
                                offset = .zero
                                lastOffset = .zero
                            } else {
                                currentScale = 2.4
                                lastScale = 2.4
                            }
                        }
                    }
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                currentScale = min(5.5, max(1.0, lastScale * val))
                            }
                            .onEnded { _ in
                                lastScale = currentScale
                                if currentScale <= 1.02 {
                                    withAnimation(.spring(response: 0.25)) {
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard currentScale > 1.02 else { return }
                                offset = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in
                                lastOffset = offset
                            }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("正在加载高清原图…")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            // 顶部与底部悬浮控制栏
            VStack {
                HStack(spacing: 12) {
                    Text(verbatim: title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer()

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.18), in: Circle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Spacer()

                if let saveFeedback {
                    Text(saveFeedback)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(HandworkStyle.accent, in: Capsule())
                        .padding(.bottom, 8)
                }

                HStack(spacing: 12) {
                    if let uiImg = resolvedUIImage {
                        Button {
                            saveImageToPhotoLibrary(uiImg)
                        } label: {
                            Label("保存到相册", systemImage: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.white.opacity(0.18), in: Capsule())
                        }

                        Button {
                            UIPasteboard.general.image = uiImg
                            showFeedback("原图已复制")
                        } label: {
                            Label("复制图片", systemImage: "doc.on.doc")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                    }

                    if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                        ShareLink(item: fileURL) {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                    }
                }
                .padding(.bottom, 22)
            }
        }
    }

    private func saveImageToPhotoLibrary(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    showFeedback("请在系统设置中开启相册写入权限")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                Task { @MainActor in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showFeedback(success ? "已保存到系统相册" : "保存失败")
                }
            }
        }
    }

    private func showFeedback(_ message: String) {
        saveFeedback = message
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if saveFeedback == message {
                saveFeedback = nil
            }
        }
    }
}

// ─── 八、系统相册原图与 4K 视频零内存拷贝流式导出工具

/// 支持通过 `FileTransferable` 直接流式复制系统相册原图或原画视频到临时磁盘路径（供快传与图床笔记共用）。
struct PickedMediaTempFile: Transferable, Sendable {
    let fileURL: URL
    let originalFileName: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PuarPhotoPicker", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let rawName = received.file.lastPathComponent
            let safeName = PuarFormatters.sanitizeFileName(rawName)
            let dest = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMediaTempFile(fileURL: dest, originalFileName: safeName)
        }
    }
}

// ─── 九、四大 Tab 统一克制顶栏、状态设置键与轻薄引导条

/// 顶部大气舒展极简导航栏（左侧 30pt Bold 紧致字距大标题，右侧 Tab 轻图标 + 无感快传图标 + 带在线状态点设置齿轮）。
struct PuarTabTopBar<Trailing: View>: View {
    let title: String
    let connectionState: PuarConnectionState
    let transferPendingCount: Int
    let hasActiveTransfer: Bool
    let onOpenTransfer: (() -> Void)?
    let onOpenSettings: () -> Void
    let trailing: Trailing

    init(
        title: String,
        connectionState: PuarConnectionState,
        transferPendingCount: Int = 0,
        hasActiveTransfer: Bool = false,
        onOpenTransfer: (() -> Void)? = nil,
        onOpenSettings: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.connectionState = connectionState
        self.transferPendingCount = transferPendingCount
        self.hasActiveTransfer = hasActiveTransfer
        self.onOpenTransfer = onOpenTransfer
        self.onOpenSettings = onOpenSettings
        self.trailing = trailing()
    }

    init(
        title: String,
        connectionState: PuarConnectionState,
        transferPendingCount: Int = 0,
        hasActiveTransfer: Bool = false,
        onOpenTransfer: (() -> Void)? = nil,
        onOpenSettings: @escaping () -> Void
    ) where Trailing == EmptyView {
        self.init(
            title: title,
            connectionState: connectionState,
            transferPendingCount: transferPendingCount,
            hasActiveTransfer: hasActiveTransfer,
            onOpenTransfer: onOpenTransfer,
            onOpenSettings: onOpenSettings
        ) {
            EmptyView()
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 6)

            HStack(spacing: 2) {
                trailing

                if let onOpenTransfer {
                    PuarTransferShortcutButton(
                        pendingCount: transferPendingCount,
                        hasActiveTransfer: hasActiveTransfer,
                        action: onOpenTransfer
                    )
                }

                PuarSettingsGearButton(
                    connectionState: connectionState,
                    action: onOpenSettings
                )
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(HandworkStyle.canvas)
    }
}

/// 顶栏 34pt 无感快传快捷图标按钮（平时静默收起呈淡灰，有待收文件或活跃传输时自动点亮主题色与精致角标）。
struct PuarTransferShortcutButton: View {
    let pendingCount: Int
    let hasActiveTransfer: Bool
    let action: () -> Void

    private var isHighlighted: Bool {
        pendingCount > 0 || hasActiveTransfer
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 15.5, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isHighlighted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(isHighlighted ? HandworkStyle.softAccent : Color.clear, in: Circle())

                if pendingCount > 0 {
                    Text(pendingCount > 9 ? "9+" : "\(pendingCount)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.onAccent)
                        .padding(.horizontal, pendingCount > 9 ? 4 : 0)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(HandworkStyle.accent, in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(HandworkStyle.canvas, lineWidth: 1.5)
                        }
                        .offset(x: 1, y: 1)
                } else if hasActiveTransfer {
                    Circle()
                        .fill(HandworkStyle.accent)
                        .frame(width: 7.5, height: 7.5)
                        .overlay {
                            Circle()
                                .stroke(HandworkStyle.canvas, lineWidth: 1.5)
                        }
                        .offset(x: -4, y: 5)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            pendingCount > 0
                ? "快传，来自电脑的 \(pendingCount) 个待收文件"
                : (hasActiveTransfer ? "快传，正在传输文件" : "打开快传")
        )
    }
}

/// 顶栏 34pt 轻巧圆形图标按钮（用于视图切换、搜索、筛选、一键投送剪贴板等高频动作，适配 375pt 窄屏）。
struct PuarToolbarIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var isActive: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isActive ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .easeOut(duration: 0.2),
                    value: isSpinning
                )
                .frame(width: 34, height: 34)
                .background(
                    isActive ? HandworkStyle.softAccent : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// 条件性待收与活跃快传单行浮条（仅当电脑发来待收文件或存在传输中任务时轻柔浮现，平时 0pt 隐藏）。
struct PuarIncomingTransferStrip: View {
    let pendingCount: Int
    let activeJobCount: Int
    let onTap: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        if pendingCount > 0 || activeJobCount > 0 {
            let shape = HandworkStyle.shape(16)
            let titleText: String = {
                if pendingCount > 0 {
                    return "来自电脑的 \(pendingCount) 个待收文件"
                }
                return "正在高速互传 \(activeJobCount) 个文件"
            }()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onTap()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: pendingCount > 0 ? "tray.and.arrow.down.fill" : "arrow.up.arrow.down.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)

                    Text(verbatim: titleText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text("查看")
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(HandworkStyle.softAccent, in: Capsule())
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background {
                    shape.fill(HandworkStyle.surface)
                        .shadow(color: HandworkStyle.shadowColor(for: scheme), radius: 7, y: 2)
                }
                .overlay {
                    if scheme == .dark {
                        shape.strokeBorder(Color.white.opacity(0.05), lineWidth: HandworkStyle.hairline(scale))
                            .allowsHitTesting(false)
                    }
                }
            }
            .buttonStyle(.plain)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

/// 固定位于每个 Tab 最右侧的「设置」齿轮按钮，右上角叠一颗 7pt 极克制跨端连接状态圆点。
struct PuarSettingsGearButton: View {
    let connectionState: PuarConnectionState
    let action: () -> Void

    private var statusDotColor: Color? {
        switch connectionState {
        case .connected:
            return HandworkStyle.accent
        case .searching, .verifying:
            return HandworkStyle.warning
        case .authRevoked:
            return HandworkStyle.danger
        case .paused:
            return HandworkStyle.textTertiary.opacity(0.65)
        case .unpaired:
            return nil
        }
    }

    private var statusAccessibilityText: String {
        switch connectionState {
        case let .connected(comp, _, _):
            return "设置，已连接电脑 \(comp.deviceName)"
        case let .searching(paired, _):
            return "设置，正在自动重连 \(paired.deviceName)"
        case let .verifying(paired, _):
            return "设置，正在与 \(paired.deviceName) 握手验证"
        case .authRevoked:
            return "设置，电脑信任凭证已失效"
        case .paused:
            return "设置，跨端连接已暂停"
        case .unpaired:
            return "设置，尚未绑定电脑"
        }
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .frame(width: 34, height: 34)

                if let dotColor = statusDotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                        .overlay {
                            Circle()
                                .stroke(HandworkStyle.canvas, lineWidth: 1.5)
                        }
                        .offset(x: -4.5, y: 5.5)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(statusAccessibilityText)
    }
}

/// 条件性单行极轻薄无框浮卡引导条（仅未绑定、凭证失效或功能关闭时按需浮现，已连接时零占位）。
struct PuarSubtleNoticeBanner: View {
    let icon: String
    let text: String
    var tone: HandworkTone = .accent
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(16)
        let hairline = HandworkStyle.hairline(scale)

        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tone.ink)

            Text(verbatim: text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if let actionTitle, let action {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    action()
                } label: {
                    Text(verbatim: actionTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(tone.ink)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(tone.fill, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background {
            shape.fill(HandworkStyle.surface)
                .shadow(
                    color: scheme == .dark ? .clear : .black.opacity(0.042),
                    radius: 7,
                    y: 2
                )
        }
        .overlay {
            if scheme == .dark {
                shape.strokeBorder(Color.white.opacity(0.05), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 小米笔记标志性 56pt 完美正圆主题色悬浮按钮（配同色系弥散柔光彩色投影与弹性按压反馈）。
struct PuarFloatingActionButton: View {
    let symbol: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(HandworkStyle.onAccent)
                .frame(width: 56, height: 56)
                .background(
                    LinearGradient(
                        colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Circle()
                )
                .shadow(color: HandworkStyle.accent.opacity(0.38), radius: 12, y: 5)
        }
        .buttonStyle(PuarFABPressStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct PuarFABPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.68), value: configuration.isPressed)
    }
}

/// 设置中心单行 6 枚温润大号圆润色点主题选择器（28pt 色点，支持窄屏单行舒适排布）。
struct HandworkCompactAccentChooser: View {
    @Bindable var themeManager = HandworkThemeManager.shared

    var body: some View {
        HStack(spacing: 11) {
            ForEach(PuarThemeAccentPreset.allPresets) { preset in
                let selected = (preset.rgb == themeManager.accentRGB)
                Button {
                    themeManager.select(preset.rgb)
                } label: {
                    ZStack {
                        Circle()
                            .fill(HandworkStyle.staticColor(preset.rgb))
                            .frame(width: 28, height: 28)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(2.5)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                selected ? HandworkStyle.inkAccent : Color.clear,
                                lineWidth: 1.8
                            )
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.name)主题色")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

