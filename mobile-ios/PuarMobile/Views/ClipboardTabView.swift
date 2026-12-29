import AVKit
import PuarShared
import SwiftUI
import UIKit

// ─── 一、跨端剪贴板与常用片段工作台（对标 Paste / Maccy / Raycast，单击即用）

/// Puar iOS 剪贴板主工作台：极简顶栏 + 单行分段与搜索 + 单击即复制的高辨识度语义卡片流。
struct ClipboardTabView: View {
    private enum ClipboardSection: Int, CaseIterable, Hashable {
        case mac = 0
        case phone = 1
        case snippets = 2
    }

    private struct ClipImageLightboxItem: Identifiable {
        let id: String
        let entry: SyncClipEntry
        let title: String
        var fileURL: URL?
        let fallbackImage: UIImage?
    }

    private struct ClipVideoPreviewItem: Identifiable {
        let id: String
        let title: String
        let fileURL: URL
    }

    @Bindable var viewModel: PuarMobileViewModel
    var onOpenSettings: () -> Void = {}
    var onOpenPairing: () -> Void = {}
    var onOpenKeyboardGuide: () -> Void = {}

    @Bindable private var themeManager = HandworkThemeManager.shared
    @AppStorage("puar.clipboard.dismissedKeyboardTip") private var dismissedKeyboardTip: Bool = false

    @State private var selectedSection: ClipboardSection = .mac
    @State private var searchQuery: String = ""
    @State private var selectedGroupId: String?
    @State private var activeLightbox: ClipImageLightboxItem?
    @State private var activeVideoPreview: ClipVideoPreviewItem?
    @State private var downloadingMediaEntryId: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    private var config: ClipboardSyncConfig {
        viewModel.clipboardSnapshot.config
    }

    private var filteredMacClips: [SyncClipEntry] {
        filterClips(viewModel.clipboardSnapshot.macItems)
    }

    private var filteredPhoneClips: [SyncClipEntry] {
        filterClips(viewModel.clipboardSnapshot.phoneItems)
    }

    private var filteredSnippets: [SyncSnippet] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return viewModel.clipboardSnapshot.snippets.filter { snippet in
            let groupMatches = (selectedGroupId == nil) || (snippet.groupId == selectedGroupId)
            let queryMatches = query.isEmpty
                || snippet.name.lowercased().contains(query)
                || snippet.groupName.lowercased().contains(query)
                || snippet.text.lowercased().contains(query)
            return groupMatches && queryMatches
        }
    }

    private var searchPlaceholder: String {
        switch selectedSection {
        case .mac:
            "搜索电脑剪贴板、链接或 #HEX 色值…"
        case .phone:
            "搜索手机剪贴板历史…"
        case .snippets:
            "搜索常用片段标题、分组或内容…"
        }
    }

    var body: some View {
        let _ = themeManager.accentRGB

        NavigationStack {
            VStack(spacing: 0) {
                // ① 极简顶栏：「剪贴板」 + 一键投送当前剪贴板 + 设置
                PuarTabTopBar(
                    title: "剪贴板",
                    connectionState: viewModel.connectionState,
                    onOpenSettings: onOpenSettings
                ) {
                    PuarToolbarIconButton(
                        systemImage: "arrow.up.doc",
                        accessibilityLabel: "一键投送当前系统剪贴板到电脑"
                    ) {
                        viewModel.pushCurrentSystemPasteboard()
                    }
                }

                // ② 紧凑头部：单行来源分段 + 搜索框
                VStack(spacing: 9) {
                    HandworkSegmentedPicker(
                        options: [
                            .init(
                                value: ClipboardSection.mac,
                                title: "电脑",
                                count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? viewModel.clipboardSnapshot.macItems.count
                                    : filteredMacClips.count
                            ),
                            .init(
                                value: ClipboardSection.phone,
                                title: "手机",
                                count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? viewModel.clipboardSnapshot.phoneItems.count
                                    : filteredPhoneClips.count
                            ),
                            .init(
                                value: ClipboardSection.snippets,
                                title: "常用片段",
                                count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedGroupId == nil
                                    ? viewModel.clipboardSnapshot.snippets.count
                                    : filteredSnippets.count
                            )
                        ],
                        selection: $selectedSection,
                        title: "剪贴板来源切换"
                    )

                    HandworkSearchField(
                        placeholder: searchPlaceholder,
                        text: $searchQuery
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 10)

                // ③ 主内容卡片流（85%+ 屏效）
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        conditionalTopNotice

                        sectionContentStream

                        if !dismissedKeyboardTip {
                            keyboardFooterTipBanner
                                .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await viewModel.syncClipboardNow(silent: false)
                }
            }
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $activeLightbox) { payload in
                HandworkImageLightboxModal(
                    title: payload.title,
                    fileURL: payload.fileURL,
                    fallbackImage: payload.fallbackImage,
                    onClose: { activeLightbox = nil }
                )
                .task(id: payload.id) {
                    guard payload.fileURL == nil else { return }
                    if let downloadedURL = await viewModel.resolveOrDownloadClipMediaURL(for: payload.entry),
                       activeLightbox?.id == payload.id {
                        activeLightbox?.fileURL = downloadedURL
                    }
                }
            }
            .sheet(item: $activeVideoPreview) { videoItem in
                ClipInlineVideoPlayerSheet(title: videoItem.title, fileURL: videoItem.fileURL) {
                    activeVideoPreview = nil
                }
            }
        }
    }

    // ─── 二、条件性单行轻提示（仅未绑定、凭证失效或电脑未开启同步时展示）

    @ViewBuilder
    private var conditionalTopNotice: some View {
        switch viewModel.connectionState {
        case .unpaired:
            PuarSubtleNoticeBanner(
                icon: "qrcode.viewfinder",
                text: "未绑定 Mac · 绑定后自动互通电脑剪贴板",
                tone: .accent,
                actionTitle: "去绑定",
                action: onOpenPairing
            )
        case .authRevoked:
            PuarSubtleNoticeBanner(
                icon: "exclamationmark.shield.fill",
                text: "电脑信任凭证已失效，请重新扫码绑定",
                tone: .danger,
                actionTitle: "重新绑定",
                action: onOpenPairing
            )
        default:
            if !config.enabled {
                PuarSubtleNoticeBanner(
                    icon: "pause.circle",
                    text: "电脑端暂未开启手机剪贴板互通",
                    tone: .warning,
                    actionTitle: "刷新",
                    action: {
                        Task { await viewModel.syncClipboardNow(silent: false) }
                    }
                )
            }
        }
    }

    /// 列表最底部的极克制可关闭速贴键盘无框轻引导浮卡。
    private var keyboardFooterTipBanner: some View {
        let shape = HandworkStyle.shape(16)
        let hairline = HandworkStyle.hairline(displayScale)

        return HStack(spacing: 8) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onOpenKeyboardGuide()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)

                    Text("想在微信/备忘录一键输入？去开启 Puar 速贴键盘 →")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    dismissedKeyboardTip = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭快捷键盘提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background {
            shape.fill(HandworkStyle.surface)
                .shadow(
                    color: HandworkStyle.shadowColor(for: scheme),
                    radius: 7,
                    y: 2
                )
        }
        .overlay {
            if scheme == .dark {
                shape.strokeBorder(Color.white.opacity(0.055), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
    }

    // ─── 三、主内容流分发

    @ViewBuilder
    private var sectionContentStream: some View {
        switch selectedSection {
        case .mac:
            clipEntriesList(items: filteredMacClips, isMacSection: true)
        case .phone:
            clipEntriesList(items: filteredPhoneClips, isMacSection: false)
        case .snippets:
            snippetsSectionView
        }
    }

    @ViewBuilder
    private func clipEntriesList(items: [SyncClipEntry], isMacSection: Bool) -> some View {
        let hasActiveQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if items.isEmpty {
            Group {
                if hasActiveQuery {
                    HandworkEmptyState(
                        symbol: "magnifyingglass",
                        title: "未找到匹配的剪贴板条目",
                        detail: "支持按文本内容、网址域名、#HEX 色值或文件名检索。",
                        actionTitle: "清空搜索",
                        action: { searchQuery = "" }
                    )
                } else if isMacSection {
                    HandworkEmptyState(
                        symbol: "laptopcomputer.and.iphone",
                        title: "暂无电脑剪贴板记录",
                        detail: "与已绑定的 Mac 同网时，电脑复制的文字、颜色、链接与截图会自动同步至此。",
                        actionTitle: "立即刷新",
                        action: { Task { await viewModel.syncClipboardNow(silent: false) } }
                    )
                } else {
                    HandworkEmptyState(
                        symbol: "doc.on.clipboard",
                        title: "暂无手机剪贴板历史",
                        detail: "在其他应用复制图文后，点右上角投送图标即可留存并推送至电脑。",
                        actionTitle: "投送当前剪贴板",
                        action: { viewModel.pushCurrentSystemPasteboard() }
                    )
                }
            }
            .padding(.top, 28)
        } else {
            ForEach(items) { entry in
                semanticClipCard(for: entry)
            }
        }
    }

    // ─── 四、高辨识度清爽卡片流（单击即复制/预览，右上角轻巧更多菜单）

    @ViewBuilder
    private func semanticClipCard(for entry: SyncClipEntry) -> some View {
        let semanticKind = ClipContentClassifier.classify(entry)

        HandworkCard(padding: 15) {
            switch semanticKind {
            case .color(let swatch):
                colorClipCardContent(entry: entry, swatch: swatch, semanticKind: semanticKind)
            case .link(let url, let domain):
                linkClipCardContent(entry: entry, url: url, domain: domain, semanticKind: semanticKind)
            case .image:
                mediaClipCardContent(entry: entry, isVideo: false, semanticKind: semanticKind)
            case .video:
                mediaClipCardContent(entry: entry, isVideo: true, semanticKind: semanticKind)
            case .text, .snippet:
                textOrCodeClipCardContent(entry: entry, semanticKind: semanticKind)
            }
        }
        .contextMenu {
            clipMenuActions(for: entry, semanticKind: semanticKind)
        }
    }

    /// 1. 色卡：46pt 大圆角棋盘格色块 + 等宽 HEX/RGB + 单击即复制。
    private func colorClipCardContent(
        entry: SyncClipEntry,
        swatch: ClipColorSwatchValue,
        semanticKind: ClipSemanticKind
    ) -> some View {
        HStack(alignment: .center, spacing: 13) {
            ClipSwatchPreview(swatch: swatch, size: 46, cornerRadius: 13)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(verbatim: swatch.hexString)
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textPrimary)

                Text(verbatim: swatch.rgbString)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)

                entryMetaCaption(entry: entry)
            }

            Spacer(minLength: 4)

            cardMoreMenuButton(entry: entry, semanticKind: semanticKind)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            copyRawTextWithFeedback(swatch.hexString, toast: "已复制 \(swatch.hexString)")
        }
    }

    /// 2. 链接：靛蓝微标 + 清晰域名 + URL + 单击即复制。
    private func linkClipCardContent(
        entry: SyncClipEntry,
        url: URL,
        domain: String,
        semanticKind: ClipSemanticKind
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .bold))
                    Text(verbatim: domain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(HandworkStyle.Clip.linkInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(HandworkStyle.Clip.linkTint, in: Capsule())

                entryMetaCaption(entry: entry)

                Spacer(minLength: 4)

                cardMoreMenuButton(entry: entry, semanticKind: semanticKind)
            }

            Text(verbatim: entry.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url.absoluteString)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(3)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.copyClipEntryToSystemPasteboard(entry)
        }
    }

    /// 3. 图片与视频：清爽圆角预览图，点击进灯箱/播放器，右侧提供轻巧一键复制原图图标按钮。
    private func mediaClipCardContent(
        entry: SyncClipEntry,
        isVideo: Bool,
        semanticKind: ClipSemanticKind
    ) -> some View {
        let previewImage = loadClipPreviewImage(for: entry)
        let sizeText = (entry.mediaSize ?? 0) > 0 ? PuarFormatters.formatBytes(entry.mediaSize ?? 0) : nil
        let isDownloadingThis = (downloadingMediaEntryId == entry.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 3.5) {
                    Image(systemName: isVideo ? "video.fill" : "photo")
                        .font(.system(size: 10, weight: .semibold))
                    Text(isVideo ? "视频" : "图片")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(HandworkStyle.Clip.imageInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(HandworkStyle.Clip.imageTint, in: Capsule())

                if let sizeText {
                    Text(sizeText)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textTertiary)
                }

                entryMetaCaption(entry: entry)

                Spacer(minLength: 4)

                if !isVideo {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.copyClipEntryToSystemPasteboard(entry)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 28, height: 28)
                            .background(HandworkStyle.softAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("一键复制原图")
                }

                cardMoreMenuButton(entry: entry, semanticKind: semanticKind)
            }

            Button {
                handleTapMediaPreview(entry: entry, isVideo: isVideo, fallbackImage: previewImage)
            } label: {
                ZStack {
                    if let uiImg = previewImage {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 152)
                            .clipped()
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: isVideo ? "film" : "photo")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(HandworkStyle.Clip.imageInk)
                            Text(verbatim: entry.mediaFileName ?? (isVideo ? "轻点播放视频" : "轻点查看高清原图"))
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 110)
                        .background(HandworkStyle.Clip.imageTint.opacity(0.4))
                    }

                    if isDownloadingThis {
                        Circle()
                            .fill(.black.opacity(0.5))
                            .frame(width: 42, height: 42)
                            .overlay { ProgressView().tint(.white) }
                    } else if isVideo {
                        Circle()
                            .fill(.black.opacity(0.52))
                            .frame(width: 42, height: 42)
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: 1.5)
                            }
                    }
                }
                .clipShape(HandworkStyle.shape(14))
            }
            .buttonStyle(.plain)
        }
    }

    /// 4. 文本与代码：智能识别代码片段呈现无框微灰等宽圆角视窗，单击整张卡片即复制。
    private func textOrCodeClipCardContent(
        entry: SyncClipEntry,
        semanticKind: ClipSemanticKind
    ) -> some View {
        let trimmedText = (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isCodeLike = Self.looksLikeCodeSnippet(trimmedText)
        let codeShape = HandworkStyle.shape(12)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if isCodeLike {
                    HStack(spacing: 3.5) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("代码")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(HandworkStyle.softFill, in: Capsule())
                }

                entryMetaCaption(entry: entry)

                if !trimmedText.isEmpty {
                    Text("· \(trimmedText.count) 字")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textTertiary)
                }

                Spacer(minLength: 4)

                cardMoreMenuButton(entry: entry, semanticKind: semanticKind)
            }

            if isCodeLike {
                Text(verbatim: trimmedText)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(5)
                    .lineSpacing(3)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.pillTrack, in: codeShape)
            } else {
                Text(verbatim: trimmedText.isEmpty ? "（空文本）" : trimmedText)
                    .font(.system(size: 14.5))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(5)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.copyClipEntryToSystemPasteboard(entry)
        }
    }

    private func cardMoreMenuButton(entry: SyncClipEntry, semanticKind: ClipSemanticKind) -> some View {
        Menu {
            clipMenuActions(for: entry, semanticKind: semanticKind)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(HandworkStyle.textTertiary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多操作")
    }

    @ViewBuilder
    private func clipMenuActions(for entry: SyncClipEntry, semanticKind: ClipSemanticKind) -> some View {
        switch semanticKind {
        case .color(let swatch):
            Button {
                copyRawTextWithFeedback(swatch.hexString, toast: "已复制 \(swatch.hexString)")
            } label: {
                Label("复制 HEX (\(swatch.hexString))", systemImage: "doc.on.doc")
            }
            Button {
                copyRawTextWithFeedback(swatch.rgbString, toast: "已复制 \(swatch.rgbString)")
            } label: {
                Label("复制 RGB", systemImage: "eyedropper")
            }
        case .link(let url, _):
            Button {
                viewModel.copyClipEntryToSystemPasteboard(entry)
            } label: {
                Label("复制链接", systemImage: "doc.on.doc")
            }
            Button {
                UIApplication.shared.open(url)
            } label: {
                Label("Safari 打开", systemImage: "safari")
            }
        case .image:
            Button {
                viewModel.copyClipEntryToSystemPasteboard(entry)
            } label: {
                Label("复制原图", systemImage: "doc.on.doc")
            }
            Button {
                handleTapMediaPreview(entry: entry, isVideo: false, fallbackImage: loadClipPreviewImage(for: entry))
            } label: {
                Label("全屏查看原图", systemImage: "arrow.up.left.and.arrow.down.right")
            }
        case .video:
            Button {
                handleTapMediaPreview(entry: entry, isVideo: true, fallbackImage: loadClipPreviewImage(for: entry))
            } label: {
                Label("播放视频", systemImage: "play.fill")
            }
        case .text, .snippet:
            Button {
                viewModel.copyClipEntryToSystemPasteboard(entry)
            } label: {
                Label("复制", systemImage: "doc.on.doc")
            }
        }

        if let text = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            Button {
                _ = viewModel.saveClipTextAsNote(text)
            } label: {
                Label("存为笔记", systemImage: "note.text.badge.plus")
            }

            Button {
                viewModel.sendQuickText(text)
            } label: {
                Label("发送到电脑", systemImage: "paperplane")
            }
        }

        Divider()

        Button(role: .destructive) {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            viewModel.deleteClipEntry(entry)
            viewModel.showToast("已删除该条目")
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // ─── 五、常用片段专区（轻分组胶囊筛选 + 单击即复制）

    @ViewBuilder
    private var snippetsSectionView: some View {
        if !config.syncSnippets {
            HandworkEmptyState(
                symbol: "bookmark.slash",
                title: "电脑端未开启常用片段同步",
                detail: "可在 Mac 端 Puar 设置中开启「同步常用片段」，开启后可在此一键复制与速贴。",
                actionTitle: "刷新同步状态",
                action: { Task { await viewModel.syncClipboardNow(silent: false) } }
            )
            .padding(.top, 28)
        } else {
            if !viewModel.clipboardSnapshot.snippetGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6.5) {
                        HandworkFilterPill(
                            title: "全部",
                            isSelected: selectedGroupId == nil,
                            count: viewModel.clipboardSnapshot.snippets.count,
                            activeTone: .snippet
                        ) {
                            selectedGroupId = nil
                        }

                        ForEach(viewModel.clipboardSnapshot.snippetGroups) { group in
                            let groupCount = viewModel.clipboardSnapshot.snippets.filter { $0.groupId == group.id }.count
                            let isSelected = (selectedGroupId == group.id)
                            HandworkFilterPill(
                                title: group.name,
                                isSelected: isSelected,
                                count: groupCount,
                                activeTone: .snippet
                            ) {
                                selectedGroupId = isSelected ? nil : group.id
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            if filteredSnippets.isEmpty {
                let hasFilter = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedGroupId != nil
                Group {
                    if hasFilter {
                        HandworkEmptyState(
                            symbol: "magnifyingglass",
                            title: "未找到匹配的常用片段",
                            detail: "尝试切换分组或清空搜索词。",
                            actionTitle: "重置筛选",
                            action: {
                                searchQuery = ""
                                selectedGroupId = nil
                            }
                        )
                    } else {
                        HandworkEmptyState(
                            symbol: "bookmark",
                            title: "暂无常用片段",
                            detail: "在 Mac 端 Puar 添加常用回复、地址或代码模板后，将自动同步至此。",
                            actionTitle: "立即刷新",
                            action: { Task { await viewModel.syncClipboardNow(silent: false) } }
                        )
                    }
                }
                .padding(.top, 28)
            } else {
                ForEach(filteredSnippets) { snip in
                    snippetCard(for: snip)
                }
            }
        }
    }

    private func snippetCard(for snip: SyncSnippet) -> some View {
        let shape = HandworkStyle.shape(12)

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    if !snip.groupName.isEmpty {
                        Text(verbatim: snip.groupName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(HandworkStyle.Clip.snippetInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(HandworkStyle.Clip.snippetTint, in: Capsule())
                    }

                    Text(verbatim: snip.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Menu {
                        Button {
                            copyRawTextWithFeedback(snip.text, toast: "已复制「\(snip.name)」")
                        } label: {
                            Label("复制内容", systemImage: "doc.on.doc")
                        }
                        Button {
                            _ = viewModel.saveClipTextAsNote("# \(snip.name)\n\n\(snip.text)")
                        } label: {
                            Label("存为笔记", systemImage: "note.text.badge.plus")
                        }
                        Button {
                            viewModel.sendQuickText(snip.text)
                        } label: {
                            Label("发送到电脑", systemImage: "paperplane")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                }

                Text(verbatim: snip.text)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(4)
                    .lineSpacing(3)
                    .padding(10.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.pillTrack, in: shape)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            copyRawTextWithFeedback(snip.text, toast: "已复制「\(snip.name)」")
        }
        .contextMenu {
            Button {
                copyRawTextWithFeedback(snip.text, toast: "已复制「\(snip.name)」")
            } label: {
                Label("复制片段", systemImage: "doc.on.doc")
            }
            Button {
                _ = viewModel.saveClipTextAsNote("# \(snip.name)\n\n\(snip.text)")
            } label: {
                Label("存为笔记", systemImage: "note.text.badge.plus")
            }
            Button {
                viewModel.sendQuickText(snip.text)
            } label: {
                Label("发送到电脑", systemImage: "paperplane")
            }
        }
    }

    // ─── 六、共用辅助工具

    private func entryMetaCaption(entry: SyncClipEntry) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: entry.deviceName)
                .lineLimit(1)
            if entry.createdAt > 0 {
                Text("·")
                Text(verbatim: Self.formatRelativeTimestamp(entry.createdAt))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(HandworkStyle.textTertiary)
    }

    private func copyRawTextWithFeedback(_ text: String, toast: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIPasteboard.general.string = text
        viewModel.showToast(toast)
    }

    private func localCachedMediaURL(for entry: SyncClipEntry) -> URL? {
        guard let mediaId = entry.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) else {
            return nil
        }
        let candidate = viewModel.sharedStorage.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private func loadClipPreviewImage(for entry: SyncClipEntry) -> UIImage? {
        if entry.kind.lowercased() == SyncClipEntry.kindImage,
           let cachedURL = localCachedMediaURL(for: entry),
           let data = try? Data(contentsOf: cachedURL),
           let fullImage = UIImage(data: data) {
            return fullImage
        }
        if let base64 = entry.thumbnailBase64,
           let data = Data(base64Encoded: base64),
           let thumb = UIImage(data: data) {
            return thumb
        }
        return nil
    }

    private func handleTapMediaPreview(entry: SyncClipEntry, isVideo: Bool, fallbackImage: UIImage?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let title = entry.mediaFileName ?? "\(entry.deviceName) · \(isVideo ? "剪贴板视频" : "剪贴板原图")"

        if !isVideo {
            activeLightbox = ClipImageLightboxItem(
                id: entry.id,
                entry: entry,
                title: title,
                fileURL: localCachedMediaURL(for: entry),
                fallbackImage: fallbackImage
            )
            return
        }

        if let cachedURL = localCachedMediaURL(for: entry) {
            activeVideoPreview = ClipVideoPreviewItem(id: entry.id, title: title, fileURL: cachedURL)
            return
        }

        downloadingMediaEntryId = entry.id
        Task {
            let resolved = await viewModel.resolveOrDownloadClipMediaURL(for: entry)
            downloadingMediaEntryId = nil
            if let resolved {
                activeVideoPreview = ClipVideoPreviewItem(id: entry.id, title: title, fileURL: resolved)
            } else if fallbackImage != nil {
                activeLightbox = ClipImageLightboxItem(
                    id: entry.id,
                    entry: entry,
                    title: title,
                    fileURL: nil,
                    fallbackImage: fallbackImage
                )
                viewModel.showToast("连接电脑后可拉取高清原视频")
            } else {
                viewModel.showToast("请先与电脑处于同一局域网以拉取视频")
            }
        }
    }

    private func filterClips(_ list: [SyncClipEntry]) -> [SyncClipEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return list }

        return list.filter { entry in
            if entry.text?.lowercased().contains(query) == true { return true }
            if entry.mediaFileName?.lowercased().contains(query) == true { return true }
            if entry.deviceName.lowercased().contains(query) { return true }

            switch ClipContentClassifier.classify(entry) {
            case .color(let swatch):
                return swatch.hexString.lowercased().contains(query)
                    || swatch.rgbString.lowercased().contains(query)
                    || "颜色 color hex rgb".contains(query)
            case .link(_, let domain):
                return domain.lowercased().contains(query)
                    || "链接 link url".contains(query)
            case .image:
                return "图片 image photo".contains(query)
            case .video:
                return "视频 video".contains(query)
            case .text, .snippet:
                return false
            }
        }
    }

    /// 启发式识别常见代码片段、结构化数据或终端命令，用于呈现清晰等宽视窗。
    private static func looksLikeCodeSnippet(_ text: String) -> Bool {
        guard text.count >= 12 else { return false }
        if text.hasPrefix("{") && text.hasSuffix("}") && text.contains(":") { return true }
        if text.hasPrefix("[") && text.hasSuffix("]") && text.contains("{") { return true }
        if text.contains("```") { return true }
        let codeTokens = [
            "func ", "struct ", "class ", "import ", "const ", "let ", "var ",
            "return ", "SELECT ", "curl ", "git ", "swift ", "python3 ", "npm ", "=>"
        ]
        let hasNewline = text.contains("\n")
        let tokenMatches = codeTokens.filter { text.contains($0) }.count
        return tokenMatches >= 2 || (hasNewline && tokenMatches >= 1)
    }

    private static func formatRelativeTimestamp(_ millis: Int64) -> String {
        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let deltaSeconds = max(0, (nowMillis - millis) / 1000)
        if deltaSeconds < 45 { return "刚刚" }
        let minutes = deltaSeconds / 60
        if minutes < 60 { return "\(minutes) 分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) 小时前" }
        let days = hours / 24
        if days < 7 { return "\(days) 天前" }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// ─── 七、剪贴板视频内联播放器抽屉

private struct ClipInlineVideoPlayerSheet: View {
    let title: String
    let fileURL: URL
    let onClose: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: fileURL) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", action: onClose)
                }
            }
            .onAppear {
                let avPlayer = AVPlayer(url: fileURL)
                player = avPlayer
                avPlayer.play()
            }
            .onDisappear {
                player?.pause()
                player = nil
            }
        }
    }
}
