import Foundation
import PuarShared
import SwiftUI
import UIKit

// ─── 一、原生自定义快捷输入键盘主控制器

/// iOS 原生自定义快捷键盘扩展入口控制器（`PuarKeyboardExtension`）。
/// 在任意应用输入框切换至此键盘即可浏览并一键上屏电脑剪贴板、手机历史与常用片段。
final class KeyboardViewController: UIInputViewController {
    private var hostingController: UIHostingController<PuarQuickKeyboardPanel>?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboardHostingView()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 每次唤起键盘时从 App Group 同步最新剪贴板快照与动态主题色
        NotificationCenter.default.post(name: .puarKeyboardShouldReload, object: nil)
    }

    private func setupKeyboardHostingView() {
        let rootView = PuarQuickKeyboardPanel(
            needsGlobeKey: needsInputModeSwitchKey,
            hasFullAccessProvider: { [weak self] in
                self?.hasFullAccess ?? false
            },
            onInsertText: { [weak self] text in
                guard let self, !text.isEmpty else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.textDocumentProxy.insertText(text)
            },
            onDeleteBackward: { [weak self] in
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                self?.textDocumentProxy.deleteBackward()
            },
            onAdvanceNextKeyboard: { [weak self] in
                UISelectionFeedbackGenerator().selectionChanged()
                self?.advanceToNextInputMode()
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear

        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 300)
        heightConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightConstraint,
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingController = host
    }
}

extension Notification.Name {
    static let puarKeyboardShouldReload = Notification.Name("com.tiwei.puar.keyboard.reload")
}

// ─── 二、精修键盘动态主题与高对比分层色板

/// 与主应用深浅色画布与 6 套品牌主题色完全一致的键盘分层色板。
private struct KeyboardThemeColors {
    let scheme: ColorScheme
    let palette: PuarAccentRGBPalette

    init(scheme: ColorScheme, accentRGB: UInt32) {
        self.scheme = scheme
        self.palette = PuarAccentRGBPalette(rgb: accentRGB)
    }

    private func pick(light: UInt32, dark: UInt32, alpha: Double = 1.0) -> Color {
        let hex = (scheme == .dark) ? dark : light
        return Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    // 键盘托盘底色与顶部控制轨（100% 对齐主应用全局唯一色阶）
    var trayBackground: Color { pick(light: 0xF5F5F5, dark: 0x0E0F10) }
    var barTrackFill: Color { pick(light: 0xEAEAEA, dark: 0x262729) }
    var barTrackStroke: Color { pick(light: 0xE0E0E0, dark: 0x2F3034) }

    // 立体键帽与无框大圆角卡片表面色
    var regularKeycapFill: Color { pick(light: 0xFFFFFF, dark: 0x262729) }
    var regularKeycapPressed: Color { pick(light: 0xEFEFEF, dark: 0x313236) }
    var functionKeycapFill: Color { pick(light: 0xE3E3E3, dark: 0x2E2F33) }
    var functionKeycapPressed: Color { pick(light: 0xD6D6D6, dark: 0x3B3C40) }
    var keycapBottomShadow: Color {
        scheme == .dark ? Color.black.opacity(0.55) : Color.black.opacity(0.10)
    }
    var cardSurface: Color { pick(light: 0xFFFFFF, dark: 0x1B1C1E) }
    var cardStroke: Color { pick(light: 0xE6E6E6, dark: 0x2A2B2E) }

    // 文本层级
    var textPrimary: Color { pick(light: 0x181C1A, dark: 0xEEF2F0) }
    var textSecondary: Color { pick(light: 0x5A635E, dark: 0x9CA8A2) }
    var textTertiary: Color { pick(light: 0x828C86, dark: 0x6E7A74) }

    // 动态品牌主题色（实时共享主应用 6 套主题）
    var accentFill: Color { pick(light: palette.fill.light, dark: palette.fill.dark) }
    var accentHover: Color { pick(light: palette.hover.light, dark: palette.hover.dark) }
    var accentInk: Color { pick(light: palette.ink.light, dark: palette.ink.dark) }
    var accentSoft: Color { pick(light: palette.soft.light, dark: palette.soft.dark) }
    var onAccent: Color { pick(light: palette.onFill.light, dark: palette.onFill.dark) }

    // 语义色（链接靛蓝、图片暖琥珀、片段森绿、颜色靛紫、棋盘格）
    var linkInk: Color { pick(light: 0x485BA7, dark: 0xACBCFF) }
    var linkTint: Color { pick(light: 0xECEFFE, dark: 0x242B40) }
    var mediaInk: Color { pick(light: 0x85571B, dark: 0xEDBF80) }
    var mediaTint: Color { pick(light: 0xFAF0DE, dark: 0x352A1D) }
    var snippetInk: Color { pick(light: 0x386A42, dark: 0xA4DCA6) }
    var snippetTint: Color { pick(light: 0xEDF5E9, dark: 0x243426) }
    var colorInk: Color { pick(light: 0x6A47A6, dark: 0xC7ADFF) }
    var colorTint: Color { pick(light: 0xF2ECFB, dark: 0x2B233A) }
    var checkerBase: Color { pick(light: 0xF8F8F8, dark: 0x393939) }
    var checkerAlt: Color { pick(light: 0xDADADA, dark: 0x515151) }
}

// ─── 三、立体键帽组件

private enum KeyboardKeycapRole {
    case regular
    case function
    case accent
}

private struct KeyboardKeycapButton<LabelContent: View>: View {
    let role: KeyboardKeycapRole
    let colors: KeyboardThemeColors
    var height: CGFloat = 36
    var horizontalPadding: CGFloat = 11
    var isDisabled: Bool = false
    let action: () -> Void
    let label: LabelContent

    init(
        role: KeyboardKeycapRole = .regular,
        colors: KeyboardThemeColors,
        height: CGFloat = 36,
        horizontalPadding: CGFloat = 11,
        isDisabled: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> LabelContent
    ) {
        self.role = role
        self.colors = colors
        self.height = height
        self.horizontalPadding = horizontalPadding
        self.isDisabled = isDisabled
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            label
        }
        .buttonStyle(
            KeyboardKeycapSurfaceStyle(
                role: role,
                colors: colors,
                height: height,
                horizontalPadding: horizontalPadding,
                isDisabled: isDisabled
            )
        )
        .disabled(isDisabled)
    }
}

private struct KeyboardKeycapSurfaceStyle: ButtonStyle {
    let role: KeyboardKeycapRole
    let colors: KeyboardThemeColors
    let height: CGFloat
    let horizontalPadding: CGFloat
    let isDisabled: Bool

    @Environment(\.displayScale) private var displayScale

    func makeBody(configuration: Configuration) -> some View {
        let pressed = !isDisabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        let hairline = 1.0 / max(1.0, displayScale)

        let surfaceFill: Color = {
            switch role {
            case .regular:
                return pressed ? colors.regularKeycapPressed : colors.regularKeycapFill
            case .function:
                return pressed ? colors.functionKeycapPressed : colors.functionKeycapFill
            case .accent:
                return pressed ? colors.accentHover : colors.accentFill
            }
        }()

        let foregroundInk: Color = {
            switch role {
            case .regular, .function:
                return colors.textPrimary
            case .accent:
                return colors.onAccent
            }
        }()

        configuration.label
            .foregroundStyle(foregroundInk)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background {
                ZStack {
                    shape
                        .fill(colors.keycapBottomShadow)
                        .offset(y: pressed ? 0.2 : 1.0)
                    shape
                        .fill(surfaceFill)
                        .offset(y: pressed ? 0.65 : 0)
                }
            }
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colors.scheme == .dark ? 0.14 : 0.75),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: hairline
                    )
                    .offset(y: pressed ? 0.65 : 0)
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed ? 0.975 : 1.0)
            .opacity(isDisabled ? 0.45 : 1.0)
            .animation(.easeOut(duration: 0.10), value: pressed)
    }
}

// ─── 四、快捷输入键盘主面板视图（300pt 高效可视化空间）

struct PuarQuickKeyboardPanel: View {
    private enum PanelSection: Int, CaseIterable, Hashable {
        case mac = 0
        case phone = 1
        case snippets = 2

        var shortTitle: String {
            switch self {
            case .mac: "电脑"
            case .phone: "手机"
            case .snippets: "片段"
            }
        }
    }

    private enum SemanticFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case link = "链接"
        case color = "颜色"
        case image = "图片"

        var id: String { rawValue }
    }

    let needsGlobeKey: Bool
    let hasFullAccessProvider: () -> Bool
    let onInsertText: (String) -> Void
    let onDeleteBackward: () -> Void
    let onAdvanceNextKeyboard: () -> Void

    @State private var sharedStore = SharedAppGroupStorage()
    @State private var snapshot = SharedClipboardSnapshot()
    @State private var accentRGB: UInt32 = PuarThemeAccentPreset.pineGreenRGB
    @State private var section: PanelSection = .mac
    @State private var semanticFilter: SemanticFilter = .all
    @State private var selectedGroupId: String?
    @State private var bannerTip: String?
    @State private var isRefreshingRemote: Bool = false
    @State private var lastAutoRefreshDate: Date = .distantPast

    @Namespace private var tabNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var theme: KeyboardThemeColors {
        KeyboardThemeColors(scheme: colorScheme, accentRGB: accentRGB)
    }

    private var visibleSections: [PanelSection] {
        snapshot.config.syncSnippets ? [.mac, .phone, .snippets] : [.mac, .phone]
    }

    private var filteredMacEntries: [SyncClipEntry] {
        applySemanticFilter(to: snapshot.macItems)
    }

    private var filteredPhoneEntries: [SyncClipEntry] {
        applySemanticFilter(to: snapshot.phoneItems)
    }

    private var filteredSnippetEntries: [SyncSnippet] {
        snapshot.snippets.filter { selectedGroupId == nil || $0.groupId == selectedGroupId }
    }

    var body: some View {
        let colors = theme

        ZStack(alignment: .top) {
            VStack(spacing: 6) {
                topCompactToolbar(colors: colors)

                middleSemanticCardStream(colors: colors)

                bottomErgonomicKeyRow(colors: colors)
            }
            .padding(.top, 6)
            .padding(.bottom, 6)

            if let tip = bannerTip {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text(verbatim: tip)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(colors.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(colors.accentFill, in: Capsule())
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(colors.trayBackground)
        .animation(.easeOut(duration: 0.16), value: bannerTip)
        .onAppear {
            reloadAndAutoRefreshIfPossible()
        }
        .onReceive(NotificationCenter.default.publisher(for: .puarKeyboardShouldReload)) { _ in
            reloadAndAutoRefreshIfPossible()
        }
    }

    // ─── 顶栏：极简克制分段胶囊 + 类型/分组微芯片 + 直连刷新

    private func topCompactToolbar(colors: KeyboardThemeColors) -> some View {
        let hairline = 1.0 / max(1.0, displayScale)

        return HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(visibleSections, id: \.rawValue) { tab in
                    let isSelected = (section == tab)
                    let itemCount = countForSection(tab)

                    Button {
                        guard section != tab else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            section = tab
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(verbatim: tab.shortTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)

                            if itemCount > 0 {
                                Text(String(itemCount))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(isSelected ? colors.accentInk : colors.textTertiary)
                            }
                        }
                        .foregroundStyle(isSelected ? colors.textPrimary : colors.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(colors.cardSurface)
                                    .shadow(
                                        color: colors.scheme == .dark ? .clear : .black.opacity(0.06),
                                        radius: 3,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "kb_section_pill", in: tabNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(colors.barTrackFill, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4.5) {
                    if section == .snippets {
                        filterChipButton(title: "全部", isActive: selectedGroupId == nil, colors: colors) {
                            selectedGroupId = nil
                        }
                        ForEach(snapshot.snippetGroups) { group in
                            filterChipButton(
                                title: group.name,
                                isActive: selectedGroupId == group.id,
                                colors: colors
                            ) {
                                selectedGroupId = (selectedGroupId == group.id) ? nil : group.id
                            }
                        }
                    } else {
                        ForEach(SemanticFilter.allCases) { filter in
                            filterChipButton(
                                title: filter.rawValue,
                                isActive: semanticFilter == filter,
                                colors: colors
                            ) {
                                semanticFilter = (semanticFilter == filter) ? .all : filter
                            }
                        }
                    }
                }
                .padding(.vertical, 1)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await refreshDirectlyFromPairedMac(silent: false) }
            } label: {
                ZStack {
                    Circle()
                        .fill(colors.barTrackFill)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.accentInk)
                        .rotationEffect(.degrees(isRefreshingRemote ? 360 : 0))
                        .animation(
                            isRefreshingRemote
                                ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                                : .easeOut(duration: 0.2),
                            value: isRefreshingRemote
                        )
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(isRefreshingRemote)
            .accessibilityLabel("同步最新跨端剪贴板")
            .overlay { let _ = hairline }
        }
        .padding(.horizontal, 8)
    }

    private func filterChipButton(
        title: String,
        isActive: Bool,
        colors: KeyboardThemeColors,
        action: @escaping () -> Void
    ) -> some View {
        let hairline = 1.0 / max(1.0, displayScale)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            Text(verbatim: title)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? colors.accentInk : colors.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(isActive ? colors.accentSoft : colors.cardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .overlay { let _ = hairline }
    }

    private func countForSection(_ tab: PanelSection) -> Int {
        switch tab {
        case .mac: snapshot.macItems.count
        case .phone: snapshot.phoneItems.count
        case .snippets: snapshot.snippets.count
        }
    }

    // ─── 中部：高呼吸感清晰语义卡片流

    private func middleSemanticCardStream(colors: KeyboardThemeColors) -> some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                switch section {
                case .mac:
                    clipCardList(
                        items: filteredMacEntries,
                        emptyTitle: semanticFilter == .all
                            ? "暂无电脑剪贴板"
                            : "暂无「\(semanticFilter.rawValue)」条目",
                        emptySubtitle: semanticFilter == .all
                            ? "点右上角刷新按钮直连 Mac 拉取，或在 Puar 中绑定电脑"
                            : "轻点「全部」查看所有剪贴板记录",
                        colors: colors
                    )
                case .phone:
                    clipCardList(
                        items: filteredPhoneEntries,
                        emptyTitle: semanticFilter == .all
                            ? "暂无手机历史"
                            : "暂无「\(semanticFilter.rawValue)」条目",
                        emptySubtitle: "在 Puar 剪贴板页右上角投送系统剪贴板即可加入队列",
                        colors: colors
                    )
                case .snippets:
                    snippetCardList(colors: colors)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
        }
    }

    @ViewBuilder
    private func clipCardList(
        items: [SyncClipEntry],
        emptyTitle: String,
        emptySubtitle: String,
        colors: KeyboardThemeColors
    ) -> some View {
        if items.isEmpty {
            keyboardEmptyPlaceholder(title: emptyTitle, subtitle: emptySubtitle, colors: colors)
        } else {
            ForEach(items) { item in
                semanticClipRowCard(item: item, colors: colors)
            }
        }
    }

    private func semanticClipRowCard(item: SyncClipEntry, colors: KeyboardThemeColors) -> some View {
        let kind = ClipContentClassifier.classify(item)

        return Button {
            handleTapClip(item, classifiedKind: kind)
        } label: {
            keyboardCardContainer(colors: colors) {
                switch kind {
                case .color(let swatch):
                    HStack(spacing: 10) {
                        KeyboardSwatchPreview(swatch: swatch, colors: colors, size: 32, cornerRadius: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: swatch.hexString)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(colors.textPrimary)
                                Text(verbatim: swatch.rgbString)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(colors.textSecondary)
                                    .lineLimit(1)
                            }
                            Text(verbatim: item.deviceName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(colors.textTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "arrow.turn.down.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(colors.colorInk)
                    }

                case .link(let url, let domain):
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                semanticMicroBadge(
                                    title: domain,
                                    icon: "link",
                                    ink: colors.linkInk,
                                    tint: colors.linkTint
                                )
                                Text(verbatim: item.deviceName)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(colors.textTertiary)
                                    .lineLimit(1)
                            }

                            Text(verbatim: item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url.absoluteString)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Image(systemName: "arrow.turn.down.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(colors.linkInk)
                    }

                case .image, .video:
                    let isVideo = (kind == .video)
                    HStack(spacing: 10) {
                        if let thumb = loadEntryThumbnail(for: item) {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(colors.cardStroke, lineWidth: 0.5)
                                }
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(colors.mediaTint)
                                Image(systemName: isVideo ? "video.fill" : "photo")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(colors.mediaInk)
                            }
                            .frame(width: 38, height: 38)
                        }

                        VStack(alignment: .leading, spacing: 2.5) {
                            HStack(spacing: 5) {
                                semanticMicroBadge(
                                    title: isVideo ? "视频" : "图片",
                                    icon: isVideo ? "video.fill" : "photo",
                                    ink: colors.mediaInk,
                                    tint: colors.mediaTint
                                )
                                if let size = item.mediaSize, size > 0 {
                                    Text(verbatim: PuarFormatters.formatBytes(size))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(colors.textSecondary)
                                }
                                Text(verbatim: "· \(item.deviceName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(colors.textTertiary)
                                    .lineLimit(1)
                            }

                            Text(verbatim: isVideo ? (item.mediaFileName ?? "视频条目") : "轻点复制图片，长按输入框粘贴")
                                .font(.system(size: 12))
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(colors.mediaInk)
                    }

                case .text, .snippet:
                    HStack(alignment: .center, spacing: 8) {
                        Text(verbatim: (item.text?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "（空文本）")
                            .font(.system(size: 13))
                            .foregroundStyle(colors.textPrimary)
                            .lineLimit(2)
                            .lineSpacing(1.5)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Image(systemName: "arrow.turn.down.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(colors.textTertiary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func snippetCardList(colors: KeyboardThemeColors) -> some View {
        let list = filteredSnippetEntries
        if list.isEmpty {
            keyboardEmptyPlaceholder(
                title: "暂无常用片段",
                subtitle: "在 Mac 端 Puar 开启常用片段互通后，可在此一键上屏",
                colors: colors
            )
        } else {
            ForEach(list) { snip in
                Button {
                    onInsertText(snip.text)
                } label: {
                    keyboardCardContainer(colors: colors) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5.5) {
                                if !snip.groupName.isEmpty {
                                    semanticMicroBadge(
                                        title: snip.groupName,
                                        icon: "bookmark.fill",
                                        ink: colors.snippetInk,
                                        tint: colors.snippetTint
                                    )
                                }

                                Text(verbatim: snip.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(colors.textPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Image(systemName: "arrow.turn.down.left")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(colors.snippetInk)
                            }

                            Text(verbatim: snip.text)
                                .font(.system(size: 12.5))
                                .foregroundStyle(colors.textSecondary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func keyboardCardContainer<Content: View>(
        colors: KeyboardThemeColors,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let hairline = 1.0 / max(1.0, displayScale)

        return content()
            .padding(.horizontal, 11.5)
            .padding(.vertical, 8.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(colors.cardSurface)
                    .shadow(
                        color: colors.scheme == .dark ? .clear : .black.opacity(0.042),
                        radius: 4,
                        y: 1.5
                    )
            }
            .overlay {
                if colors.scheme == .dark {
                    shape
                        .strokeBorder(Color.white.opacity(0.05), lineWidth: hairline)
                        .allowsHitTesting(false)
                }
            }
    }

    private func semanticMicroBadge(
        title: String,
        icon: String,
        ink: Color,
        tint: Color
    ) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .bold))
            Text(verbatim: title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint, in: Capsule())
    }

    private func keyboardEmptyPlaceholder(
        title: String,
        subtitle: String,
        colors: KeyboardThemeColors
    ) -> some View {
        VStack(spacing: 5) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(colors.accentInk)
                .padding(.bottom, 1)

            Text(verbatim: title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(colors.textPrimary)

            Text(verbatim: subtitle)
                .font(.system(size: 11))
                .foregroundStyle(colors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 270)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    // ─── 底部人机工学立体功能键行（地球键 / 一键粘贴最新首条 / 空格 / 换行 / 退格）

    private func bottomErgonomicKeyRow(colors: KeyboardThemeColors) -> some View {
        let hasQuickFirstItem = canQuickPasteFirstItem

        return HStack(spacing: 6) {
            if needsGlobeKey {
                KeyboardKeycapButton(
                    role: .function,
                    colors: colors,
                    horizontalPadding: 11,
                    action: onAdvanceNextKeyboard
                ) {
                    Image(systemName: "globe")
                        .font(.system(size: 15, weight: .medium))
                }
                .accessibilityLabel("切换输入法")
            }

            KeyboardKeycapButton(
                role: .accent,
                colors: colors,
                horizontalPadding: 10,
                isDisabled: !hasQuickFirstItem,
                action: pasteLatestFirstItem
            ) {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("一键粘贴首条")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity)
            }
            .layoutPriority(1)

            KeyboardKeycapButton(
                role: .regular,
                colors: colors,
                horizontalPadding: 13,
                action: { onInsertText(" ") }
            ) {
                Text("空格")
                    .font(.system(size: 12.5, weight: .medium))
            }

            KeyboardKeycapButton(
                role: .function,
                colors: colors,
                horizontalPadding: 11,
                action: { onInsertText("\n") }
            ) {
                Image(systemName: "return")
                    .font(.system(size: 14, weight: .semibold))
            }
            .accessibilityLabel("换行")

            KeyboardKeycapButton(
                role: .function,
                colors: colors,
                horizontalPadding: 11,
                action: onDeleteBackward
            ) {
                Image(systemName: "delete.left")
                    .font(.system(size: 15, weight: .medium))
            }
            .accessibilityLabel("退格删除")
        }
        .padding(.horizontal, 8)
    }

    // ─── 数据加载、筛选、上屏与局域网直连同步逻辑

    private var canQuickPasteFirstItem: Bool {
        switch section {
        case .mac:
            return firstTextualEntry(in: filteredMacEntries) != nil || !filteredMacEntries.isEmpty
        case .phone:
            return firstTextualEntry(in: filteredPhoneEntries) != nil || !filteredPhoneEntries.isEmpty
        case .snippets:
            return !filteredSnippetEntries.isEmpty
        }
    }

    private func firstTextualEntry(in list: [SyncClipEntry]) -> SyncClipEntry? {
        list.first { entry in
            entry.kind.lowercased() == SyncClipEntry.kindText
                && !(entry.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }

    private func pasteLatestFirstItem() {
        switch section {
        case .mac:
            if let firstText = firstTextualEntry(in: filteredMacEntries), let text = firstText.text {
                onInsertText(text)
            } else if let firstAny = filteredMacEntries.first {
                handleTapClip(firstAny, classifiedKind: ClipContentClassifier.classify(firstAny))
            }
        case .phone:
            if let firstText = firstTextualEntry(in: filteredPhoneEntries), let text = firstText.text {
                onInsertText(text)
            } else if let firstAny = filteredPhoneEntries.first {
                handleTapClip(firstAny, classifiedKind: ClipContentClassifier.classify(firstAny))
            }
        case .snippets:
            if let firstSnippet = filteredSnippetEntries.first {
                onInsertText(firstSnippet.text)
            }
        }
    }

    private func applySemanticFilter(to items: [SyncClipEntry]) -> [SyncClipEntry] {
        guard semanticFilter != .all else { return items }
        return items.filter { entry in
            switch (semanticFilter, ClipContentClassifier.classify(entry)) {
            case (.all, _): true
            case (.link, .link): true
            case (.color, .color): true
            case (.image, .image), (.image, .video): true
            default: false
            }
        }
    }

    private func reloadAndAutoRefreshIfPossible() {
        reloadFromAppGroup()
        guard hasFullAccessProvider(),
              !isRefreshingRemote,
              Date().timeIntervalSince(lastAutoRefreshDate) >= 3.0,
              sharedStore.loadPairedComputer() != nil else {
            return
        }
        lastAutoRefreshDate = Date()
        Task {
            await refreshDirectlyFromPairedMac(silent: true)
        }
    }

    private func reloadFromAppGroup() {
        accentRGB = sharedStore.accentThemeRGB
        snapshot = sharedStore.loadClipboardSnapshot()
        if !snapshot.config.syncSnippets && section == .snippets {
            section = .mac
        }
    }

    private func loadEntryThumbnail(for item: SyncClipEntry) -> UIImage? {
        if item.kind.lowercased() == SyncClipEntry.kindImage,
           let mediaId = item.mediaId,
           PuarFormatters.isSafeMediaFileName(mediaId) {
            let fileURL = sharedStore.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
            if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) {
                return image
            }
        }
        if let base64 = item.thumbnailBase64,
           let data = Data(base64Encoded: base64),
           let image = UIImage(data: data) {
            return image
        }
        return nil
    }

    private func handleTapClip(_ item: SyncClipEntry, classifiedKind: ClipSemanticKind) {
        switch classifiedKind {
        case .color(let swatch):
            let raw = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            onInsertText(raw.isEmpty ? swatch.hexString : raw)
            return

        case .link(let url, _):
            let raw = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            onInsertText(raw.isEmpty ? url.absoluteString : raw)
            return

        case .text, .snippet:
            if let text = item.text, !text.isEmpty {
                onInsertText(text)
            }
            return

        case .image:
            guard hasFullAccessProvider() else {
                showBanner("请在系统键盘设置中开启「允许完全访问」以复制图片")
                return
            }
            if let mediaId = item.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) {
                let fileURL = sharedStore.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
                if let data = try? Data(contentsOf: fileURL), let fullImage = UIImage(data: data) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    UIPasteboard.general.image = fullImage
                    showBanner("图片已复制，长按输入框粘贴")
                    return
                }
            }
            if let base64 = item.thumbnailBase64,
               let data = Data(base64Encoded: base64),
               let thumbImage = UIImage(data: data) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                UIPasteboard.general.image = thumbImage
                showBanner("图片已复制，长按输入框粘贴")
                Task { await prefetchOriginalImageIfPossible(item, notifyWhenReady: false) }
                return
            }
            showBanner("正在从 Mac 获取原图…")
            Task { await prefetchOriginalImageIfPossible(item, notifyWhenReady: true) }
            return

        case .video:
            if let fileName = item.mediaFileName, !fileName.isEmpty {
                onInsertText(fileName)
            }
        }
    }

    private func prefetchOriginalImageIfPossible(_ item: SyncClipEntry, notifyWhenReady: Bool) async {
        guard let mediaId = item.mediaId,
              PuarFormatters.isSafeMediaFileName(mediaId),
              let paired = sharedStore.loadPairedComputer() else {
            if notifyWhenReady { showBanner("请先在 Puar 主应用中绑定电脑") }
            return
        }
        let destURL = sharedStore.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        if let existing = try? Data(contentsOf: destURL), let fullImage = UIImage(data: existing) {
            UIPasteboard.general.image = fullImage
            if notifyWhenReady { showBanner("图片已复制，长按输入框粘贴") }
            return
        }

        let client = PuarApiClient()
        for host in paired.lastHosts where !host.isEmpty {
            if let downloaded = try? await client.downloadClipboardMediaStream(
                host: host,
                port: paired.port,
                token: paired.token,
                mediaId: mediaId,
                destinationURL: destURL
            ), let data = try? Data(contentsOf: downloaded), let fullImage = UIImage(data: data) {
                UIPasteboard.general.image = fullImage
                if notifyWhenReady { showBanner("原图已复制，长按输入框粘贴") }
                return
            }
        }
        if notifyWhenReady { showBanner("原图获取失败，请确认与电脑同网") }
    }

    /// 开启「允许完全访问」后，直接通过局域网从已绑定 Mac 拉取最新剪贴板与常用片段。
    private func refreshDirectlyFromPairedMac(silent: Bool = false) async {
        reloadFromAppGroup()
        guard let paired = sharedStore.loadPairedComputer(), !paired.primaryHost.isEmpty else {
            if !silent {
                showBanner("已刷新本地缓存，请先在 Puar 绑定电脑")
            }
            return
        }
        guard hasFullAccessProvider() else {
            if !silent {
                showBanner("已刷新本地缓存（开启「允许完全访问」可直连电脑）")
            }
            return
        }
        isRefreshingRemote = true
        defer { isRefreshingRemote = false }

        let client = PuarApiClient()
        for host in paired.lastHosts where !host.isEmpty {
            if let state = try? await client.fetchClipboardState(
                host: host,
                port: paired.port,
                token: paired.token,
                sinceMillis: 0
            ) {
                let macCandidates = ClipboardPolicyEngine.filterBySyncTypes(entries: state.macItems, config: state.config)
                    .map { entry -> SyncClipEntry in
                        var copy = entry
                        copy.origin = SyncClipEntry.originMac
                        return copy
                    }
                let macTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                    candidates: macCandidates,
                    maxHistoryCount: state.config.normalizedMaxCount
                )

                let phoneCandidates = ClipboardPolicyEngine.filterBySyncTypes(
                    entries: state.phoneItems + snapshot.phoneItems,
                    config: state.config
                ).map { entry -> SyncClipEntry in
                    var copy = entry
                    copy.origin = SyncClipEntry.originPhone
                    return copy
                }
                let phoneTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                    candidates: phoneCandidates,
                    maxHistoryCount: state.config.normalizedMaxCount,
                    otherRetainedEntries: macTrim.retainedEntries
                )

                let snips = ClipboardPolicyEngine.resolveSyncedSnippets(
                    config: state.config,
                    groups: state.snippetGroups,
                    snippets: state.snippets
                )
                let fresh = SharedClipboardSnapshot(
                    config: state.config,
                    macItems: macTrim.retainedEntries,
                    phoneItems: phoneTrim.retainedEntries,
                    snippetGroups: snips.groups,
                    snippets: snips.snippets,
                    updatedAtMillis: max(state.serverTime, Int64(Date().timeIntervalSince1970 * 1000))
                )
                sharedStore.saveClipboardSnapshot(fresh)
                snapshot = fresh
                if !silent {
                    showBanner("已从 \(paired.deviceName) 同步最新内容")
                }
                return
            }
        }
        if !silent {
            showBanner("已刷新缓存（电脑暂未同网在线）")
        }
    }

    private func showBanner(_ text: String) {
        bannerTip = text
        Task {
            try? await Task.sleep(for: .seconds(2.1))
            if bannerTip == text {
                bannerTip = nil
            }
        }
    }
}

// ─── 五、键盘端独立透明棋盘格与圆角色块预览

private struct KeyboardSwatchPreview: View {
    let swatch: ClipColorSwatchValue
    let colors: KeyboardThemeColors
    var size: CGFloat = 32
    var cornerRadius: CGFloat = 8

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill = Color(
            .sRGB,
            red: Double(swatch.red) / 255.0,
            green: Double(swatch.green) / 255.0,
            blue: Double(swatch.blue) / 255.0,
            opacity: swatch.alpha
        )

        fill
            .frame(width: size, height: size)
            .background {
                if swatch.alpha < 0.9995 {
                    Canvas { context, canvasSize in
                        let side: CGFloat = 5
                        var squares = Path()
                        let rows = Int(ceil(canvasSize.height / side))
                        let cols = Int(ceil(canvasSize.width / side))
                        for row in 0..<rows {
                            for col in stride(from: row % 2, to: cols, by: 2) {
                                squares.addRect(
                                    CGRect(
                                        x: CGFloat(col) * side,
                                        y: CGFloat(row) * side,
                                        width: side,
                                        height: side
                                    )
                                )
                            }
                        }
                        context.fill(squares, with: .color(colors.checkerAlt))
                    }
                    .background(colors.checkerBase)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    colors.textPrimary.opacity(0.20),
                    lineWidth: 1.0 / max(1.0, displayScale)
                )
            }
            .accessibilityHidden(true)
    }
}
