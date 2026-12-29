import AVKit
import ImageIO
import PuarShared
import SwiftUI
import UIKit

// ─── 一、剪贴板高清原图后台限流拉取与内存缓存中心（彻底根治 24KB 缩略图模糊马赛克）

/// 主线程隔离的剪贴板高清原图降采样缓存与 3 并发局域网静默拉取调度中心。
@MainActor
private final class ClipMediaImageCenter {
    static let shared = ClipMediaImageCenter()

    private let memoryCache = NSCache<NSString, UIImage>()
    private var inFlightDownloads: [String: Task<URL?, Never>] = [:]
    private var activeDownloads: Int = 0
    private let maxConcurrentDownloads: Int = 3
    private var pendingWaiters: [CheckedContinuation<Void, Never>] = []

    private init() {
        memoryCache.countLimit = 120
        memoryCache.totalCostLimit = 64 * 1024 * 1024
    }

    /// 同步读取已缓存的高清降采样原图（保障列表滚动零闪烁）。
    func cachedImage(for mediaId: String) -> UIImage? {
        memoryCache.object(forKey: mediaId as NSString)
    }

    /// 将本地高清原图在后台降采样至最高 1280px 并写入内存缓存。
    func loadDownsampledLocalImage(mediaId: String, fileURL: URL, maxPixelSize: Int = 1280) async -> UIImage? {
        if let hit = cachedImage(for: mediaId) {
            return hit
        }
        guard let cgImage = await Self.downsampleImage(at: fileURL, maxPixelSize: maxPixelSize) else {
            return nil
        }
        let uiImg = UIImage(cgImage: cgImage)
        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
        memoryCache.setObject(uiImg, forKey: mediaId as NSString, cost: cost)
        return uiImg
    }

    /// 若本地尚无原图且已连接电脑，按最多 3 并发限流自动从局域网静默拉取原图并缓存解码。
    func fetchAndDecodeOriginalImage(
        entry: SyncClipEntry,
        viewModel: PuarMobileViewModel,
        maxPixelSize: Int = 1280
    ) async -> UIImage? {
        guard let mediaId = entry.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) else {
            return nil
        }
        if let hit = cachedImage(for: mediaId) {
            return hit
        }

        let localURL = viewModel.sharedStorage.clipboardMediaDirURL
            .appendingPathComponent(mediaId, isDirectory: false)
        if FileManager.default.fileExists(atPath: localURL.path) {
            return await loadDownsampledLocalImage(mediaId: mediaId, fileURL: localURL, maxPixelSize: maxPixelSize)
        }

        // 仅当电脑已在线连接时发起静默局域网原图拉取
        guard case .connected = viewModel.connectionState else {
            return nil
        }

        let downloadedURL = await downloadWithConcurrencyLimit(mediaId: mediaId) {
            await viewModel.resolveOrDownloadClipMediaURL(for: entry)
        }
        guard let validURL = downloadedURL,
              FileManager.default.fileExists(atPath: validURL.path) else {
            return nil
        }
        return await loadDownsampledLocalImage(mediaId: mediaId, fileURL: validURL, maxPixelSize: maxPixelSize)
    }

    private func downloadWithConcurrencyLimit(
        mediaId: String,
        operation: @escaping @MainActor () async -> URL?
    ) async -> URL? {
        if let existing = inFlightDownloads[mediaId] {
            return await existing.value
        }

        let task = Task<URL?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            await self.acquireSlot()
            defer { self.releaseSlot() }
            return await operation()
        }
        inFlightDownloads[mediaId] = task
        let result = await task.value
        inFlightDownloads[mediaId] = nil
        return result
    }

    private func acquireSlot() async {
        if activeDownloads < maxConcurrentDownloads {
            activeDownloads += 1
            return
        }
        await withCheckedContinuation { continuation in
            pendingWaiters.append(continuation)
        }
    }

    private func releaseSlot() {
        if !pendingWaiters.isEmpty {
            let next = pendingWaiters.removeFirst()
            next.resume()
        } else {
            activeDownloads = max(0, activeDownloads - 1)
        }
    }

    nonisolated private static func downsampleImage(at fileURL: URL, maxPixelSize: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
                return nil
            }
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
        }.value
    }
}

/// 剪贴板图片/视频超清原图预览容器（可见时自动限流拉取高清原图并无缝替换模糊缩略图）。
private struct ClipMediaAsyncPreviewView: View {
    let entry: SyncClipEntry
    let isVideo: Bool
    let isDownloadingVideo: Bool
    @Bindable var viewModel: PuarMobileViewModel
    let onTap: (UIImage?) -> Void

    @State private var highResImage: UIImage?
    @State private var isFetchingOriginal: Bool = false

    private var fallbackThumbImage: UIImage? {
        guard let base64 = entry.thumbnailBase64,
              let data = Data(base64Encoded: base64) else {
            return nil
        }
        return UIImage(data: data)
    }

    private var cachedHighRes: UIImage? {
        guard !isVideo, let mediaId = entry.mediaId else { return nil }
        return ClipMediaImageCenter.shared.cachedImage(for: mediaId)
    }

    private var displayImage: UIImage? {
        highResImage ?? cachedHighRes ?? fallbackThumbImage
    }

    var body: some View {
        Button {
            onTap(displayImage)
        } label: {
            ZStack {
                if let uiImg = displayImage {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 184)
                        .clipped()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: isVideo ? "film" : "photo")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(HandworkStyle.textTertiary)
                        Text(verbatim: isVideo ? "轻点播放视频" : "轻点查看高清原图")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 124)
                    .background(HandworkStyle.pillTrack)
                }

                if isDownloadingVideo {
                    Circle()
                        .fill(.black.opacity(0.50))
                        .frame(width: 44, height: 44)
                        .overlay { ProgressView().tint(.white) }
                } else if isVideo {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 44, height: 44)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 1.5)
                        }
                        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                }

                if isFetchingOriginal && !isVideo {
                    VStack {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.white)
                                .padding(6)
                                .background(.black.opacity(0.38), in: Circle())
                                .padding(8)
                        }
                        Spacer()
                    }
                }
            }
            .clipShape(HandworkStyle.shape(14))
        }
        .buttonStyle(.plain)
        .task(id: "\(entry.id)_\(entry.mediaId ?? "")_\(viewModel.connectionState.isConnectedFlag)") {
            guard !isVideo else { return }
            if let cached = cachedHighRes {
                highResImage = cached
                return
            }
            isFetchingOriginal = true
            let loaded = await ClipMediaImageCenter.shared.fetchAndDecodeOriginalImage(
                entry: entry,
                viewModel: viewModel,
                maxPixelSize: 1280
            )
            isFetchingOriginal = false
            if let loaded {
                withAnimation(.easeOut(duration: 0.18)) {
                    highResImage = loaded
                }
            }
        }
    }
}

private extension PuarConnectionState {
    var isConnectedFlag: Bool {
        if case .connected = self { return true }
        return false
    }
}

// ─── 二、跨端剪贴板与常用片段工作台（20pt 无框纯白大圆角浮卡 + 单击即用）

/// Puar iOS 剪贴板主工作台：极简顶栏 + 无框浮选分段与胶囊搜索 + 单击即复制的高清语义卡片流。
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
    var onOpenTransfer: () -> Void = {}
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
                PuarTabTopBar(
                    title: "剪贴板",
                    connectionState: viewModel.connectionState,
                    transferPendingCount: viewModel.outboxItems.count,
                    hasActiveTransfer: viewModel.transferJobs.contains { $0.status == .running || $0.status == .queued },
                    onOpenTransfer: onOpenTransfer,
                    onOpenSettings: onOpenSettings
                ) {
                    PuarToolbarIconButton(
                        systemImage: "arrow.up.doc",
                        accessibilityLabel: "一键投送当前系统剪贴板到电脑"
                    ) {
                        viewModel.pushCurrentSystemPasteboard()
                    }
                }

                VStack(spacing: 10) {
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
                .padding(.bottom, 12)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        PuarIncomingTransferStrip(
                            pendingCount: viewModel.outboxItems.count,
                            activeJobCount: viewModel.transferJobs.filter { $0.status == .running || $0.status == .queued }.count,
                            onTap: onOpenTransfer
                        )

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

    // ─── 条件性轻提示与底部键盘提示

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
                .shadow(color: HandworkStyle.shadowColor(for: scheme), radius: 7, y: 2)
        }
        .overlay {
            if scheme == .dark {
                shape.strokeBorder(Color.white.opacity(0.05), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
    }

    // ─── 主内容流分发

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
            .padding(.top, 36)
        } else {
            ForEach(items) { entry in
                semanticClipCard(for: entry)
            }
        }
    }

    // ─── 5 类高辨识度 20pt 无框浮卡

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

    /// 2. 链接：无框淡靛蓝域名胶囊 + URL + 单击即复制。
    private func linkClipCardContent(
        entry: SyncClipEntry,
        url: URL,
        domain: String,
        semanticKind: ClipSemanticKind
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .bold))
                    Text(verbatim: domain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(HandworkStyle.Clip.linkInk)
                .padding(.horizontal, 8.5)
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
                .lineSpacing(2.5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.copyClipEntryToSystemPasteboard(entry)
        }
    }

    /// 3. 图片与视频：彻底去掉多余暖黄「图片」药丸，直接清爽展示超清原图 + 底部极简元信息与一键复制图标。
    private func mediaClipCardContent(
        entry: SyncClipEntry,
        isVideo: Bool,
        semanticKind: ClipSemanticKind
    ) -> some View {
        let sizeText = (entry.mediaSize ?? 0) > 0 ? PuarFormatters.formatBytes(entry.mediaSize ?? 0) : nil

        return VStack(alignment: .leading, spacing: 10) {
            ClipMediaAsyncPreviewView(
                entry: entry,
                isVideo: isVideo,
                isDownloadingVideo: downloadingMediaEntryId == entry.id,
                viewModel: viewModel
            ) { currentPreview in
                handleTapMediaPreview(entry: entry, isVideo: isVideo, fallbackImage: currentPreview)
            }

            HStack(spacing: 6) {
                entryMetaCaption(entry: entry)

                if let sizeText {
                    Text("· \(sizeText)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textTertiary)
                }

                Spacer(minLength: 4)

                if !isVideo {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.copyClipEntryToSystemPasteboard(entry)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 30, height: 30)
                            .background(HandworkStyle.softAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("一键复制原图")
                }

                cardMoreMenuButton(entry: entry, semanticKind: semanticKind)
            }
        }
    }

    /// 4. 文本与代码：智能识别代码呈现无框微灰等宽圆角视窗，单击即复制。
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
                    .background(HandworkStyle.pillTrack, in: Capsule())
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
                let fallback = entry.mediaId.flatMap { ClipMediaImageCenter.shared.cachedImage(for: $0) }
                handleTapMediaPreview(entry: entry, isVideo: false, fallbackImage: fallback)
            } label: {
                Label("全屏查看原图", systemImage: "arrow.up.left.and.arrow.down.right")
            }
        case .video:
            Button {
                handleTapMediaPreview(entry: entry, isVideo: true, fallbackImage: nil)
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

    // ─── 常用片段专区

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
            .padding(.top, 36)
        } else {
            if !viewModel.clipboardSnapshot.snippetGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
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
                    .padding(.vertical, 2)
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
                .padding(.top, 36)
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

    // ─── 共用辅助工具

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

    private func handleTapMediaPreview(entry: SyncClipEntry, isVideo: Bool, fallbackImage: UIImage?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let title = "\(entry.deviceName) · \(isVideo ? "剪贴板视频" : "剪贴板原图")"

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

// ─── 三、剪贴板视频内联播放器抽屉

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
