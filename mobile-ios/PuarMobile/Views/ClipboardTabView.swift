import AVKit
import PuarShared
import SwiftUI
import UIKit

// ─── 剪贴板与跨端速贴中心主视图

/// iOS 跨端剪贴板、桌面端同款智能语义卡片流、常用片段与 `PuarKeyboardExtension` 快捷键盘中心。
struct ClipboardTabView: View {
    /// 顶部分段导航枚举（电脑剪贴板 / 手机历史 / 常用片段）。
    private enum ClipboardSection: Int, CaseIterable, Hashable {
        case mac = 0
        case phone = 1
        case snippets = 2
    }

    /// 全屏原图双指缩放灯箱载荷。
    private struct ClipImageLightboxItem: Identifiable {
        let id: String
        let entry: SyncClipEntry
        let title: String
        var fileURL: URL?
        let fallbackImage: UIImage?
    }

    /// 全屏视频预览载荷。
    private struct ClipVideoPreviewItem: Identifiable {
        let id: String
        let title: String
        let fileURL: URL
    }

    @Bindable var viewModel: PuarMobileViewModel
    @State private var selectedSection: ClipboardSection = .mac
    @State private var searchQuery: String = ""
    @State private var selectedGroupId: String?
    @State private var showKeyboardGuideSheet: Bool = false
    @State private var activeLightbox: ClipImageLightboxItem?
    @State private var activeVideoPreview: ClipVideoPreviewItem?
    @State private var downloadingMediaEntryId: String?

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
            "搜索电脑剪贴板文字、域名或 #HEX 色值…"
        case .phone:
            "搜索本机剪贴板历史、链接或色值…"
        case .snippets:
            "搜索常用片段标题、分组或正文…"
        }
    }

    var body: some View {
        // 订阅动态品牌主题色变更，确保 6 套主题切换时全局即时刷新
        let _ = HandworkThemeManager.shared.accentRGB

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 11) {
                // 一、紧凑型跨端剪贴板状态舱卡片（将 85% 首屏空间留给核心内容流）
                compactStatusPodCard

                // 二、弹性滑动分段导航与柔和无框实时搜索栏
                navigationAndSearchHeader

                // 三、桌面端同款智能语义卡片流与常用片段专区
                sectionContentStream
            }
            .padding(.horizontal, 15)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(HandworkStyle.canvas)
        .sheet(isPresented: $showKeyboardGuideSheet) {
            KeyboardSetupGuideSheet()
        }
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

    // ─── 一、顶部紧凑状态舱卡片

    private var compactStatusPodCard: some View {
        HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                // 第一行：简洁标题 + 电脑端主控策略微胶囊 + 旋转同步刷新按钮
                HStack(spacing: 6) {
                    Text("跨端剪贴板")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            HandworkBadge(
                                text: "上限 \(config.normalizedMaxCount) 条",
                                tone: .neutral
                            )
                            HandworkBadge(
                                text: enabledTypesShortSummary,
                                tone: config.enabled ? .accent : .warning,
                                dot: config.enabled
                            )
                        }
                    }

                    Spacer(minLength: 2)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task {
                            await viewModel.syncClipboardNow(silent: false)
                        }
                    } label: {
                        ZStack {
                            HandworkStyle.shape(HandworkStyle.Radius.button)
                                .fill(HandworkStyle.softAccent)
                                .overlay {
                                    HandworkStyle.shape(HandworkStyle.Radius.button)
                                        .strokeBorder(
                                            HandworkStyle.accent.opacity(0.26),
                                            lineWidth: HandworkStyle.hairline(displayScale)
                                        )
                                }

                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .rotationEffect(.degrees(viewModel.isSyncingClipboard ? 360 : 0))
                                .animation(
                                    viewModel.isSyncingClipboard
                                        ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                                        : .easeOut(duration: 0.2),
                                    value: viewModel.isSyncingClipboard
                                )
                        }
                        .frame(width: 31, height: 31)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncingClipboard)
                    .accessibilityLabel("同步跨端剪贴板")
                }

                // 第二行：投送本机剪贴板主按钮 + 快捷键盘指南次级胶囊按钮
                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.pushCurrentSystemPasteboard()
                    } label: {
                        HStack(spacing: 5.5) {
                            Image(systemName: "arrow.up.doc.on.clipboard")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("投送本机剪贴板")
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showKeyboardGuideSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "keyboard")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                            Text("快捷键盘指南")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    private var enabledTypesShortSummary: String {
        guard config.enabled else { return "同步已暂停" }
        var types: [String] = []
        if config.syncText { types.append("文本") }
        if config.syncImage { types.append("图片") }
        if config.syncVideo { types.append("视频") }
        return types.isEmpty ? "未勾选类型" : types.joined(separator: "/")
    }

    // ─── 二、分段导航与实时搜索

    private var navigationAndSearchHeader: some View {
        VStack(spacing: 9) {
            HandworkSegmentedPicker(
                options: [
                    .init(
                        value: ClipboardSection.mac,
                        title: "电脑",
                        icon: "laptopcomputer",
                        count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? viewModel.clipboardSnapshot.macItems.count
                            : filteredMacClips.count
                    ),
                    .init(
                        value: ClipboardSection.phone,
                        title: "手机",
                        icon: "iphone",
                        count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? viewModel.clipboardSnapshot.phoneItems.count
                            : filteredPhoneClips.count
                    ),
                    .init(
                        value: ClipboardSection.snippets,
                        title: "常用片段",
                        icon: "bookmark.fill",
                        count: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedGroupId == nil
                            ? viewModel.clipboardSnapshot.snippets.count
                            : filteredSnippets.count
                    )
                ],
                selection: $selectedSection,
                title: "剪贴板与常用片段分区"
            )

            HandworkSearchField(
                placeholder: searchPlaceholder,
                text: $searchQuery
            )
        }
    }

    // ─── 三、主内容流分发

    @ViewBuilder
    private var sectionContentStream: some View {
        switch selectedSection {
        case .mac:
            clipEntriesList(
                items: filteredMacClips,
                isMacSection: true
            )
        case .phone:
            clipEntriesList(
                items: filteredPhoneClips,
                isMacSection: false
            )
        case .snippets:
            snippetsSectionView
        }
    }

    @ViewBuilder
    private func clipEntriesList(items: [SyncClipEntry], isMacSection: Bool) -> some View {
        let hasActiveQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if items.isEmpty {
            HandworkCard(padding: 16) {
                if hasActiveQuery {
                    HandworkEmptyState(
                        symbol: "magnifyingglass",
                        title: "未找到匹配的剪贴板条目",
                        detail: "尝试更换关键词，支持按文本内容、网址域名、#HEX 色值或文件名检索。",
                        actionTitle: "清空搜索词",
                        action: { searchQuery = "" }
                    )
                } else if isMacSection {
                    HandworkEmptyState(
                        symbol: "laptopcomputer.and.iphone",
                        title: "暂无电脑同步的剪贴板",
                        detail: "与已绑定的 Mac 处于同一局域网时，在电脑上复制的文字、颜色、链接与截图会自动汇聚于此。",
                        actionTitle: "立即拉取电脑剪贴板",
                        action: {
                            Task { await viewModel.syncClipboardNow(silent: false) }
                        }
                    )
                } else {
                    HandworkEmptyState(
                        symbol: "doc.on.clipboard",
                        title: "暂无本机剪贴板历史",
                        detail: "在其他应用复制文本、链接或图片后，轻点「投送本机剪贴板」即可留存并推送至电脑端。",
                        actionTitle: "投送本机剪贴板",
                        action: { viewModel.pushCurrentSystemPasteboard() }
                    )
                }
            }
        } else {
            ForEach(items) { entry in
                semanticClipCard(for: entry)
            }
        }
    }

    // ─── 四、桌面端 ClipPalette 同款智能语义剪贴板卡片

    @ViewBuilder
    private func semanticClipCard(for entry: SyncClipEntry) -> some View {
        let semanticKind = ClipContentClassifier.classify(entry)

        HandworkCard(padding: 13) {
            switch semanticKind {
            case .color(let swatch):
                colorClipCardContent(entry: entry, swatch: swatch)
            case .link(let url, let domain):
                linkClipCardContent(entry: entry, url: url, domain: domain)
            case .image:
                mediaClipCardContent(entry: entry, isVideo: false)
            case .video:
                mediaClipCardContent(entry: entry, isVideo: true)
            case .text, .snippet:
                textClipCardContent(entry: entry)
            }
        }
        .contextMenu {
            clipContextMenuItems(for: entry, semanticKind: semanticKind)
        }
    }

    /// 1. 颜色值语义卡片（左侧真实圆角透明棋盘格色块 + 等宽 HEX/RGB + 双复制胶囊）。
    private func colorClipCardContent(entry: SyncClipEntry, swatch: ClipColorSwatchValue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ClipSwatchPreview(swatch: swatch, size: 44, cornerRadius: 11)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: swatch.hexString)
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(HandworkStyle.textPrimary)

                        HandworkBadge(text: "颜色", icon: "eyedropper", tone: .violet)
                    }

                    Text(verbatim: swatch.rgbString)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)

                    entryMetaCaption(entry: entry)
                }

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                clipActionCapsule(
                    title: "复制 HEX",
                    icon: "number",
                    tone: .violet
                ) {
                    copyRawTextWithFeedback(swatch.hexString, toast: "已复制 HEX 色值 \(swatch.hexString)")
                }

                clipActionCapsule(
                    title: "复制 RGB",
                    icon: "slider.horizontal.3",
                    tone: .neutral
                ) {
                    copyRawTextWithFeedback(swatch.rgbString, toast: "已复制 \(swatch.rgbString)")
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            copyRawTextWithFeedback(swatch.hexString, toast: "已复制色值 \(swatch.hexString)")
        }
    }

    /// 2. 链接语义卡片（靛蓝链接徽章 + 域名高亮胶囊 + 完整 URL + 复制/Safari 打开）。
    private func linkClipCardContent(entry: SyncClipEntry, url: URL, domain: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HandworkBadge(text: "链接", icon: "link", tone: .link)
                HandworkBadge(
                    text: domain,
                    background: HandworkStyle.Clip.linkTint.opacity(0.85),
                    foreground: HandworkStyle.Clip.linkInk,
                    icon: "globe"
                )
                Spacer(minLength: 4)
                entryMetaCaption(entry: entry)
            }

            Text(verbatim: entry.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url.absoluteString)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(3)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                clipActionCapsule(
                    title: "复制链接",
                    icon: "doc.on.doc",
                    tone: .neutral
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.copyClipEntryToSystemPasteboard(entry)
                }

                clipActionCapsule(
                    title: "Safari 打开",
                    icon: "safari",
                    tone: .link
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    UIApplication.shared.open(url)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.copyClipEntryToSystemPasteboard(entry)
        }
    }

    /// 3. 图片与视频媒体语义卡片（暖琥珀徽章 + 文件大小 + 高清圆角预览 + 全屏双指缩放灯箱 + 复制原图）。
    private func mediaClipCardContent(entry: SyncClipEntry, isVideo: Bool) -> some View {
        let previewImage = loadClipPreviewImage(for: entry)
        let sizeText = (entry.mediaSize ?? 0) > 0 ? PuarFormatters.formatBytes(entry.mediaSize ?? 0) : nil
        let isDownloadingThis = (downloadingMediaEntryId == entry.id)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HandworkBadge(
                    text: isVideo ? "视频" : "图片",
                    icon: isVideo ? "video.fill" : "photo",
                    tone: .media
                )
                if let sizeText {
                    HandworkBadge(text: sizeText, tone: .neutral)
                }
                Spacer(minLength: 4)
                entryMetaCaption(entry: entry)
            }

            // 中部高清圆角媒体预览区（轻点打开全屏缩放灯箱或视频播放器）
            Button {
                handleTapMediaPreview(entry: entry, isVideo: isVideo, fallbackImage: previewImage)
            } label: {
                ZStack {
                    if let uiImg = previewImage {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 164)
                            .clipped()
                    } else {
                        VStack(spacing: 7) {
                            Image(systemName: isVideo ? "film.stack" : "photo.on.rectangle.angled")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(HandworkStyle.Clip.imageInk)
                            Text(verbatim: entry.mediaFileName ?? (isVideo ? "跨端视频剪贴板" : "点击加载高清原图"))
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                        .background(HandworkStyle.Clip.imageTint.opacity(0.45))
                    }

                    // 视频中央播放角标或图片右上角放大微角标
                    if isDownloadingThis {
                        ZStack {
                            Circle()
                                .fill(.black.opacity(0.48))
                                .frame(width: 44, height: 44)
                            ProgressView()
                                .tint(.white)
                        }
                    } else if isVideo {
                        ZStack {
                            Circle()
                                .fill(.black.opacity(0.52))
                                .frame(width: 44, height: 44)
                            Image(systemName: "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 1.5)
                        }
                    } else if previewImage != nil {
                        VStack {
                            HStack {
                                Spacer()
                                HStack(spacing: 3.5) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                    Text(hasCachedOriginalMedia(for: entry) ? "高清原图" : "查看原图")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.46), in: Capsule())
                                .padding(8)
                            }
                            Spacer()
                        }
                    }
                }
                .clipShape(HandworkStyle.shape(11))
                .overlay {
                    HandworkStyle.shape(11)
                        .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(displayScale))
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                if let fileName = entry.mediaFileName, !fileName.isEmpty {
                    Text(verbatim: fileName)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if !isVideo {
                    clipActionCapsule(
                        title: "全屏查看",
                        icon: "magnifyingglass.circle",
                        tone: .neutral
                    ) {
                        handleTapMediaPreview(entry: entry, isVideo: false, fallbackImage: previewImage)
                    }

                    clipActionCapsule(
                        title: "复制原图",
                        icon: "doc.on.doc",
                        tone: .media
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.copyClipEntryToSystemPasteboard(entry)
                    }
                } else {
                    clipActionCapsule(
                        title: "播放视频",
                        icon: "play.circle",
                        tone: .media
                    ) {
                        handleTapMediaPreview(entry: entry, isVideo: true, fallbackImage: previewImage)
                    }
                }
            }
        }
    }

    /// 4. 文本语义卡片（松青主题色徽章 + 字数微标 + 清晰五列排版 + 复制/存为笔记）。
    private func textClipCardContent(entry: SyncClipEntry) -> some View {
        let rawText = entry.text ?? ""
        let trimmedText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let charCount = trimmedText.count

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HandworkBadge(text: "文本", icon: "text.alignleft", tone: .accent)
                if charCount > 0 {
                    HandworkBadge(text: "\(charCount) 字", tone: .neutral)
                }
                Spacer(minLength: 4)
                entryMetaCaption(entry: entry)
            }

            Text(verbatim: trimmedText.isEmpty ? "（空文本）" : trimmedText)
                .font(.system(size: 14))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(5)
                .lineSpacing(2.5)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                if !trimmedText.isEmpty {
                    clipActionCapsule(
                        title: "存为笔记",
                        icon: "note.text.badge.plus",
                        tone: .neutral
                    ) {
                        _ = viewModel.saveClipTextAsNote(trimmedText)
                    }
                }

                clipActionCapsule(
                    title: "复制",
                    icon: "doc.on.doc",
                    tone: .accent
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.copyClipEntryToSystemPasteboard(entry)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.copyClipEntryToSystemPasteboard(entry)
        }
    }

    /// 卡片长按上下文菜单（复制、存为笔记/打开链接、删除条目）。
    @ViewBuilder
    private func clipContextMenuItems(for entry: SyncClipEntry, semanticKind: ClipSemanticKind) -> some View {
        switch semanticKind {
        case .color(let swatch):
            Button {
                copyRawTextWithFeedback(swatch.hexString, toast: "已复制 \(swatch.hexString)")
            } label: {
                Label("复制 HEX (\(swatch.hexString))", systemImage: "number")
            }
            Button {
                copyRawTextWithFeedback(swatch.rgbString, toast: "已复制 \(swatch.rgbString)")
            } label: {
                Label("复制 \(swatch.rgbString)", systemImage: "eyedropper")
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
                Label("在 Safari 中打开", systemImage: "safari")
            }
            if let text = entry.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    _ = viewModel.saveClipTextAsNote(text)
                } label: {
                    Label("存为 Markdown 笔记", systemImage: "note.text.badge.plus")
                }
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
                Label("全屏缩放查看", systemImage: "arrow.up.left.and.arrow.down.right")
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
                Label("复制文本", systemImage: "doc.on.doc")
            }
            if let text = entry.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    _ = viewModel.saveClipTextAsNote(text)
                } label: {
                    Label("存为 Markdown 笔记", systemImage: "note.text.badge.plus")
                }
            }
        }

        Divider()

        Button(role: .destructive) {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            viewModel.deleteClipEntry(entry)
            viewModel.showToast("已移除该条剪贴板记录")
        } label: {
            Label("删除此条目", systemImage: "trash")
        }
    }

    // ─── 五、常用片段专区（分组胶囊过滤 + 森绿色书签徽章 + 代码块柔和衬底）

    @ViewBuilder
    private var snippetsSectionView: some View {
        if !config.syncSnippets {
            HandworkCard(padding: 16) {
                HandworkEmptyState(
                    symbol: "bookmark.slash",
                    title: "电脑端未开启常用片段同步",
                    detail: "可在 Mac 端 Puar「设置 → 剪贴板 → 手机剪贴板互通」中开启同步常用片段，随时在手机与快捷键盘一键调用。",
                    actionTitle: "刷新同步策略",
                    action: {
                        Task { await viewModel.syncClipboardNow(silent: false) }
                    }
                )
            }
        } else {
            // 顶部横向分组 HandworkFilterPill（全部分组 + 各分组实时计数）
            if !viewModel.clipboardSnapshot.snippetGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        HandworkFilterPill(
                            title: "全部分组",
                            isSelected: selectedGroupId == nil,
                            icon: "square.grid.2x2",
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
                                icon: "folder",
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
                HandworkCard(padding: 16) {
                    let hasFilter = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedGroupId != nil
                    if hasFilter {
                        HandworkEmptyState(
                            symbol: "magnifyingglass",
                            title: "没有匹配的常用片段",
                            detail: "尝试切换分组或清空搜索条件查看全部常用片段。",
                            actionTitle: "重置筛选",
                            action: {
                                searchQuery = ""
                                selectedGroupId = nil
                            }
                        )
                    } else {
                        HandworkEmptyState(
                            symbol: "bookmark",
                            title: "暂无同步的常用片段",
                            detail: "在 Mac 端 Puar 添加常用回复、邮箱签名、代码模板或收货地址后，将自动同步至此。",
                            actionTitle: "立即同步",
                            action: {
                                Task { await viewModel.syncClipboardNow(silent: false) }
                            }
                        )
                    }
                }
            } else {
                ForEach(filteredSnippets) { snip in
                    snippetCard(for: snip)
                }
            }
        }
    }

    private func snippetCard(for snip: SyncSnippet) -> some View {
        let shape = HandworkStyle.shape(10)

        return HandworkCard(padding: 13) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    HandworkBadge(
                        text: snip.groupName.isEmpty ? "常用片段" : snip.groupName,
                        icon: "bookmark.fill",
                        tone: .snippet
                    )

                    Text(verbatim: snip.name)
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 3.5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text("轻点复制")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(HandworkStyle.Clip.snippetInk)
                }

                // 柔和代码块衬底正文预览
                Text(verbatim: snip.text)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(4)
                    .lineSpacing(2.5)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.canvas, in: shape)
                    .overlay {
                        shape.strokeBorder(
                            HandworkStyle.stroke,
                            lineWidth: HandworkStyle.hairline(displayScale)
                        )
                    }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            copyRawTextWithFeedback(snip.text, toast: "已复制常用片段「\(snip.name)」")
        }
        .contextMenu {
            Button {
                copyRawTextWithFeedback(snip.text, toast: "已复制常用片段「\(snip.name)」")
            } label: {
                Label("复制片段内容", systemImage: "doc.on.doc")
            }
            Button {
                _ = viewModel.saveClipTextAsNote("# \(snip.name)\n\n\(snip.text)")
            } label: {
                Label("存为 Markdown 笔记", systemImage: "note.text.badge.plus")
            }
        }
    }

    // ─── 六、共用微组件、媒体解析与搜索过滤辅助

    /// 卡片内统一的来源设备与相对时间微标签。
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

    /// 卡片底部精致胶囊快捷操作按钮。
    private func clipActionCapsule(
        title: String,
        icon: String,
        tone: HandworkTone,
        action: @escaping () -> Void
    ) -> some View {
        let fg = (tone == .neutral) ? HandworkStyle.textPrimary : tone.ink
        let bg = (tone == .neutral) ? HandworkStyle.surfaceElevated : tone.fill

        return Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 10.5)
            .padding(.vertical, 6)
            .background(bg, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        tone == .neutral ? HandworkStyle.stroke : fg.opacity(0.24),
                        lineWidth: HandworkStyle.hairline(displayScale)
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private func copyRawTextWithFeedback(_ text: String, toast: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIPasteboard.general.string = text
        viewModel.showToast(toast)
    }

    /// 检查本地 `ClipboardMedia/<mediaId>` 是否已缓存高清原图/原视频。
    private func localCachedMediaURL(for entry: SyncClipEntry) -> URL? {
        guard let mediaId = entry.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) else {
            return nil
        }
        let candidate = viewModel.sharedStorage.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private func hasCachedOriginalMedia(for entry: SyncClipEntry) -> Bool {
        localCachedMediaURL(for: entry) != nil
    }

    /// 优先从本地 `ClipboardMedia/<mediaId>` 读取高清原图，未缓存时回退显示 `thumbnailBase64` 预览图。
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

    /// 处理点击图片或视频预览：图片立即弹出 `HandworkImageLightboxModal` 并在后台拉取高清原图；视频拉取后弹出原生播放器。
    private func handleTapMediaPreview(entry: SyncClipEntry, isVideo: Bool, fallbackImage: UIImage?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let title = entry.mediaFileName ?? "\(entry.deviceName) · \(isVideo ? "剪贴板视频" : "剪贴板原图")"

        if !isVideo {
            let cachedURL = localCachedMediaURL(for: entry)
            activeLightbox = ClipImageLightboxItem(
                id: entry.id,
                entry: entry,
                title: title,
                fileURL: cachedURL,
                fallbackImage: fallbackImage
            )
            return
        }

        // 视频：优先读取本地已下载视频或从已绑定电脑即时流式拉取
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
                viewModel.showToast("连接电脑后可在线拉取高清原视频")
            } else {
                viewModel.showToast("请先与电脑处于同一局域网以拉取视频文件")
            }
        }
    }

    /// 支持按文字、链接域名、颜色 HEX/RGB 色值、设备名或文件名实时过滤。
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

    /// 将毫秒级时间戳格式化为温润易读的中文相对时间。
    private static func formatRelativeTimestamp(_ millis: Int64) -> String {
        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let deltaSeconds = max(0, (nowMillis - millis) / 1000)
        if deltaSeconds < 45 {
            return "刚刚"
        }
        let minutes = deltaSeconds / 60
        if minutes < 60 {
            return "\(minutes) 分钟前"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) 小时前"
        }
        let days = hours / 24
        if days < 7 {
            return "\(days) 天前"
        }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// ─── Puar 跨端速贴键盘启用三步图文卡片抽屉

/// 「Puar 跨端速贴键盘」三步图文引导抽屉（配底部大尺寸一键打开系统设置主按钮）。
private struct KeyboardSetupGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    private struct GuideStep: Identifiable {
        let id: Int
        let badge: String
        let symbol: String
        let tone: HandworkTone
        let title: String
        let detail: String
    }

    private let steps: [GuideStep] = [
        GuideStep(
            id: 1,
            badge: "第 1 步",
            symbol: "gearshape.2.fill",
            tone: .accent,
            title: "进入系统通用键盘设置",
            detail: "打开 iOS「设置 → 通用 → 键盘 → 键盘」，查看本机已安装的输入法列表。"
        ),
        GuideStep(
            id: 2,
            badge: "第 2 步",
            symbol: "keyboard.badge.ellipsis",
            tone: .link,
            title: "添加新键盘「Puar 跨端速贴」",
            detail: "轻点「添加新键盘…」，在第三方键盘栏点选「Puar」，即可在任意输入框按左下角地球键一键切换。"
        ),
        GuideStep(
            id: 3,
            badge: "第 3 步",
            symbol: "wifi.circle.fill",
            tone: .snippet,
            title: "开启「允许完全访问」直连同步",
            detail: "再次点进列表中的 Puar 键盘并开启「允许完全访问」，即可在键盘内局域网直连 Mac 实时拉取剪贴板、色值与高清截图。"
        )
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // 顶部视觉头牌说明
                        HStack(spacing: 12) {
                            HandworkIconTile(
                                symbol: "keyboard.fill",
                                tone: .accent,
                                size: 46,
                                cornerRadius: 13,
                                symbolSize: 20
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                Text("Puar 跨端速贴键盘")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(HandworkStyle.textPrimary)
                                Text("无需切回主应用，在微信、浏览器、备忘录一键上屏电脑剪贴板与常用片段")
                                    .font(HandworkStyle.caption)
                                    .foregroundStyle(HandworkStyle.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.bottom, 4)

                        // 三步图文卡片
                        ForEach(steps) { step in
                            HandworkCard(padding: 13) {
                                HStack(alignment: .top, spacing: 12) {
                                    HandworkIconTile(
                                        symbol: step.symbol,
                                        tone: step.tone,
                                        size: 40,
                                        cornerRadius: 11,
                                        symbolSize: 17
                                    )

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            HandworkBadge(text: step.badge, tone: step.tone)
                                            Text(verbatim: step.title)
                                                .font(HandworkStyle.cardTitle)
                                                .foregroundStyle(HandworkStyle.textPrimary)
                                        }

                                        Text(verbatim: step.detail)
                                            .font(HandworkStyle.bodyFont)
                                            .foregroundStyle(HandworkStyle.textSecondary)
                                            .lineSpacing(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }

                HandworkDivider()

                // 底部大尺寸「一键打开系统设置」主按钮
                VStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(settingsURL)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Text("一键打开系统设置")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(HandworkStyle.surface)
            }
            .background(HandworkStyle.canvas)
            .navigationTitle("快捷键盘启用指南")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
        }
        .presentationDetents([.fraction(0.76), .large])
        .presentationDragIndicator(.visible)
    }
}

// ─── 剪贴板视频内联播放器抽屉

/// 剪贴板视频条目原生播放与系统分享抽屉。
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
                    ProgressView()
                        .tint(.white)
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
