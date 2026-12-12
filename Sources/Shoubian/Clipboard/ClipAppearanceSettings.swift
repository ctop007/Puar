import SwiftUI

struct ClipAppearanceSettings: View {
    @ObservedObject var controller: ClipboardController
    var shortcut: String?
    var configureShortcut: (() -> Void)?
    @Environment(\.displayScale) private var scale

    var body: some View {
        PreferenceCard("面板外观") {
            PreferenceRow("显示样式") {
                HStack(spacing: 10) {
                    ForEach(ClipPresentation.allCases, id: \.self) { style in
                        let selected = controller.presentation == style
                        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
                        Button {
                            controller.setPresentation(style)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ClipDesktopPreview(style: style, edge: controller.edge)
                                    .frame(width: 126, height: 68)
                                    .clipShape(HandworkStyle.shape(HandworkStyle.Radius.small))
                                HStack(spacing: 4) {
                                    Text(style.title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                                    Spacer(minLength: 4)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8.5, weight: .bold)).foregroundStyle(HandworkStyle.onAccent)
                                            .frame(width: 14, height: 14).background(HandworkStyle.accent, in: Circle())
                                            .accessibilityHidden(true)
                                    } else {
                                        Circle().strokeBorder(HandworkStyle.strokeStrong, lineWidth: 1)
                                            .frame(width: 14, height: 14).accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, 4)
                                .padding(.bottom, 2)
                            }
                            .padding(6)
                            .frame(width: 138)
                            .background(selected ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated)
                            .clipShape(shape)
                            .overlay {
                                shape.strokeBorder(selected ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                                                   lineWidth: selected ? 2 : HandworkStyle.hairline(scale))
                                    .allowsHitTesting(false)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(style == .caret ? "在输入位置附近展开列表" : "在屏幕边缘展开卡片")
                        .accessibilityLabel(style.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 3)
            }
            if controller.presentation == .caret {
                PreferenceRule()
                PreferenceRow("默认展示条数") {
                    Picker("默认展示条数", selection: Binding(
                        get: { controller.caretVisibleCount },
                        set: { controller.setPreference($0, key: ClipPref.caretVisibleCount) }
                    )) {
                        ForEach(ClipPref.caretVisibleCountOptions, id: \.self) { Text("\($0) 条").tag($0) }
                    }
                    .labelsHidden().monospacedDigit().fixedSize()
                }
                PreferenceRule()
                PreferenceRow("默认宽度") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(controller.caretWidth) },
                                set: { controller.setPreference(Int($0.rounded()), key: ClipPref.caretWidth) }
                            ),
                            in: Double(ClipPref.minCaretWidth)...Double(ClipPref.maxCaretWidth)
                        )
                        .frame(width: 150)
                        .accessibilityLabel("默认宽度").accessibilityValue("\(Int(controller.caretWidth)) 点")
                        Text("\(Int(controller.caretWidth)) pt")
                            .font(HandworkStyle.bodyFont).monospacedDigit()
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                PreferenceRule()
                PreferenceRow("最大高度") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(controller.caretMaxHeight) },
                                set: { controller.setPreference(Int($0.rounded()), key: ClipPref.caretMaxHeight) }
                            ),
                            in: Double(ClipPref.minCaretMaxHeight)...Double(ClipPref.maxCaretMaxHeight)
                        )
                        .frame(width: 150)
                        .accessibilityLabel("最大高度").accessibilityValue("\(Int(controller.caretMaxHeight)) 点")
                        Text("\(Int(controller.caretMaxHeight)) pt")
                            .font(HandworkStyle.bodyFont).monospacedDigit()
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            } else {
                PreferenceRule()
                PreferenceRow("停靠位置") {
                    HandworkSegmentedPicker(
                        options: ClipPanelEdge.allCases.map { .init(value: $0, title: $0.title) },
                        selection: Binding(get: { controller.edge }, set: { controller.setPresentation(.shelf, edge: $0) }),
                        title: "停靠位置"
                    )
                    .frame(maxWidth: 246)
                }
            }
            PreferenceRule()
            PreferenceRow("片段分类筛选") {
                HandworkSegmentedPicker(
                    options: ClipSnippetFilterStyle.allCases.map { .init(value: $0, title: $0.title) },
                    selection: Binding(
                        get: { controller.snippetFilterStyle },
                        set: { controller.setPreference($0.rawValue, key: ClipPref.snippetFilterStyle) }
                    ),
                    title: "片段分类筛选"
                )
                .frame(maxWidth: 196)
            }
            PreferenceRule()
            HStack(spacing: 10) {
                if let configureShortcut, let shortcut {
                    Button(action: configureShortcut) {
                        HStack(spacing: 8) {
                            Text("呼出快捷键").font(HandworkStyle.rowTitle)
                            HandworkKeycap(text: shortcut)
                        }.padding(.horizontal, 4)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .accessibilityLabel("呼出快捷键").accessibilityValue(shortcut)
                    .help("设置剪贴板快捷键")
                }
                Spacer(minLength: 0)
                if controller.presentation == .caret && controller.hasCustomCaretSize {
                    Button("恢复尺寸", action: controller.resetCaretSize)
                        .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                        .help("恢复展示条数、宽度与最大高度")
                }
                Button { controller.show() } label: {
                    Label("试用面板", systemImage: "macwindow")
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}

private struct ClipDesktopPreview: View {
    let style: ClipPresentation
    let edge: ClipPanelEdge
    private static var cardTints: [NSColor] { [ClipPalette.textTint, ClipPalette.linkTint, ClipPalette.imageTint] }

    private var shelfAlignment: Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            ZStack {
                LinearGradient(colors: [HandworkStyle.softAccent, HandworkStyle.accent.opacity(0.28)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .background(HandworkStyle.surfaceElevated)
                    .overlay {
                        Capsule().fill(.white.opacity(0.14)).frame(width: w * 1.5, height: h * 0.7)
                            .rotationEffect(.degrees(-28)).offset(y: h * 0.36)
                    }
                    .clipped()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 2) {
                        ForEach(0..<3) { _ in Circle().fill(.secondary.opacity(0.5)).frame(width: 3, height: 3) }
                    }
                    Divider()
                    HStack(spacing: 2) {
                        Capsule().fill(.secondary.opacity(0.42)).frame(width: w * 0.22, height: 3)
                        Rectangle().fill(Color(nsColor: ClipPalette.accentInk)).frame(width: 1, height: 7)
                    }
                    Capsule().fill(.secondary.opacity(0.22)).frame(width: w * 0.31, height: 3)
                    Spacer(minLength: 0)
                }
                .padding(6).frame(width: w * 0.65, height: h * 0.64, alignment: .topLeading)
                .background(Color(nsColor: ClipPalette.surface), in: RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                if style == .caret {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<3) { index in
                            let selected = index == 0
                            HStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color(nsColor: selected ? ClipPalette.accentInk : ClipPalette.secondary))
                                    .frame(width: 4, height: 4)
                                Capsule().fill(Color(nsColor: ClipPalette.ink).opacity(0.60))
                                    .frame(width: w * 0.14, height: 2)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 5).frame(height: 8)
                            .background(selected ? Color(nsColor: ClipPalette.selection) : .clear,
                                        in: HandworkStyle.shape(2))
                            .overlay(alignment: .leading) {
                                if selected {
                                    Capsule().fill(Color(nsColor: ClipPalette.selectionEdge))
                                        .frame(width: 1.5, height: 5).padding(.leading, 1)
                                }
                            }
                        }
                    }
                    .padding(3).frame(width: w * 0.38)
                    .background(Color(nsColor: ClipPalette.surface), in: RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.24), radius: 3, y: 2)
                    .position(x: w * 0.60, y: h * 0.64)
                } else {
                    let layout = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 3)) : AnyLayout(VStackLayout(spacing: 3))
                    layout {
                        ForEach(Self.cardTints.indices, id: \.self) { index in
                            let selected = index == 0
                            let shape = HandworkStyle.shape(3)
                            VStack(alignment: .leading, spacing: 2) {
                                Rectangle().fill(Color(nsColor: Self.cardTints[index])).frame(height: 5)
                                Capsule().fill(Color(nsColor: ClipPalette.secondary).opacity(0.55))
                                    .frame(height: 2).padding(.horizontal, 3)
                                Spacer(minLength: 0)
                            }
                            .frame(width: edge.isHorizontal ? w * 0.22 : w * 0.21, height: edge.isHorizontal ? h * 0.20 : h * 0.23)
                            .background(Color(nsColor: selected ? ClipPalette.selection : ClipPalette.card))
                            .clipShape(shape)
                            .overlay {
                                shape.strokeBorder(Color(nsColor: selected ? ClipPalette.selectionEdge : ClipPalette.border),
                                                   lineWidth: selected ? 1.25 : 0.5)
                            }
                        }
                    }
                    .padding(4)
                    .frame(maxWidth: edge.isHorizontal ? .infinity : nil, maxHeight: edge.isHorizontal ? nil : .infinity)
                    .background(Color(nsColor: ClipPalette.canvas))
                    .frame(width: w, height: h, alignment: shelfAlignment)
                }
            }.frame(width: w, height: h).clipped()
        }
        .accessibilityHidden(true)
    }
}
