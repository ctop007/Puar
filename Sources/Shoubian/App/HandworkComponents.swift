import SwiftUI

enum HandworkTone {
    case accent, neutral, warning, danger, info

    var ink: Color {
        switch self {
        case .accent: HandworkStyle.inkAccent
        case .neutral: HandworkStyle.textSecondary
        case .warning: HandworkStyle.warningInk
        case .danger: HandworkStyle.dangerInk
        case .info: HandworkStyle.info
        }
    }

    var fill: Color {
        switch self {
        case .accent: HandworkStyle.softAccent
        case .neutral: HandworkStyle.canvas
        case .warning: HandworkStyle.warningSoft
        case .danger: HandworkStyle.dangerSoft
        case .info: HandworkStyle.infoSoft
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .accent: "checkmark.circle.fill"
        case .neutral, .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "exclamationmark.octagon.fill"
        }
    }
}

struct HandworkCard<Content: View>: View {
    let padding: CGFloat
    let elevated: Bool
    let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    init(padding: CGFloat = 16, elevated: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.elevated = elevated
        self.content = content()
    }

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        content.padding(padding)
            .background {
                shape.fill(elevated ? HandworkStyle.surfaceElevated : HandworkStyle.surface)
                    .shadow(color: HandworkStyle.shadowColor(for: scheme), radius: elevated ? 5 : 2, y: elevated ? 2 : 1)
            }
            .overlay {
                shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false)
                if scheme == .dark {
                    shape.inset(by: HandworkStyle.hairline(scale))
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.055), .clear],
                                                     startPoint: .top, endPoint: .center),
                                      lineWidth: HandworkStyle.hairline(scale))
                        .allowsHitTesting(false)
                }
            }
    }
}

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
    let title: String
    @Namespace private var indicator
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @Environment(\.displayScale) private var scale
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = selection == option.value
                Button {
                    selection = option.value
                    focused = true
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.icon { Image(systemName: icon).accessibilityHidden(true) }
                        Text(verbatim: option.title).lineLimit(1)
                        if let count = option.count {
                            Text(String(count)).font(HandworkStyle.micro)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(HandworkStyle.surface.opacity(0.7), in: Capsule())
                        }
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 26)
                    .background {
                        if selected {
                            HandworkStyle.shape(HandworkStyle.Radius.button)
                                .fill(HandworkStyle.softAccent)
                                .overlay {
                                    HandworkStyle.shape(HandworkStyle.Radius.button)
                                        .strokeBorder(HandworkStyle.accent.opacity(0.40), lineWidth: HandworkStyle.hairline(scale))
                                }
                                .matchedGeometryEffect(id: "selection", in: indicator)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false)
                .accessibilityLabel(option.title)
                .accessibilityValue(option.count.map { "\($0) 项" } ?? "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.field))
        .overlay {
            HandworkStyle.shape(HandworkStyle.Radius.field)
                .strokeBorder(focused ? HandworkStyle.accent : HandworkStyle.stroke,
                              lineWidth: focused ? 1.5 : HandworkStyle.hairline(scale)).allowsHitTesting(false)
        }
        .opacity(enabled ? 1 : 0.55)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: selection)
        .focusable(enabled, interactions: .edit).focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(direction == .rightToLeft ? 1 : -1); return .handled }
        .onKeyPress(.rightArrow) { step(direction == .rightToLeft ? -1 : 1); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
        .accessibilityAdjustableAction { adjustment in
            switch adjustment {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ offset: Int) {
        guard enabled else { return }
        guard let current = options.firstIndex(where: { $0.value == selection }) else {
            if let option = offset > 0 ? options.first : options.last { selection = option.value }
            return
        }
        let next = current + offset
        if options.indices.contains(next) { selection = options[next].value }
    }
}

struct HandworkKeycap: View {
    let text: String
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10.5, weight: .regular)).monospacedDigit()
            .foregroundStyle(HandworkStyle.textSecondary).lineLimit(1).fixedSize()
            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
            .background(HandworkStyle.textSecondary.opacity(0.065), in: HandworkStyle.shape(4))
    }
}

struct HandworkBadge: View {
    let text: String
    var icon: String? = nil
    var tone: HandworkTone = .neutral
    var dot = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
            } else if dot {
                Circle().fill(tone.ink).frame(width: 5, height: 5).accessibilityHidden(true)
            }
            Text(verbatim: text).lineLimit(1)
        }
        .font(HandworkStyle.micro).foregroundStyle(tone.ink)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(tone.fill, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

struct HandworkSectionHeader<Trailing: View>: View {
    let title: String
    let count: Int?
    let subtitle: String?
    let trailing: Trailing

    init(title: String, count: Int? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    init(title: String, count: Int? = nil, subtitle: String? = nil) where Trailing == EmptyView {
        self.init(title: title, count: count, subtitle: subtitle) { EmptyView() }
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(verbatim: title).font(HandworkStyle.sectionTitle).foregroundStyle(HandworkStyle.textPrimary)
                    if let count { HandworkBadge(text: String(count)) }
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(verbatim: subtitle).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary) }
            }
            Spacer(minLength: 4)
            trailing
        }
    }
}

struct HandworkEmptyState: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(RadialGradient(colors: [HandworkStyle.softAccent, HandworkStyle.softAccent.opacity(0)],
                                             center: .center, startRadius: 15, endRadius: 33))
                Circle().strokeBorder(HandworkStyle.accent.opacity(0.20)).padding(7)
                Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(HandworkStyle.inkAccent)
            }.frame(width: 66, height: 66).accessibilityHidden(true)
            Text(verbatim: title).font(HandworkStyle.sectionTitle).foregroundStyle(HandworkStyle.textPrimary)
            if let detail {
                Text(verbatim: detail).font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 310)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(HandworkPrimaryButtonStyle()).padding(.top, 4)
            }
        }.multilineTextAlignment(.center).padding(14).frame(maxWidth: .infinity)
    }
}

struct HandworkStatusBanner: View {
    var tone: HandworkTone = .info
    var icon: String? = nil
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon ?? tone.symbol).foregroundStyle(tone.ink).accessibilityHidden(true)
            Text(verbatim: message).font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.textPrimary)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
    }
}

struct HandworkPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HandworkButtonFace(configuration: configuration, kind: .primary) }
}

struct HandworkSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HandworkButtonFace(configuration: configuration, kind: .secondary) }
}

struct HandworkGhostIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HandworkButtonFace(configuration: configuration, kind: .ghost) }
}

struct HandworkDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HandworkButtonFace(configuration: configuration, kind: .destructive) }
}

struct HandworkSidebarRowStyle: ButtonStyle {
    let selected: Bool
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, selected: selected, compact: compact)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let compact: Bool
        @State private var hovered = false
        @Environment(\.displayScale) private var scale

        var body: some View {
            let shape = HandworkStyle.shape(9)
            configuration.label
                .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                .padding(.leading, 13).padding(.trailing, 9)
                .frame(maxWidth: .infinity, minHeight: compact ? 24 : 31, alignment: .leading)
                .background {
                    if selected {
                        shape.fill(HandworkStyle.softAccent)
                            .overlay {
                                shape.strokeBorder(HandworkStyle.accent.opacity(0.35), lineWidth: HandworkStyle.hairline(scale))
                            }
                            .overlay(alignment: .leading) {
                                Capsule().fill(HandworkStyle.accent).frame(width: 3, height: 16).padding(.leading, 4)
                            }
                    } else if hovered || configuration.isPressed {
                        shape.fill(HandworkStyle.canvas)
                    }
                }
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}

private struct HandworkButtonFace: View {
    enum Kind { case primary, secondary, ghost, destructive }
    let configuration: ButtonStyleConfiguration
    let kind: Kind
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.displayScale) private var scale

    private var highlighted: Bool { enabled && (hovered || configuration.isPressed) }
    private var fill: Color {
        if !enabled && kind == .primary { return HandworkStyle.canvas }
        return switch kind {
        case .primary: highlighted ? HandworkStyle.accentHover : HandworkStyle.accent
        case .secondary: highlighted ? HandworkStyle.canvas : HandworkStyle.surfaceElevated
        case .ghost: highlighted ? HandworkStyle.softAccent : .clear
        case .destructive: HandworkStyle.dangerSoft
        }
    }

    private var ink: Color {
        if !enabled && kind == .primary { return HandworkStyle.textTertiary }
        return switch kind {
        case .primary: HandworkStyle.onAccent
        case .secondary: HandworkStyle.textPrimary
        case .ghost: highlighted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary
        case .destructive: HandworkStyle.dangerInk
        }
    }

    var body: some View {
        let small = controlSize == .mini || controlSize == .small
        let height: CGFloat = small ? 24 : 30
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        configuration.label
            .font(.system(size: small ? 11.5 : 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, kind == .ghost ? 0 : (small ? 8 : 11))
            .frame(minWidth: kind == .ghost ? height : nil, minHeight: height)
            .background(fill, in: shape)
            .overlay {
                if kind == .secondary || kind == .destructive || (!enabled && kind == .primary) {
                    let stroke = kind == .destructive ? HandworkStyle.danger.opacity(highlighted ? 0.65 : 0.22)
                        : (!enabled && kind == .primary ? HandworkStyle.stroke
                           : (highlighted ? HandworkStyle.strokeStrong : HandworkStyle.stroke))
                    shape.strokeBorder(stroke, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : (kind == .primary ? 0.9 : 0.48))
            .onHover { hovered = $0 }
    }
}

/// 统一品牌松青开关样式，避免非活跃窗口下系统原生开关淡化为灰白难以辨认。
struct HandworkSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        SwitchRow(configuration: configuration)
    }

    private struct SwitchRow: View {
        let configuration: ToggleStyleConfiguration
        @State private var hovered = false
        @Environment(\.labelsVisibility) private var labelsVisibility
        @Environment(\.isEnabled) private var enabled
        @Environment(\.displayScale) private var scale
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let on = configuration.isOn
            let offFill = scheme == .dark ? HandworkStyle.surfaceElevated : HandworkStyle.strokeStrong.opacity(0.68)
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 8) {
                    if labelsVisibility != .hidden { configuration.label }
                    Capsule()
                        .fill(on ? HandworkStyle.accent : offFill)
                        .frame(width: 34, height: 19)
                        .overlay {
                            Capsule().strokeBorder(on ? HandworkStyle.accentHover.opacity(0.35) : HandworkStyle.strokeStrong,
                                                   lineWidth: HandworkStyle.hairline(scale))
                        }
                        .overlay(alignment: on ? .trailing : .leading) {
                            Circle().fill(.white).frame(width: 15, height: 15)
                                .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.16), radius: 1.5, y: 0.8)
                                .padding(.horizontal, 2)
                        }
                        .scaleEffect(hovered && enabled ? 1.03 : 1)
                        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82), value: on)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovered = $0 }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .toggleStyle(.switch)
            }
        }
    }
}

struct HandworkDivider: View {
    var vertical = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let line = HandworkStyle.hairline(scale)
        Rectangle().fill(HandworkStyle.stroke)
            .frame(width: vertical ? line : nil, height: vertical ? nil : line)
            .accessibilityHidden(true)
    }
}
