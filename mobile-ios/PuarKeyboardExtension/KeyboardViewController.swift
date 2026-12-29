import Foundation
import PuarShared
import SwiftUI
import UIKit

// ─── 原生自定义快捷输入键盘主控制器

/// iOS 原生自定义快捷键盘扩展入口控制器（`PuarKeyboardExtension`）。
/// 用户在任意应用输入框轻点地球键切换至此键盘，即可浏览并一键上屏电脑剪贴板、手机历史与常用片段。
final class KeyboardViewController: UIInputViewController {
    private var hostingController: UIHostingController<PuarQuickKeyboardPanel>?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboardHostingView()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 每次唤起键盘时通知面板从 App Group 同步最新剪贴板快照与动态品牌主题色
        NotificationCenter.default.post(name: .puarKeyboardShouldReload, object: nil)
    }

    private func setupKeyboardHostingView() {
        let rootView = PuarQuickKeyboardPanel(
            needsGlobeKey: needsInputModeSwitchKey,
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

// ─── 键盘动态主题色与系统键盘分层色板

/// 与主应用共享 `PuarAccentRGBPalette` 6 套品牌主题色与 `ClipPalette` 语义色调的键盘色板。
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

    // 系统键盘分层底色（浅色 #D4D8DD / #E5E8EC，深色 #1B1E1D / #2A2F2D）
    var trayBackground: Color { pick(light: 0xD4D8DD, dark: 0x1B1E1D) }
    var barTrackFill: Color { pick(light: 0xE5E8EC, dark: 0x2A2F2D) }
    var barTrackStroke: Color { pick(light: 0xC4C9D0, dark: 0x383F3C) }

    // 立体键帽与高密度语义卡片表面色
    var regularKeycapFill: Color { pick(light: 0xFFFFFF, dark: 0x2D3330) }
    var regularKeycapPressed: Color { pick(light: 0xECEFF3, dark: 0x39403D) }
    var functionKeycapFill: Color { pick(light: 0xBCC2CC, dark: 0x3A413E) }
    var functionKeycapPressed: Color { pick(light: 0xAAB1BC, dark: 0x48504C) }
    var keycapBottomShadow: Color {
        scheme == .dark ? Color.black.opacity(0.50) : Color(red: 0.36, green: 0.39, blue: 0.44).opacity(0.42)
    }
    var cardSurface: Color { pick(light: 0xFFFFFF, dark: 0x262B29) }
    var cardStroke: Color { pick(light: 0xCFD5DC, dark: 0x38403D) }

    // 文本层级
    var textPrimary: Color { pick(light: 0x181C1A, dark: 0xEEF2F0) }
    var textSecondary: Color { pick(light: 0x5A635E, dark: 0x9CA8A2) }
    var textTertiary: Color { pick(light: 0x828C86, dark: 0x6E7A74) }

    // 动态品牌主题色（松绿 / 海蓝 / 靛紫 / 玫红 / 陶橙 / 石墨）
    var accentFill: Color { pick(light: palette.fill.light, dark: palette.fill.dark) }
    var accentHover: Color { pick(light: palette.hover.light, dark: palette.hover.dark) }
    var accentInk: Color { pick(light: palette.ink.light, dark: palette.ink.dark) }
    var accentSoft: Color { pick(light: palette.soft.light, dark: palette.soft.dark) }
    var onAccent: Color { pick(light: palette.onFill.light, dark: palette.onFill.dark) }

    // 剪贴板智能语义色（链接靛蓝、图片暖琥珀、片段森绿、颜色靛紫、透明棋盘格）
    var linkInk: Color { pick(light: 0x485BA7, dark: 0xACBCFF) }
    var linkTint: Color { pick(light: 0xECEFFE, dark: 0x262D42) }
    var mediaInk: Color { pick(light: 0x85571B, dark: 0xEDBF80) }
    var mediaTint: Color { pick(light: 0xFAF0DE, dark: 0x3A2E20) }
    var snippetInk: Color { pick(light: 0x386A42, dark: 0xA4DCA6) }
    var snippetTint: Color { pick(light: 0xEDF5E9, dark: 0x29392A) }
    var colorInk: Color { pick(light: 0x6A47A6, dark: 0xC7ADFF) }
    var colorTint: Color { pick(light: 0xF2ECFB, dark: 0x2C243B) }
    var checkerBase: Color { pick(light: 0xF8F8F8, dark: 0x393939) }
    var checkerAlt: Color { pick(light: 0xDADADA, dark: 0x515151) }
}

// ─── 立体阴影圆角键帽组件

/// 立体键帽视觉角色枚举。
private enum KeyboardKeycapRole {
    case regular
    case function
    case accent
}

/// 仿原生 iOS 键盘质感的立体圆角键帽按钮（含顶部微高光内描边与底部 1pt 真实按压阴影）。
private struct KeyboardKeycapButton<LabelContent: View>: View {
    let role: KeyboardKeycapRole
    let colors: KeyboardThemeColors
    var height: CGFloat = 37
    var horizontalPadding: CGFloat = 11
    var isDisabled: Bool = false
    let action: () -> Void
    let label: LabelContent

    init(
        role: KeyboardKeycapRole = .regular,
        colors: KeyboardThemeColors,
        height: CGFloat = 37,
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
                    // 底部 1pt 真实立体底座阴影，按下时平滑收起
                    shape
                        .fill(colors.keycapBottomShadow)
                        .offset(y: pressed ? 0.25 : 1.15)

                    // 键帽主体表面
                    shape
                        .fill(surfaceFill)
                        .offset(y: pressed ? 0.75 : 0)
                }
            }
            .overlay {
                // 顶部柔和微高光描边
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colors.scheme == .dark ? 0.16 : 0.72),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: hairline
                    )
                    .offset(y: pressed ? 0.75 : 0)
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed ? 0.975 : 1.0)
            .opacity(isDisabled ? 0.48 : 1.0)
            .animation(.easeOut(duration: 0.11), value: pressed)
    }
}

// ─── 快捷输入键盘主面板视图

/// Puar 跨端速贴原生键盘面板（顶部分段与筛选栏 + 中部高密度语义卡片流 + 底部人机工学立体键行）。
struct PuarQuickKeyboardPanel: View {
    /// 顶部分区枚举。
    private enum PanelSection: Int, CaseIterable, Hashable {
        case mac = 0
        case phone = 1
        case snippets = 2

        var shortTitle: String {
            switch self {
            case .mac: "电脑"
            case .phone: "手机"
            case .snippets: "常用片段"
            }
        }
    }

    /// 剪贴板语义快速筛选枚举。
    private enum SemanticFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case link = "链接"
        case color = "颜色"
        case image = "图片"

        var id: String { rawValue }
    }

    let needsGlobeKey: Bool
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
            VStack(spacing: 5) {
                // 一、顶部紧凑胶囊分段栏 + 右侧快速筛选芯片 + 局域网直连刷新旋转按钮
                topCapsuleToolbar(colors: colors)

                // 二、中部高密度智能语义卡片流
                middleSemanticCardStream(colors: colors)

                // 三、底部人机工学立体功能键行
                bottomErgonomicKeyRow(colors: colors)
            }
            .padding(.top, 6)
            .padding(.bottom, 6)

            // 顶部轻量悬浮胶囊提示（例如「图片已复制，长按输入框粘贴」）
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
                .padding(.vertical, 5.5)
                .background(colors.accentFill, in: Capsule())
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                .padding(.top, 7)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(colors.trayBackground)
        .animation(.easeOut(duration: 0.18), value: bannerTip)
        .onAppear {
            reloadFromAppGroup()
        }
        .onReceive(NotificationCenter.default.publisher(for: .puarKeyboardShouldReload)) { _ in
            reloadFromAppGroup()
        }
    }

    // ─── 一、顶部紧凑胶囊分段栏与筛选芯片

    private func topCapsuleToolbar(colors: KeyboardThemeColors) -> some View {
        let hairline = 1.0 / max(1.0, displayScale)

        return HStack(spacing: 6) {
            // 左侧：电脑 / 手机 / 常用片段紧凑滑动分段胶囊（自动同步动态主题色）
            HStack(spacing: 2) {
                ForEach(visibleSections, id: \.rawValue) { tab in
                    let isSelected = (section == tab)
                    let itemCount = countForSection(tab)

                    Button {
                        guard section != tab else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            section = tab
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Text(verbatim: tab.shortTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                .lineLimit(1)

                            Text(String(itemCount))
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(isSelected ? colors.accentInk : colors.textTertiary)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected ? colors.cardSurface.opacity(0.88) : colors.trayBackground.opacity(0.75),
                                    in: Capsule()
                                )
                        }
                        .foregroundStyle(isSelected ? colors.accentInk : colors.textSecondary)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(colors.accentSoft)
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(colors.accentFill.opacity(0.42), lineWidth: hairline)
                                    }
                                    .matchedGeometryEffect(id: "kb_section_pill", in: tabNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(colors.barTrackFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(colors.barTrackStroke, lineWidth: hairline)
            }
            .fixedSize(horizontal: true, vertical: false)

            // 右侧：语义快速筛选芯片（全部/链接/颜色/图片）或常用片段分组筛选芯片
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4.5) {
                    if section == .snippets {
                        filterChipButton(
                            title: "全部",
                            isActive: selectedGroupId == nil,
                            colors: colors
                        ) {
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

            // 最右侧：局域网直连刷新旋转按钮
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await refreshDirectlyFromPairedMac() }
            } label: {
                ZStack {
                    Circle()
                        .fill(colors.barTrackFill)
                        .overlay {
                            Circle()
                                .strokeBorder(colors.barTrackStroke, lineWidth: hairline)
                        }

                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .semibold))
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
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(
                    isActive ? colors.accentSoft : colors.barTrackFill,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isActive ? colors.accentFill.opacity(0.40) : colors.barTrackStroke,
                            lineWidth: hairline
                        )
                }
        }
        .buttonStyle(.plain)
    }

    private func countForSection(_ tab: PanelSection) -> Int {
        switch tab {
        case .mac: snapshot.macItems.count
        case .phone: snapshot.phoneItems.count
        case .snippets: snapshot.snippets.count
        }
    }

    // ─── 二、中部高密度智能语义卡片流

    private func middleSemanticCardStream(colors: KeyboardThemeColors) -> some View {
        ScrollView {
            LazyVStack(spacing: 5.5) {
                switch section {
                case .mac:
                    clipCardList(
                        items: filteredMacEntries,
                        emptyTitle: semanticFilter == .all
                            ? "暂无电脑同步剪贴板"
                            : "当前筛选下暂无「\(semanticFilter.rawValue)」条目",
                        emptySubtitle: semanticFilter == .all
                            ? "轻点右上角旋转按钮直连 Mac 拉取，或打开 Puar 配对电脑"
                            : "轻点顶部「全部」芯片查看完整剪贴板",
                        colors: colors
                    )
                case .phone:
                    clipCardList(
                        items: filteredPhoneEntries,
                        emptyTitle: semanticFilter == .all
                            ? "暂无本机剪贴板历史"
                            : "当前筛选下暂无「\(semanticFilter.rawValue)」条目",
                        emptySubtitle: "在 Puar 主应用轻点「投送本机剪贴板」即可加入速贴队列",
                        colors: colors
                    )
                case .snippets:
                    snippetCardList(colors: colors)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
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

    /// 根据 `ClipContentClassifier.classify(item)` 渲染颜色、链接、图片或文本语义速贴卡片。
    private func semanticClipRowCard(item: SyncClipEntry, colors: KeyboardThemeColors) -> some View {
        let kind = ClipContentClassifier.classify(item)

        return Button {
            handleTapClip(item, classifiedKind: kind)
        } label: {
            keyboardCardContainer(colors: colors) {
                switch kind {
                case .color(let swatch):
                    HStack(spacing: 9) {
                        KeyboardSwatchPreview(swatch: swatch, colors: colors, size: 32, cornerRadius: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                semanticMicroBadge(
                                    title: "颜色",
                                    icon: "eyedropper",
                                    ink: colors.colorInk,
                                    tint: colors.colorTint
                                )
                                Text(verbatim: swatch.hexString)
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(colors.textPrimary)
                                Text(verbatim: swatch.rgbString)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(colors.textSecondary)
                                    .lineLimit(1)
                            }
                            Text(verbatim: "\(item.deviceName) · 轻点上屏色值")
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
                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 5) {
                            semanticMicroBadge(
                                title: "链接",
                                icon: "link",
                                ink: colors.linkInk,
                                tint: colors.linkTint
                            )
                            Text(verbatim: domain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(colors.linkInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(colors.linkTint.opacity(0.85), in: Capsule())
                                .lineLimit(1)

                            Spacer(minLength: 4)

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

                case .image, .video:
                    let isVideo = (kind == .video)
                    HStack(spacing: 9) {
                        if let thumb = loadEntryThumbnail(for: item) {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .strokeBorder(colors.cardStroke, lineWidth: 0.5)
                                }
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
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
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(colors.textSecondary)
                                }
                                Text(verbatim: "· \(item.deviceName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(colors.textTertiary)
                                    .lineLimit(1)
                            }

                            Text(verbatim: isVideo ? (item.mediaFileName ?? "视频剪贴板条目") : "轻点复制图片，在输入框长按即可粘贴")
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
                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 5) {
                            semanticMicroBadge(
                                title: "文本",
                                icon: "text.alignleft",
                                ink: colors.accentInk,
                                tint: colors.accentSoft
                            )
                            Text(verbatim: item.deviceName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(colors.textTertiary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Image(systemName: "arrow.turn.down.left")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(colors.accentInk)
                        }

                        Text(verbatim: (item.text?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "（空文本）")
                            .font(.system(size: 12.5))
                            .foregroundStyle(colors.textPrimary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
                title: "暂无同步的常用片段",
                subtitle: "在 Mac 端 Puar 开启常用片段互通后，可在此一键上屏常用语与模板",
                colors: colors
            )
        } else {
            ForEach(list) { snip in
                Button {
                    onInsertText(snip.text)
                } label: {
                    keyboardCardContainer(colors: colors) {
                        VStack(alignment: .leading, spacing: 3.5) {
                            HStack(spacing: 5.5) {
                                semanticMicroBadge(
                                    title: snip.groupName.isEmpty ? "片段" : snip.groupName,
                                    icon: "bookmark.fill",
                                    ink: colors.snippetInk,
                                    tint: colors.snippetTint
                                )

                                Text(verbatim: snip.name)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(colors.textPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Image(systemName: "arrow.turn.down.left")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(colors.snippetInk)
                            }

                            Text(verbatim: snip.text)
                                .font(.system(size: 12.5))
                                .foregroundStyle(colors.textPrimary)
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
        let shape = RoundedRectangle(cornerRadius: 9.5, style: .continuous)
        let hairline = 1.0 / max(1.0, displayScale)

        return content()
            .padding(.horizontal, 9.5)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape
                        .fill(colors.keycapBottomShadow.opacity(0.45))
                        .offset(y: 0.85)
                    shape
                        .fill(colors.cardSurface)
                }
            }
            .overlay {
                shape
                    .strokeBorder(colors.cardStroke, lineWidth: hairline)
                    .allowsHitTesting(false)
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
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(colors.accentInk)
                .padding(.bottom, 1)

            Text(verbatim: title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(colors.textPrimary)

            Text(verbatim: subtitle)
                .font(.system(size: 11))
                .foregroundStyle(colors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    // ─── 三、底部人机工学功能键行（地球键 / 一键粘贴最新首条 / 空格 / 换行 / 退格）

    private func bottomErgonomicKeyRow(colors: KeyboardThemeColors) -> some View {
        let hasQuickFirstItem = canQuickPasteFirstItem

        return HStack(spacing: 6) {
            // 1. 地球输入法切换键（按系统要求动态展示）
            if needsGlobeKey {
                KeyboardKeycapButton(
                    role: .function,
                    colors: colors,
                    horizontalPadding: 12,
                    action: onAdvanceNextKeyboard
                ) {
                    Image(systemName: "globe")
                        .font(.system(size: 15, weight: .medium))
                }
                .accessibilityLabel("切换输入法")
            }

            // 2. 「一键粘贴最新首条」快捷主题色长键（盲打速贴神器）
            KeyboardKeycapButton(
                role: .accent,
                colors: colors,
                horizontalPadding: 11,
                isDisabled: !hasQuickFirstItem,
                action: pasteLatestFirstItem
            ) {
                HStack(spacing: 4.5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("一键粘贴最新首条")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .layoutPriority(1)

            // 3. 空格键帽
            KeyboardKeycapButton(
                role: .regular,
                colors: colors,
                horizontalPadding: 14,
                action: { onInsertText(" ") }
            ) {
                Text("空格")
                    .font(.system(size: 12.5, weight: .medium))
            }

            // 4. 换行键帽
            KeyboardKeycapButton(
                role: .function,
                colors: colors,
                horizontalPadding: 12,
                action: { onInsertText("\n") }
            ) {
                Image(systemName: "return")
                    .font(.system(size: 14, weight: .semibold))
            }
            .accessibilityLabel("换行")

            // 5. 退格删除键帽
            KeyboardKeycapButton(
                role: .function,
                colors: colors,
                horizontalPadding: 12,
                action: onDeleteBackward
            ) {
                Image(systemName: "delete.left")
                    .font(.system(size: 15, weight: .medium))
            }
            .accessibilityLabel("退格删除")
        }
        .padding(.horizontal, 8)
    }

    // ─── 四、数据加载、筛选、上屏与局域网直连同步逻辑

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

    /// 读取当前分区第 1 条文本或常用片段一键上屏；若仅含图片则一键复制首张图片。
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
            case (.all, _):
                true
            case (.link, .link):
                true
            case (.color, .color):
                true
            case (.image, .image), (.image, .video):
                true
            default:
                false
            }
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
            // 优先从 App Group 共享缓存读取高清原图写入系统剪贴板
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
                // 若已开启完全访问，后台静默拉取高清原图供后续复用
                Task { await prefetchOriginalImageIfPossible(item) }
                return
            }

        case .video:
            if let fileName = item.mediaFileName, !fileName.isEmpty {
                onInsertText(fileName)
            }
        }
    }

    private func prefetchOriginalImageIfPossible(_ item: SyncClipEntry) async {
        guard let mediaId = item.mediaId,
              PuarFormatters.isSafeMediaFileName(mediaId),
              let paired = sharedStore.loadPairedComputer() else {
            return
        }
        let destURL = sharedStore.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        guard !FileManager.default.fileExists(atPath: destURL.path) else { return }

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
                return
            }
        }
    }

    /// 开启「允许完全访问」后，直接通过局域网从已绑定 Mac 拉取最新剪贴板与常用片段。
    private func refreshDirectlyFromPairedMac() async {
        reloadFromAppGroup()
        guard let paired = sharedStore.loadPairedComputer(), !paired.primaryHost.isEmpty else {
            showBanner("已刷新本地共享剪贴板")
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
                    updatedAtMillis: state.serverTime
                )
                sharedStore.saveClipboardSnapshot(fresh)
                snapshot = fresh
                showBanner("已从 \(paired.deviceName) 同步最新内容")
                return
            }
        }
        showBanner("已刷新缓存（电脑暂未同网在线）")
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

// ─── 键盘端独立透明棋盘格与圆角色块预览

/// 键盘扩展内的真实圆角色块预览（含半透明 Alpha 棋盘格底层，零外部主应用依赖）。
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
                    colors.textPrimary.opacity(0.22),
                    lineWidth: 1.0 / max(1.0, displayScale)
                )
            }
            .accessibilityHidden(true)
    }
}
