import AVFoundation
import AVKit
import ImageIO
import PhotosUI
import PuarShared
import SwiftUI
import UIKit

// ─── 一、笔记排序模式与时间智能格式化器

/// 知识笔记列表的排序维度。
private enum NoteSortMode: String, CaseIterable, Identifiable, Sendable {
    case recentUpdated
    case byTitle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recentUpdated: "最近修改"
        case .byTitle: "按标题"
        }
    }

    var symbol: String {
        switch self {
        case .recentUpdated: "clock"
        case .byTitle: "textformat.abc"
        }
    }
}

/// 笔记工作台模式（沉浸式杂志阅读态 / 纯净纸张编辑态）。
private enum NoteCanvasMode: String, Hashable, Sendable {
    case read
    case edit
}

/// 笔记时间戳的智能相对时间与完整日期格式化工具。
private enum NoteTimeFormatter {
    /// 生成温润自然的智能相对时间文案。
    static func relativeText(from millis: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 45 {
            return "刚刚"
        }
        if elapsed < 3600 {
            let mins = max(1, Int(elapsed / 60))
            return "\(mins) 分钟前"
        }

        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let hours = Int(elapsed / 3600)
            if hours < 6 {
                return "\(max(1, hours)) 小时前"
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "今天 HH:mm"
            return formatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "昨天 HH:mm"
            return formatter.string(from: date)
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm"
            return formatter.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 生成阅读页与编辑页副信息栏使用的细腻时间文案。
    static func detailedText(from millis: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let calendar = Calendar.current
        let formatter = DateFormatter()
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            formatter.dateFormat = "MM月dd日 HH:mm"
        } else {
            formatter.dateFormat = "yyyy年MM月dd日 HH:mm"
        }
        return formatter.string(from: date)
    }
}

// ─── 二、本地图床异步图片下采样与视频首帧内存缓存中心

/// 主线程隔离的图床缩略图与视频首帧缓存中心（后台提取位图，主线程读写内存缓存，严格满足并发安全）。
@MainActor
private final class NoteMediaThumbnailCenter {
    static let shared = NoteMediaThumbnailCenter()

    private let memoryCache = NSCache<NSString, UIImage>()

    private init() {
        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 56 * 1024 * 1024
    }

    /// 生成唯一内存缓存键。
    func makeCacheKey(fileURL: URL, isVideo: Bool, maxPixelSize: Int) -> String {
        "\(fileURL.lastPathComponent)_\(maxPixelSize)_\(isVideo ? "视频" : "图片")"
    }

    /// 同步查询内存缓存，命中时实现列表滚动零闪烁。
    func cachedImage(forKey key: String) -> UIImage? {
        memoryCache.object(forKey: key as NSString)
    }

    /// 异步加载本地图片下采样缩略图或本地视频首帧缩略图，并写入内存缓存。
    func loadThumbnail(fileURL: URL, isVideo: Bool, maxPixelSize: CGFloat) async -> UIImage? {
        let clampedPixels = max(64, Int(ceil(maxPixelSize)))
        let key = makeCacheKey(fileURL: fileURL, isVideo: isVideo, maxPixelSize: clampedPixels)
        if let hit = cachedImage(forKey: key) {
            return hit
        }

        let cgImage: CGImage?
        if isVideo {
            cgImage = await Self.extractVideoFirstFrame(at: fileURL, maxPixelSize: CGFloat(clampedPixels))
        } else {
            cgImage = await Self.downsampleImage(at: fileURL, maxPixelSize: clampedPixels)
        }

        guard let cgImage else { return nil }
        let image = UIImage(cgImage: cgImage)
        let cost = cgImage.bytesPerRow * cgImage.height
        memoryCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
        return image
    }

    /// 在后台并发域异步提取本地视频首帧位图。
    nonisolated private static func extractVideoFirstFrame(
        at fileURL: URL,
        maxPixelSize: CGFloat
    ) async -> CGImage? {
        let asset = AVURLAsset(url: fileURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1.0, preferredTimescale: 600)

        if let (firstFrame, _) = try? await generator.image(at: .zero) {
            return firstFrame
        }
        let fallbackTime = CMTime(seconds: 0.15, preferredTimescale: 600)
        if let (fallbackFrame, _) = try? await generator.image(at: fallbackTime) {
            return fallbackFrame
        }
        return nil
    }

    /// 在后台并发域使用图像输入输出框架按目标像素尺寸直接下采样解码本地原图，自动校正拍摄旋转方向。
    nonisolated private static func downsampleImage(
        at fileURL: URL,
        maxPixelSize: Int
    ) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
                return nil
            }
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        }.value
    }
}

/// 图床方形圆角封面缩略图组件（支持本地图片下采样、本地视频首帧叠加毛玻璃播放角标、云端待同步占位块）。
private struct NoteMediaSquareThumbnailView: View {
    let fileName: String
    let isVideo: Bool
    let notesVault: NotesVaultStorage
    var side: CGFloat = 68
    var cornerRadius: CGFloat = 11

    @State private var loadedImage: UIImage?
    @State private var loadFinished: Bool = false
    @Environment(\.displayScale) private var scale

    private var localFileURL: URL? {
        guard notesVault.hasMediaFile(fileName) else { return nil }
        return notesVault.resolveMediaFileURL(fileName)
    }

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let hairline = HandworkStyle.hairline(scale)
        let targetPixels = Int(ceil(side * max(2.0, scale) * 1.35))

        ZStack {
            if let fileURL = localFileURL {
                let cacheKey = NoteMediaThumbnailCenter.shared.makeCacheKey(
                    fileURL: fileURL,
                    isVideo: isVideo,
                    maxPixelSize: targetPixels
                )
                let resolved = loadedImage ?? NoteMediaThumbnailCenter.shared.cachedImage(forKey: cacheKey)

                if let uiImage = resolved {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipped()
                } else {
                    ZStack {
                        HandworkStyle.softFill
                        if loadFinished {
                            Image(systemName: isVideo ? "film" : "photo")
                                .font(.system(size: side * 0.28, weight: .medium))
                                .foregroundStyle(HandworkStyle.textTertiary)
                        } else {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }

                if isVideo {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.26)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: side * 0.40, height: side * 0.40)
                        Circle()
                            .strokeBorder(.white.opacity(0.42), lineWidth: hairline)
                            .frame(width: side * 0.40, height: side * 0.40)
                        Image(systemName: "play.fill")
                            .font(.system(size: side * 0.16, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    }
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                }
            } else {
                // 媒体尚未同步到本地时的云端占位微缩图块
                VStack(spacing: 3) {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: side >= 64 ? 17 : 14, weight: .medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                    Text("待同步")
                        .font(.system(size: side >= 64 ? 9.5 : 8.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .frame(width: side, height: side)
                .background(HandworkStyle.softFill)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                .allowsHitTesting(false)
        }
        .task(id: "\(fileName)_\(localFileURL != nil)") {
            loadFinished = false
            guard let fileURL = localFileURL else {
                loadedImage = nil
                loadFinished = true
                return
            }
            let image = await NoteMediaThumbnailCenter.shared.loadThumbnail(
                fileURL: fileURL,
                isVideo: isVideo,
                maxPixelSize: CGFloat(targetPixels)
            )
            loadedImage = image
            loadFinished = true
        }
    }
}

// ─── 三、知识笔记主列表工作台

/// 跨端知识笔记与本地目录图床主工作台（图文卡片列表 + 全屏无框沉浸式创作与阅读画布）。
struct NotesTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared

    @State private var searchQuery: String = ""
    @State private var selectedTag: String? = nil
    @State private var sortMode: NoteSortMode = .recentUpdated
    @State private var activeNoteId: String? = nil
    @State private var newlyCreatedNoteId: String? = nil
    @State private var syncSpinAngle: Double = 0

    @Environment(\.displayScale) private var scale

    /// 按置顶优先与当前选定排序规则整理的全部有效笔记。
    private var allNotes: [SyncDeskRecord] {
        viewModel.activeDeskRecords
            .filter { $0.kind == SyncDeskRecord.kindNote }
            .sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned {
                    return lhs.pinned && !rhs.pinned
                }
                switch sortMode {
                case .recentUpdated:
                    if lhs.updated != rhs.updated {
                        return lhs.updated > rhs.updated
                    }
                    return lhs.id > rhs.id
                case .byTitle:
                    let cmp = lhs.title.localizedStandardCompare(rhs.title)
                    if cmp != .orderedSame {
                        return cmp == .orderedAscending
                    }
                    return lhs.updated > rhs.updated
                }
            }
    }

    /// 统计每个标签对应的笔记篇数，并按篇数降序、名称升序排列。
    private var sortedTagCounts: [(tag: String, count: Int)] {
        var counter: [String: Int] = [:]
        for note in allNotes {
            let uniqueTags = Set(note.tags)
            for tag in uniqueTags where !tag.isEmpty {
                counter[tag, default: 0] += 1
            }
        }
        return counter
            .map { (tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag.localizedStandardCompare(rhs.tag) == .orderedAscending
            }
    }

    /// 去重统计当前知识库引用的图床媒体总数。
    private var totalMediaCount: Int {
        var mediaNames = Set<String>()
        for note in allNotes {
            let refs = note.mediaRefs.isEmpty ? MarkdownMediaParser.extractMediaRefs(from: note.body) : note.mediaRefs
            for ref in refs where !ref.fileName.isEmpty {
                mediaNames.insert(ref.fileName)
            }
        }
        return mediaNames.count
    }

    /// 综合当前标签筛选与关键词全文检索后的笔记集合。
    private var filteredNotes: [SyncDeskRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allNotes.filter { note in
            let matchesTag: Bool
            if let activeTag = selectedTag {
                matchesTag = note.tags.contains(activeTag)
            } else {
                matchesTag = true
            }
            guard matchesTag else { return false }

            guard !query.isEmpty else { return true }
            let cleanTagQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
            return note.title.lowercased().contains(query)
                || note.body.lowercased().contains(query)
                || (!cleanTagQuery.isEmpty && note.tags.contains(where: { $0.lowercased().contains(cleanTagQuery) }))
        }
    }

    var body: some View {
        let _ = themeManager.accentRGB

        Group {
            if let noteId = activeNoteId,
               let activeNote = allNotes.first(where: { $0.id == noteId }) {
                NoteImmersionWorkspaceView(
                    note: activeNote,
                    startInEditMode: newlyCreatedNoteId == activeNote.id
                        || activeNote.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    isFreshUntitled: newlyCreatedNoteId == activeNote.id,
                    viewModel: viewModel,
                    onBack: {
                        newlyCreatedNoteId = nil
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            activeNoteId = nil
                        }
                    }
                )
                .id(activeNote.id)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else {
                noteListSurface
            }
        }
        .onChange(of: viewModel.jumpToNoteId) { _, targetId in
            if let targetId {
                newlyCreatedNoteId = nil
                activeNoteId = targetId
                viewModel.jumpToNoteId = nil
            }
        }
        .onAppear {
            if let targetId = viewModel.jumpToNoteId {
                newlyCreatedNoteId = nil
                activeNoteId = targetId
                viewModel.jumpToNoteId = nil
            }
        }
        .onChange(of: allNotes.map(\.tags)) { _, _ in
            if let current = selectedTag, !allNotes.contains(where: { $0.tags.contains(current) }) {
                selectedTag = nil
            }
        }
    }

    // ─── 列表态主画布

    private var noteListSurface: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    topHeaderControlBar

                    HandworkSearchField(
                        placeholder: "搜索标题、正文或 #标签…",
                        text: $searchQuery
                    )

                    if !allNotes.isEmpty {
                        tagFilterPillStrip
                    }

                    if filteredNotes.isEmpty {
                        emptyNotesCard
                            .padding(.top, 8)
                    } else {
                        LazyVStack(spacing: 10.5) {
                            ForEach(filteredNotes) { note in
                                noteSummaryCard(for: note)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 92)
            }

            floatingCreateNoteButton
                .padding(.trailing, 20)
                .padding(.bottom, 20)
        }
        .background(HandworkStyle.canvas)
    }

    /// 顶部控制栏（知识笔记标题与篇数/图床媒体微统计 + 排序切换胶囊 + 带旋转状态的双向同步按钮）。
    private var topHeaderControlBar: some View {
        let hairline = HandworkStyle.hairline(scale)
        let pinnedCount = allNotes.filter(\.pinned).count
        let statsSubtitle: String = {
            var parts = ["\(allNotes.count) 篇笔记"]
            if pinnedCount > 0 {
                parts.append("\(pinnedCount) 置顶")
            }
            parts.append("\(totalMediaCount) 项图床媒体")
            return parts.joined(separator: " · ")
        }()

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text("知识笔记")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(statsSubtitle)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }

            Spacer(minLength: 4)

            // 排序切换胶囊菜单
            Menu {
                ForEach(NoteSortMode.allCases) { option in
                    Button {
                        guard sortMode != option else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            sortMode = option
                        }
                    } label: {
                        Label(
                            option.label,
                            systemImage: sortMode == option ? "checkmark" : option.symbol
                        )
                    }
                }
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textSecondary)
                    Text(sortMode.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                }
                .padding(.horizontal, 10.5)
                .padding(.vertical, 7)
                .background(HandworkStyle.surface, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                }
            }
            .accessibilityLabel("切换笔记排序方式，当前为\(sortMode.label)")

            // 带旋转动画状态的双向同步胶囊按钮
            Button {
                guard !viewModel.isSyncingNotes else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task {
                    await viewModel.syncNotesNow(silent: false)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .semibold))
                        .rotationEffect(.degrees(syncSpinAngle))
                    Text(viewModel.isSyncingNotes ? "同步中" : "同步")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(HandworkStyle.inkAccent)
                .padding(.horizontal, 11.5)
                .padding(.vertical, 7)
                .background(HandworkStyle.softAccent, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.accent.opacity(0.35), lineWidth: hairline)
                }
            }
            .buttonStyle(.plain)
            .onAppear {
                if viewModel.isSyncingNotes {
                    syncSpinAngle = 0
                    withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                        syncSpinAngle = 360
                    }
                }
            }
            .onChange(of: viewModel.isSyncingNotes) { _, syncing in
                if syncing {
                    syncSpinAngle = 0
                    withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                        syncSpinAngle = 360
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.25)) {
                        syncSpinAngle = 0
                    }
                }
            }
            .accessibilityLabel("双向同步笔记与本地图床")
        }
    }

    /// 横向灵动标签胶囊过滤器栏（含每个标签下的笔记计数角标）。
    private var tagFilterPillStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                HandworkFilterPill(
                    title: "全部",
                    isSelected: selectedTag == nil,
                    icon: "square.grid.2x2",
                    count: allNotes.count
                ) {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        selectedTag = nil
                    }
                }

                ForEach(sortedTagCounts, id: \.tag) { item in
                    HandworkFilterPill(
                        title: "#\(item.tag)",
                        isSelected: selectedTag == item.tag,
                        count: item.count
                    ) {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            selectedTag = (selectedTag == item.tag) ? nil : item.tag
                        }
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    /// 单张高颜值图文笔记摘要卡。
    private func noteSummaryCard(for note: SyncDeskRecord) -> some View {
        let excerpt = MarkdownMediaParser.plainTextExcerpt(from: note.body, maxLength: 110)
        let cover = MarkdownMediaParser.firstMediaCover(of: note)
        let refs = note.mediaRefs.isEmpty ? MarkdownMediaParser.extractMediaRefs(from: note.body) : note.mediaRefs
        let hasVideoRef = refs.contains {
            $0.mimeType.lowercased().hasPrefix("video/")
                || MarkdownMediaParser.isVideoReference(altText: "", fileName: $0.fileName)
        }

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            newlyCreatedNoteId = nil
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                activeNoteId = note.id
            }
        } label: {
            HandworkCard(
                padding: 14,
                stroke: note.pinned ? HandworkStyle.accent.opacity(0.30) : HandworkStyle.stroke
            ) {
                HStack(alignment: .center, spacing: 12) {
                    // 左侧主信息列
                    VStack(alignment: .leading, spacing: 6) {
                        // 标题行：置顶松绿图钉图标徽章与十六号粗体标题
                        HStack(spacing: 6) {
                            if note.pinned {
                                ZStack {
                                    HandworkStyle.shape(6)
                                        .fill(HandworkStyle.softAccent)
                                        .frame(width: 20, height: 20)
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                        .rotationEffect(.degrees(35))
                                }
                                .accessibilityLabel("已置顶")
                            }

                            Text(verbatim: note.title)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)
                        }

                        // 纯净无噪点摘要（彻底剥离原始符号与图床路径）
                        if !excerpt.isEmpty {
                            Text(verbatim: excerpt)
                                .font(.system(size: 13.5))
                                .foregroundStyle(HandworkStyle.textSecondary)
                                .lineSpacing(2.5)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        } else if !refs.isEmpty {
                            Text("包含 \(refs.count) 项本地图床\(hasVideoRef ? "音视频与影像" : "高清图片")")
                                .font(.system(size: 13))
                                .foregroundStyle(HandworkStyle.textTertiary)
                                .lineLimit(1)
                        } else {
                            Text("空白笔记 · 轻点开启沉浸式书写")
                                .font(.system(size: 13))
                                .foregroundStyle(HandworkStyle.textTertiary)
                                .lineLimit(1)
                        }

                        // 底部元数据行：智能相对时间 + 图床媒体计数徽章 + 前 3 个松绿标签微胶囊
                        HStack(spacing: 6) {
                            Text(NoteTimeFormatter.relativeText(from: note.updated))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(HandworkStyle.textTertiary)

                            if !refs.isEmpty {
                                HandworkBadge(
                                    text: "\(refs.count)",
                                    icon: hasVideoRef ? "video.fill" : "camera.fill",
                                    tone: .media
                                )
                            }

                            ForEach(Array(note.tags.prefix(3)), id: \.self) { tag in
                                HandworkBadge(text: "#\(tag)", tone: .accent)
                            }

                            if note.tags.count > 3 {
                                Text("+\(note.tags.count - 3)")
                                    .font(HandworkStyle.micro)
                                    .foregroundStyle(HandworkStyle.textTertiary)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // 右侧六十八点方形圆角高清图床封面缩略图
                    if let cover {
                        NoteMediaSquareThumbnailView(
                            fileName: cover.fileName,
                            isVideo: cover.isVideo,
                            notesVault: viewModel.notesVault,
                            side: 68,
                            cornerRadius: 11
                        )
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                toggleNotePinned(note)
            } label: {
                Label(
                    note.pinned ? "取消置顶" : "置顶笔记",
                    systemImage: note.pinned ? "pin.slash" : "pin.fill"
                )
            }

            Button {
                let fullMarkdown = "# \(note.title)\n\n\(note.body)"
                UIPasteboard.general.string = fullMarkdown
                viewModel.showToast("已复制笔记全文")
            } label: {
                Label("复制全文（含格式）", systemImage: "doc.on.doc")
            }

            Divider()

            Button(role: .destructive) {
                viewModel.softDeleteDeskRecord(id: note.id)
            } label: {
                Label("删除笔记", systemImage: "trash")
            }
        }
    }

    /// 空状态精美引导卡。
    private var emptyNotesCard: some View {
        HandworkCard(padding: 18) {
            if allNotes.isEmpty {
                HandworkEmptyState(
                    symbol: "doc.richtext",
                    title: "开启跨端图文知识库",
                    detail: "支持无框沉浸式写作、可勾选任务清单，以及系统相册原图与高清视频本地图床双向同步。",
                    actionTitle: "新建首篇图文笔记"
                ) {
                    createAndOpenFreshNote()
                }
            } else {
                HandworkEmptyState(
                    symbol: "magnifyingglass",
                    title: "未找到匹配的笔记",
                    detail: "换一个搜索关键词试试，或重置当前的 #标签 过滤条件。",
                    actionTitle: "重置筛选条件"
                ) {
                    searchQuery = ""
                    selectedTag = nil
                }
            }
        }
    }

    /// 右下角高质感悬浮新建创作按钮。
    private var floatingCreateNoteButton: some View {
        Button {
            createAndOpenFreshNote()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15.5, weight: .bold))
                Text("新笔记")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(HandworkStyle.onAccent)
            .padding(.horizontal, 17)
            .frame(height: 48)
            .background(
                LinearGradient(
                    colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(.white.opacity(0.22), lineWidth: HandworkStyle.hairline(scale))
            }
            .shadow(color: HandworkStyle.accent.opacity(0.32), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建图文笔记")
    }

    /// 创建一篇新笔记并直接进入无框沉浸编辑态。
    private func createAndOpenFreshNote() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let fresh = viewModel.createStandaloneNote(
            title: "无标题笔记",
            body: "",
            tags: selectedTag.map { [$0] } ?? []
        )
        newlyCreatedNoteId = fresh.id
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            activeNoteId = fresh.id
        }
    }

    /// 切换指定笔记的置顶状态。
    private func toggleNotePinned(_ note: SyncDeskRecord) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        var copy = note
        copy.pinned.toggle()
        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
        viewModel.saveDeskRecord(copy)
    }
}

// ─── 四、全屏无框沉浸式笔记创作与阅读画布

/// 带任务复选框精确序号的结构化渲染块。
private struct IndexedMarkdownBlock: Identifiable {
    let id: Int
    let block: MarkdownBlock
    let taskIndex: Int?
}

/// 全屏灯箱图片预览目标。
private struct NoteLightboxItem: Identifiable {
    var id: String { fileURL.path }
    let title: String
    let fileURL: URL
}

/// 编辑态胶片条点击视频缩略图时的快速预览目标。
private struct NoteVideoSheetItem: Identifiable {
    var id: String { fileURL.path }
    let fileName: String
    let fileURL: URL
}

/// 全屏无框沉浸式笔记创作与杂志级富文本阅读画布（彻底抛弃传统三段式输入框堆叠）。
private struct NoteImmersionWorkspaceView: View {
    let note: SyncDeskRecord
    let startInEditMode: Bool
    let isFreshUntitled: Bool
    @Bindable var viewModel: PuarMobileViewModel
    let onBack: () -> Void

    @State private var canvasMode: NoteCanvasMode = .read
    @State private var title: String = ""
    @State private var bodyText: String = ""
    @State private var tags: [String] = []
    @State private var isPinned: Bool = false
    @State private var lastSavedFingerprint: String = ""
    @State private var displayUpdatedMillis: Int64 = 0

    // 内联添加标签胶囊状态
    @State private var isAddingTag: Bool = false
    @State private var newTagText: String = ""

    // 相册与相机媒体采集状态
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var selectedVideoItem: PhotosPickerItem? = nil
    @State private var isImportingMedia: Bool = false
    @State private var showCameraCapture: Bool = false
    @State private var cameraCaptureVideo: Bool = false

    // 全屏图片双指缩放灯箱与视频快速预览
    @State private var lightboxItem: NoteLightboxItem? = nil
    @State private var videoPreviewItem: NoteVideoSheetItem? = nil

    // 代码块复制微反馈与自动防抖保存任务
    @State private var copiedCodeBlockIndex: Int? = nil
    @State private var autoSaveTask: Task<Void, Never>? = nil

    @FocusState private var isTitleFocused: Bool
    @FocusState private var isBodyFocused: Bool
    @FocusState private var isNewTagFocused: Bool

    @Namespace private var modeSwitchNamespace
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var scenePhase

    /// 去除图床路径干扰后的实时可读字数。
    private var readableCharCount: Int {
        MarkdownMediaParser.readableCharacterCount(of: bodyText)
    }

    /// 当前正文中引用的所有有效本地图床媒体。
    private var currentMediaRefs: [SyncMediaRef] {
        MarkdownMediaParser.extractMediaRefs(
            from: bodyText,
            mediaDirURL: viewModel.notesVault.mediaDirURL
        )
    }

    /// 用于阅读态和导出的智能解析标题（若标题留空，自动提取正文首句或回退为无标题笔记）。
    private var resolvedTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        let firstSentence = MarkdownMediaParser.plainTextExcerpt(from: bodyText, maxLength: 26)
            .replacingOccurrences(of: "…", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return firstSentence.isEmpty ? "无标题笔记" : firstSentence
    }

    /// 当前笔记对应的本地标准笔记文件路径（供更多菜单原生分享导出）。
    private var markdownFileExportURL: URL {
        let safeId = PuarFormatters.sanitizeFileName(note.id, fallbackPrefix: "note")
        return viewModel.notesVault.notesDirURL.appendingPathComponent("\(safeId).md", isDirectory: false)
    }

    /// 综合正文中行内井号标签与胶囊标签的完整阅读态标签流。
    private var combinedDisplayTags: [String] {
        MarkdownMediaParser.extractInlineTags(from: bodyText, existingTags: tags)
    }

    /// 预计算好每个任务清单项精确序号的结构化渲染块数组。
    private var indexedBlocks: [IndexedMarkdownBlock] {
        let parsed = MarkdownMediaParser.parseBlocks(bodyText)
        var cursor = 0
        var result: [IndexedMarkdownBlock] = []
        result.reserveCapacity(parsed.count)
        for (idx, block) in parsed.enumerated() {
            if case .taskItem = block {
                result.append(IndexedMarkdownBlock(id: idx, block: block, taskIndex: cursor))
                cursor += 1
            } else {
                result.append(IndexedMarkdownBlock(id: idx, block: block, taskIndex: nil))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            topMinimalNavigationBar
            HandworkDivider()

            if canvasMode == .edit {
                framelessPaperEditorCanvas
            } else {
                magazineReaderCanvas
            }
        }
        .background(HandworkStyle.surface)
        .onAppear {
            bootstrapFromRecord()
        }
        .onDisappear {
            autoSaveTask?.cancel()
            persistChangesIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                autoSaveTask?.cancel()
                persistChangesIfNeeded()
            }
        }
        .onChange(of: title) { _, _ in scheduleDebouncedAutoSave() }
        .onChange(of: bodyText) { _, _ in scheduleDebouncedAutoSave() }
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            selectedPhotoItems = []
            Task {
                await importPickedPhotos(picked)
            }
        }
        .onChange(of: selectedVideoItem) { _, item in
            guard let item else { return }
            selectedVideoItem = nil
            Task {
                await importPickedVideo(item)
            }
        }
        .sheet(isPresented: $showCameraCapture) {
            CameraMediaPickerRepresentable(captureVideo: cameraCaptureVideo) { result in
                showCameraCapture = false
                handleCameraCaptureResult(result)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $videoPreviewItem) { item in
            NoteQuickVideoPreviewSheet(fileName: item.fileName, fileURL: item.fileURL)
        }
        .fullScreenCover(item: $lightboxItem) { item in
            HandworkImageLightboxModal(
                title: item.title,
                fileURL: item.fileURL,
                onClose: { lightboxItem = nil }
            )
        }
    }

    // ─── 顶部极简导航栏

    private var topMinimalNavigationBar: some View {
        let hairline = HandworkStyle.hairline(scale)
        let mediaCount = currentMediaRefs.count
        let statsText = mediaCount > 0
            ? "\(readableCharCount) 字 · \(mediaCount) 媒体"
            : "\(readableCharCount) 字"

        return HStack(spacing: 8) {
            // 左侧返回按钮（自动保存当前修改并触发后台增量同步）
            Button {
                isTitleFocused = false
                isBodyFocused = false
                isNewTagFocused = false
                autoSaveTask?.cancel()
                persistChangesIfNeeded()
                onBack()
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                    Text("返回")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(HandworkStyle.inkAccent)
                .padding(.vertical, 6)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 中间实时字数统计与图床媒体计数微胶囊
            Text(statsText)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(HandworkStyle.textSecondary)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 3.5)
                .background(HandworkStyle.softFill, in: Capsule())
                .lineLimit(1)

            Spacer(minLength: 4)

            // 右侧置顶图钉切换按钮
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                isPinned.toggle()
                persistChangesIfNeeded(force: true)
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isPinned ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .frame(width: 31, height: 31)
                    .background(
                        isPinned ? HandworkStyle.softAccent : HandworkStyle.canvas,
                        in: Circle()
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(
                                isPinned ? HandworkStyle.accent.opacity(0.35) : HandworkStyle.stroke,
                                lineWidth: hairline
                            )
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPinned ? "取消置顶此笔记" : "置顶此笔记")

            // 紧凑精致的 阅读 / 编辑 胶囊切换器
            compactModeSwitchPill

            // 更多菜单（复制全文、导出标准笔记文件、删除笔记）
            Menu {
                Button {
                    persistChangesIfNeeded()
                    let fullMarkdown = "# \(resolvedTitle)\n\n\(bodyText)"
                    UIPasteboard.general.string = fullMarkdown
                    viewModel.showToast("已复制全文内容")
                } label: {
                    Label("复制全文（含格式）", systemImage: "doc.on.doc")
                }

                if FileManager.default.fileExists(atPath: markdownFileExportURL.path) {
                    ShareLink(
                        item: markdownFileExportURL,
                        preview: SharePreview("\(resolvedTitle).md", image: Image(systemName: "doc.richtext"))
                    ) {
                        Label("导出 .md 文件", systemImage: "square.and.arrow.up")
                    }
                }

                Button {
                    persistChangesIfNeeded()
                    Task {
                        await viewModel.syncNotesNow(silent: false)
                    }
                } label: {
                    Label("立即同步图床", systemImage: "arrow.triangle.2.circlepath")
                }

                Divider()

                Button(role: .destructive) {
                    autoSaveTask?.cancel()
                    viewModel.softDeleteDeskRecord(id: note.id)
                    onBack()
                } label: {
                    Label("删除此笔记", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .frame(width: 31, height: 31)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多笔记操作")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(HandworkStyle.surface)
    }

    /// 紧凑高定「阅读 / 编辑」双态滑动胶囊切换器。
    private var compactModeSwitchPill: some View {
        let hairline = HandworkStyle.hairline(scale)
        let modes: [(mode: NoteCanvasMode, title: String, icon: String)] = [
            (.read, "阅读", "book"),
            (.edit, "编辑", "pencil.line")
        ]

        return HStack(spacing: 2) {
            ForEach(modes, id: \.mode) { item in
                let selected = (canvasMode == item.mode)
                Button {
                    guard canvasMode != item.mode else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    if item.mode == .read {
                        isTitleFocused = false
                        isBodyFocused = false
                        isNewTagFocused = false
                        commitPendingTagInputIfAny()
                        persistChangesIfNeeded()
                    }
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        canvasMode = item.mode
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        Text(item.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background {
                        if selected {
                            Capsule()
                                .fill(HandworkStyle.softAccent)
                                .overlay {
                                    Capsule()
                                        .strokeBorder(HandworkStyle.accent.opacity(0.38), lineWidth: hairline)
                                }
                                .matchedGeometryEffect(id: "note_mode_pill", in: modeSwitchNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(HandworkStyle.canvas, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                .allowsHitTesting(false)
        }
    }

    // ─── 编辑态：纯净温润无框纸张画布

    private var framelessPaperEditorCanvas: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部一体化纸张头部：二十三号无框大标题、交互式标签胶囊流与极细分割线
            VStack(alignment: .leading, spacing: 11) {
                TextField("无标题笔记", text: $title, axis: .vertical)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1...3)
                    .focused($isTitleFocused)
                    .submitLabel(.next)
                    .onSubmit {
                        isBodyFocused = true
                    }

                interactiveTagFlowSection
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 13)

            HandworkDivider()
                .padding(.horizontal, 20)

            // 分割线下方：全屏无边框沉浸式书写画布
            ZStack(alignment: .topLeading) {
                if bodyText.isEmpty {
                    Text("开始书写 Markdown，或通过下方工具栏插入相册原图与视频…")
                        .font(.system(size: 15.5))
                        .foregroundStyle(HandworkStyle.textTertiary)
                        .lineSpacing(6)
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $bodyText)
                    .focused($isBodyFocused)
                    .font(.system(size: 15.5))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 15)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(HandworkStyle.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            floatingBottomCreationDock
        }
    }

    /// 编辑态交互式标签胶囊流与更新时间微字（支持点击叉号移除与内联新增标签胶囊）。
    private var interactiveTagFlowSection: some View {
        let hairline = HandworkStyle.hairline(scale)

        return NoteTagFlowLayout(horizontalSpacing: 6.5, verticalSpacing: 6.5) {
            // 更新时间微字
            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.system(size: 10.5))
                Text(NoteTimeFormatter.detailedText(from: displayUpdatedMillis))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(HandworkStyle.textTertiary)
            .padding(.trailing, 4)
            .padding(.vertical, 4)

            // 已添加的圆润松绿标签胶囊（带 × 移除小按钮）
            ForEach(tags, id: \.self) { tag in
                HStack(spacing: 4) {
                    Text("#\(tag)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)

                    Button {
                        removeTag(tag)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(HandworkStyle.inkAccent.opacity(0.75))
                            .frame(width: 15, height: 15)
                            .background(HandworkStyle.surface.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除标签 \(tag)")
                }
                .padding(.leading, 9)
                .padding(.trailing, 5)
                .padding(.vertical, 4)
                .background(HandworkStyle.softAccent, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.accent.opacity(0.30), lineWidth: hairline)
                }
            }

            // 灵动「+ 添加标签」小胶囊与紧凑内联输入框
            if isAddingTag {
                HStack(spacing: 4) {
                    Text("#")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(HandworkStyle.accent)

                    TextField("输入标签", text: $newTagText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .focused($isNewTagFocused)
                        .submitLabel(.done)
                        .frame(minWidth: 56, maxWidth: 116)
                        .onSubmit {
                            commitPendingTagInputIfAny()
                        }

                    Button {
                        commitPendingTagInputIfAny()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(HandworkStyle.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("确认添加标签")

                    Button {
                        newTagText = ""
                        isAddingTag = false
                        isNewTagFocused = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13.5))
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消添加标签")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(HandworkStyle.canvas, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.accent.opacity(0.75), lineWidth: 1.1)
                }
            } else {
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    newTagText = ""
                    isAddingTag = true
                    isNewTagFocused = true
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("添加标签")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4.5)
                    .background(HandworkStyle.softFill, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 底部悬浮创作舱（上方：已插入图床媒体的五十四点方形胶片缩略图条；下方：悬浮毛玻璃快捷创作工具栏）。
    private var floatingBottomCreationDock: some View {
        let hairline = HandworkStyle.hairline(scale)
        let refs = currentMediaRefs

        return VStack(spacing: 8) {
            // 已插入图床媒体的横向缩略图胶片预览条
            if !refs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(refs, id: \.path) { ref in
                            insertedMediaFilmstripCell(for: ref)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: HandworkStyle.shape(14))
                .overlay {
                    HandworkStyle.shape(14)
                        .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
            }

            // 悬浮圆角毛玻璃材质快捷创作工具栏
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5.5) {
                        syntaxKeycapButton("H1") { insertLinePrefix("# ") }
                        syntaxKeycapButton("H2") { insertLinePrefix("## ") }
                        syntaxKeycapButton("B", boldFont: true) { insertInlineSnippet("**重点内容**") }
                        syntaxKeycapButton("清单", symbol: "checklist") { insertLinePrefix("- [ ] ") }
                        syntaxKeycapButton("引用", symbol: "text.quote") { insertLinePrefix("> ") }
                        syntaxKeycapButton("代码", symbol: "chevron.left.forwardslash.chevron.right") {
                            insertBlockSnippet("```swift\n// 在此编写代码\n```")
                        }
                        syntaxKeycapButton("分割线") { insertBlockSnippet("---") }

                        HandworkDivider(vertical: true)
                            .frame(height: 18)
                            .padding(.horizontal, 2)

                        // 带柔和色彩底座的相册插图按钮
                        PhotosPicker(
                            selection: $selectedPhotoItems,
                            maxSelectionCount: 6,
                            matching: .images
                        ) {
                            MediaToolbarCapsuleView(
                                title: "插图",
                                symbol: "photo.on.rectangle.angled",
                                tone: .media
                            )
                        }
                        .disabled(isImportingMedia)

                        // 带柔和色彩底座的相册视频按钮
                        PhotosPicker(
                            selection: $selectedVideoItem,
                            matching: .videos
                        ) {
                            MediaToolbarCapsuleView(
                                title: "视频",
                                symbol: "film",
                                tone: .accent
                            )
                        }
                        .disabled(isImportingMedia)

                        // 真机支持相机时额外显示拍照与录像按钮
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                cameraCaptureVideo = false
                                showCameraCapture = true
                            } label: {
                                MediaToolbarCapsuleView(
                                    title: "拍照",
                                    symbol: "camera.fill",
                                    tone: .media
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isImportingMedia)

                            Button {
                                cameraCaptureVideo = true
                                showCameraCapture = true
                            } label: {
                                MediaToolbarCapsuleView(
                                    title: "录像",
                                    symbol: "video.fill",
                                    tone: .accent
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isImportingMedia)
                        }

                        if isImportingMedia {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("导入图床…")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(HandworkStyle.textSecondary)
                            }
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(.horizontal, 4)
                }

                if isBodyFocused || isTitleFocused || isNewTagFocused {
                    Button {
                        isTitleFocused = false
                        isBodyFocused = false
                        isNewTagFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(HandworkStyle.softFill.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起软键盘")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
            .background(.ultraThinMaterial, in: HandworkStyle.shape(16))
            .overlay {
                HandworkStyle.shape(16)
                    .strokeBorder(HandworkStyle.strokeStrong.opacity(0.75), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    /// 胶片条单枚五十四点圆角媒体缩略图（点击全屏预览，右上角小删除角标，长按支持复制引用语法）。
    private func insertedMediaFilmstripCell(for ref: SyncMediaRef) -> some View {
        let isVideo = ref.mimeType.lowercased().hasPrefix("video/")
            || MarkdownMediaParser.isVideoReference(altText: "", fileName: ref.fileName)
        let markdownSyntax = "![\(isVideo ? "video" : "图片")](\(ref.path))"

        return ZStack(alignment: .topTrailing) {
            Button {
                guard let url = viewModel.notesVault.resolveMediaFileURL(ref.fileName),
                      viewModel.notesVault.hasMediaFile(ref.fileName) else {
                    viewModel.showToast("此图床媒体尚未下载到本地")
                    return
                }
                if isVideo {
                    videoPreviewItem = NoteVideoSheetItem(fileName: ref.fileName, fileURL: url)
                } else {
                    lightboxItem = NoteLightboxItem(title: ref.fileName, fileURL: url)
                }
            } label: {
                NoteMediaSquareThumbnailView(
                    fileName: ref.fileName,
                    isVideo: isVideo,
                    notesVault: viewModel.notesVault,
                    side: 54,
                    cornerRadius: 10
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let url = viewModel.notesVault.resolveMediaFileURL(ref.fileName),
                   viewModel.notesVault.hasMediaFile(ref.fileName) {
                    Button {
                        if isVideo {
                            videoPreviewItem = NoteVideoSheetItem(fileName: ref.fileName, fileURL: url)
                        } else {
                            lightboxItem = NoteLightboxItem(title: ref.fileName, fileURL: url)
                        }
                    } label: {
                        Label(isVideo ? "播放视频预览" : "全屏查看原图", systemImage: isVideo ? "play.circle" : "arrow.up.left.and.arrow.down.right")
                    }
                }

                Button {
                    UIPasteboard.general.string = markdownSyntax
                    viewModel.showToast("已复制图床引用语法")
                } label: {
                    Label("复制引用语法", systemImage: "doc.on.doc")
                }

                Divider()

                Button(role: .destructive) {
                    removeMediaReferenceFromBody(fileName: ref.fileName)
                } label: {
                    Label("从正文中移除", systemImage: "trash")
                }
            }

            // 右上角快捷移除小角标
            Button {
                removeMediaReferenceFromBody(fileName: ref.fileName)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(.black.opacity(0.62), in: Circle())
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
                    }
            }
            .buttonStyle(.plain)
            .offset(x: 3, y: -3)
            .accessibilityLabel("从正文中移除此媒体引用")
        }
        .padding(.top, 3)
        .padding(.trailing, 3)
    }

    /// 快捷语法键帽按钮。
    private func syntaxKeycapButton(
        _ label: String,
        symbol: String? = nil,
        boldFont: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let hairline = HandworkStyle.hairline(scale)

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 3.5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
                Text(label)
                    .font(.system(size: 12.5, weight: boldFont ? .heavy : .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
            }
            .padding(.horizontal, 9.5)
            .frame(height: 31)
            .background(HandworkStyle.surface.opacity(0.88), in: HandworkStyle.shape(8.5))
            .overlay {
                HandworkStyle.shape(8.5)
                    .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
            }
        }
        .buttonStyle(.plain)
    }

    // ─── 阅读态：杂志级无框富文本排版与交互式任务复选框

    private var magazineReaderCanvas: some View {
        let blocks = indexedBlocks
        let allDisplayTags = combinedDisplayTags

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 顶部无框大标题与元数据标签流
                VStack(alignment: .leading, spacing: 11) {
                    Text(verbatim: resolvedTitle)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineSpacing(3)
                        .textSelection(.enabled)

                    NoteTagFlowLayout(horizontalSpacing: 6.5, verticalSpacing: 6.5) {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 10.5))
                            Text(NoteTimeFormatter.detailedText(from: displayUpdatedMillis))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(HandworkStyle.textTertiary)
                        .padding(.trailing, 4)
                        .padding(.vertical, 3)

                        ForEach(allDisplayTags, id: \.self) { tag in
                            HandworkBadge(text: "#\(tag)", tone: .accent)
                        }
                    }
                }
                .padding(.top, 18)
                .padding(.bottom, 15)

                HandworkDivider()
                    .padding(.bottom, 18)

                if blocks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("此笔记尚无正文内容。")
                            .font(.system(size: 15))
                            .foregroundStyle(HandworkStyle.textSecondary)

                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                canvasMode = .edit
                                isBodyFocused = true
                            }
                        } label: {
                            Label("进入编辑态开始书写", systemImage: "pencil.line")
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    }
                    .padding(.top, 6)
                } else {
                    VStack(alignment: .leading, spacing: 13) {
                        ForEach(blocks) { entry in
                            renderReaderBlock(entry)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(HandworkStyle.surface)
    }

    /// 逐块精细渲染结构化富文本、交互式任务复选框、可复制代码块以及本地图床原图与内联视频。
    @ViewBuilder
    private func renderReaderBlock(_ entry: IndexedMarkdownBlock) -> some View {
        switch entry.block {
        case let .heading(level, text):
            let fontSize: CGFloat = {
                switch level {
                case 1: return 21.5
                case 2: return 18.5
                case 3: return 16.5
                default: return 15.5
                }
            }()
            let topPad: CGFloat = level <= 2 ? 6 : 3
            Text(Self.richInlineAttributed(text, fontSize: fontSize, weight: .bold, color: HandworkStyle.textPrimary))
                .lineSpacing(3.5)
                .padding(.top, topPad)
                .textSelection(.enabled)

        case let .paragraph(text):
            Text(Self.richInlineAttributed(text, fontSize: 15.5, weight: .regular, color: HandworkStyle.textPrimary))
                .lineSpacing(6)
                .textSelection(.enabled)

        case let .bulletItem(text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Circle()
                    .fill(HandworkStyle.accent)
                    .frame(width: 6, height: 6)
                    .offset(y: -2)
                Text(Self.richInlineAttributed(text, fontSize: 15.5, weight: .regular, color: HandworkStyle.textPrimary))
                    .lineSpacing(5.5)
                    .textSelection(.enabled)
            }
            .padding(.leading, 2)

        case let .taskItem(checked, text):
            Button {
                guard let taskIdx = entry.taskIndex else { return }
                toggleReaderTaskCheckbox(at: taskIdx)
            } label: {
                HStack(alignment: .top, spacing: 9.5) {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18.5, weight: checked ? .semibold : .regular))
                        .foregroundStyle(checked ? HandworkStyle.accent : HandworkStyle.strokeStrong)
                        .padding(.top, 1)

                    Text(
                        Self.richInlineAttributed(
                            text,
                            fontSize: 15.5,
                            weight: .regular,
                            color: checked ? HandworkStyle.textTertiary : HandworkStyle.textPrimary
                        )
                    )
                    .strikethrough(checked, color: HandworkStyle.textTertiary)
                    .lineSpacing(5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(checked ? "已完成" : "未完成")任务：\(text)")
            .accessibilityHint("轻点切换完成状态并同步写回笔记")

        case let .quote(text):
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(HandworkStyle.accent)
                    .frame(width: 3.5)

                Text(Self.richInlineAttributed(text, fontSize: 14.5, weight: .regular, color: HandworkStyle.textSecondary))
                    .lineSpacing(5)
                    .padding(.vertical, 2)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HandworkStyle.canvas, in: HandworkStyle.shape(10))

        case let .codeBlock(language, code):
            readerCodeBlockCard(index: entry.id, language: language, code: code)

        case .divider:
            HandworkDivider()
                .padding(.vertical, 6)

        case let .imageMedia(altText, _, fileName):
            NoteReaderImageCardView(
                altText: altText,
                fileName: fileName,
                notesVault: viewModel.notesVault,
                isSyncing: viewModel.isSyncingNotes,
                onOpenLightbox: { url, caption in
                    lightboxItem = NoteLightboxItem(title: caption, fileURL: url)
                },
                onRequestSync: {
                    Task { await viewModel.syncNotesNow(silent: false) }
                }
            )

        case let .videoMedia(altText, _, fileName):
            NoteReaderVideoCardView(
                altText: altText,
                fileName: fileName,
                notesVault: viewModel.notesVault,
                isSyncing: viewModel.isSyncingNotes,
                onRequestSync: {
                    Task { await viewModel.syncNotesNow(silent: false) }
                }
            )
        }
    }

    /// 高颜值代码块卡片（顶部语言名称微栏 + 右上角复制代码快捷按钮 + 下方横向可滚动防折断等宽代码）。
    private func readerCodeBlockCard(index: Int, language: String, code: String) -> some View {
        let shape = HandworkStyle.shape(12)
        let hairline = HandworkStyle.hairline(scale)
        let langTitle = language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "代码片段"
            : language.lowercased()
        let justCopied = (copiedCodeBlockIndex == index)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textTertiary)

                Text(verbatim: langTitle)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textSecondary)

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    UIPasteboard.general.string = code
                    copiedCodeBlockIndex = index
                    viewModel.showToast("代码已复制到剪贴板")
                    Task {
                        try? await Task.sleep(for: .seconds(2.0))
                        if copiedCodeBlockIndex == index {
                            copiedCodeBlockIndex = nil
                        }
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(justCopied ? "已复制" : "复制代码")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(justCopied ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .background(
                        justCopied ? HandworkStyle.softAccent : HandworkStyle.surface,
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                justCopied ? HandworkStyle.accent.opacity(0.35) : HandworkStyle.stroke,
                                lineWidth: hairline
                            )
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
            .background(HandworkStyle.softFill.opacity(0.65))

            HandworkDivider()

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code.isEmpty ? " " : code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineSpacing(4.5)
                    .padding(13)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HandworkStyle.canvas, in: shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                .allowsHitTesting(false)
        }
    }

    // ─── 行内富文本着色引擎（粗体、斜体、柔和底纹等宽代码、超链接与主题色标签高亮）

    /// 构建完整的杂志级行内富文本属性字符串。
    @MainActor
    private static func richInlineAttributed(
        _ raw: String,
        fontSize: CGFloat,
        weight: Font.Weight,
        color: Color
    ) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        var attributed = (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
        attributed.swiftUI.font = .system(size: fontSize, weight: weight)
        attributed.swiftUI.foregroundColor = color

        // 第一遍：根据标准行内语义意图精细着色（行内等宽代码底纹、粗体、斜体、删除线、超链接）
        var codeOrLinkRanges: [Range<AttributedString.Index>] = []
        let runsSnapshot = Array(attributed.runs)
        for run in runsSnapshot {
            let range = run.range
            let intent = run.inlinePresentationIntent ?? []

            if intent.contains(.code) {
                codeOrLinkRanges.append(range)
                attributed[range].swiftUI.font = .system(
                    size: max(12.5, fontSize - 1.5),
                    weight: .medium,
                    design: .monospaced
                )
                attributed[range].swiftUI.foregroundColor = HandworkStyle.inkAccent
                attributed[range].swiftUI.backgroundColor = HandworkStyle.softFill
            } else {
                let isBold = intent.contains(.stronglyEmphasized) || weight == .bold
                let isItalic = intent.contains(.emphasized)
                if isBold && isItalic {
                    attributed[range].swiftUI.font = .system(size: fontSize, weight: .bold).italic()
                } else if intent.contains(.stronglyEmphasized) {
                    attributed[range].swiftUI.font = .system(size: fontSize, weight: .bold)
                } else if isItalic {
                    attributed[range].swiftUI.font = .system(size: fontSize, weight: weight).italic()
                }
            }

            if intent.contains(.strikethrough) {
                attributed[range].swiftUI.strikethroughStyle = .single
            }

            if run.link != nil {
                codeOrLinkRanges.append(range)
                attributed[range].swiftUI.foregroundColor = HandworkStyle.Clip.linkInk
                attributed[range].swiftUI.underlineStyle = .single
            }
        }

        // 第二遍：识别非代码、非链接区间内的井号标签并赋予主题松绿柔和胶囊高亮
        let plainText = String(attributed.characters)
        if plainText.contains("#"),
           let tagRegex = try? NSRegularExpression(pattern: #"(?:^|(?<=\s))(#[\p{L}\p{N}_\-]{1,24})"#) {
            let fullNSRange = NSRange(plainText.startIndex..<plainText.endIndex, in: plainText)
            for match in tagRegex.matches(in: plainText, range: fullNSRange) {
                guard let strRange = Range(match.range(at: 1), in: plainText),
                      let lower = AttributedString.Index(strRange.lowerBound, within: attributed),
                      let upper = AttributedString.Index(strRange.upperBound, within: attributed),
                      lower < upper else {
                    continue
                }
                let attrRange = lower..<upper
                let overlapsProtected = codeOrLinkRanges.contains { protected in
                    protected.overlaps(attrRange)
                }
                if !overlapsProtected {
                    attributed[attrRange].swiftUI.foregroundColor = HandworkStyle.inkAccent
                    attributed[attrRange].swiftUI.backgroundColor = HandworkStyle.softAccent
                    attributed[attrRange].swiftUI.font = .system(
                        size: max(12.5, fontSize - 0.5),
                        weight: .semibold
                    )
                }
            }
        }

        return attributed
    }

    // ─── 状态初始化、交互动作与持久化同步

    /// 从传入的笔记记录初始化画布状态。
    private func bootstrapFromRecord() {
        let untitledPlaceholders: Set<String> = ["无标题笔记", "未命名笔记", "新笔记"]
        if isFreshUntitled && note.body.isEmpty && untitledPlaceholders.contains(note.title) {
            title = ""
        } else {
            title = note.title
        }
        bodyText = note.body
        tags = MarkdownMediaParser.extractInlineTags(from: note.body, existingTags: note.tags)
        isPinned = note.pinned
        displayUpdatedMillis = note.updated
        canvasMode = startInEditMode ? .edit : .read
        lastSavedFingerprint = computeStateFingerprint()

        // 确保本地磁盘已有最新的标准笔记文件可供导出分享
        if !FileManager.default.fileExists(atPath: markdownFileExportURL.path) {
            viewModel.notesVault.writeRecordMarkdown(note)
        }
    }

    /// 计算当前编辑内容指纹，避免无任何改动时重复写盘触发同步。
    private func computeStateFingerprint() -> String {
        "\(resolvedTitle)|\(isPinned)|\(tags.joined(separator: ","))|\(bodyText)"
    }

    /// 启动轻量防抖自动保存任务，确保书写流畅零丢失。
    private func scheduleDebouncedAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            persistChangesIfNeeded()
        }
    }

    /// 当存在未保存修改（或显式强制）时，立即持久化至本地图床目录并触发后台增量同步。
    private func persistChangesIfNeeded(force: Bool = false) {
        let currentFP = computeStateFingerprint()
        guard force || currentFP != lastSavedFingerprint else { return }

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var updated = note
        updated.title = resolvedTitle
        updated.body = bodyText
        updated.tags = tags
        updated.pinned = isPinned
        updated.updated = now

        displayUpdatedMillis = now
        lastSavedFingerprint = computeStateFingerprint()
        viewModel.saveDeskRecord(updated)
    }

    /// 确认提交内联输入框中的新标签。
    private func commitPendingTagInputIfAny() {
        var cleaned = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        cleaned = cleaned
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .joined()

        if !cleaned.isEmpty && !tags.contains(cleaned) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            tags.append(cleaned)
            persistChangesIfNeeded(force: true)
        }
        newTagText = ""
        isAddingTag = false
        isNewTagFocused = false
    }

    /// 移除指定标签胶囊，并同步清理正文中独立的同名井号标签词元防止自动提取复现。
    private func removeTag(_ tagToRemove: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        tags.removeAll { $0 == tagToRemove }

        let escaped = NSRegularExpression.escapedPattern(for: tagToRemove)
        if let regex = try? NSRegularExpression(pattern: #"(?:^|(?<=\s))#"# + escaped + #"(?=\s|$)"#) {
            let range = NSRange(bodyText.startIndex..<bodyText.endIndex, in: bodyText)
            let cleaned = regex.stringByReplacingMatches(in: bodyText, range: range, withTemplate: "")
            if cleaned != bodyText {
                bodyText = cleaned
            }
        }
        persistChangesIfNeeded(force: true)
    }

    /// 在阅读态直接切换指定序号的任务复选框并立即落盘同步。
    private func toggleReaderTaskCheckbox(at taskIndex: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let nextBody = MarkdownMediaParser.toggleTaskItem(in: bodyText, taskIndex: taskIndex)
        guard nextBody != bodyText else { return }
        bodyText = nextBody
        autoSaveTask?.cancel()
        persistChangesIfNeeded(force: true)
    }

    /// 在正文末尾自然插入行首型语法前缀（标题、清单、引用）。
    private func insertLinePrefix(_ prefix: String) {
        if bodyText.isEmpty || bodyText.hasSuffix("\n") {
            bodyText += prefix
        } else {
            bodyText += "\n\(prefix)"
        }
        isBodyFocused = true
    }

    /// 在正文中插入行内语法片段（如粗体）。
    private func insertInlineSnippet(_ snippet: String) {
        if bodyText.isEmpty || bodyText.hasSuffix(" ") || bodyText.hasSuffix("\n") {
            bodyText += snippet
        } else {
            bodyText += " \(snippet)"
        }
        isBodyFocused = true
    }

    /// 在正文中插入独立块级语法或图床媒体引用。
    private func insertBlockSnippet(_ block: String, persistImmediately: Bool = false) {
        if bodyText.isEmpty {
            bodyText = "\(block)\n"
        } else if bodyText.hasSuffix("\n\n") {
            bodyText += "\(block)\n"
        } else if bodyText.hasSuffix("\n") {
            bodyText += "\n\(block)\n"
        } else {
            bodyText += "\n\n\(block)\n"
        }
        if persistImmediately {
            autoSaveTask?.cancel()
            persistChangesIfNeeded(force: true)
        } else {
            isBodyFocused = true
        }
    }

    /// 从正文中精确移除指定图床媒体文件名的引用语法。
    private func removeMediaReferenceFromBody(fileName: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let escaped = NSRegularExpression.escapedPattern(for: fileName)
        guard let regex = try? NSRegularExpression(pattern: #"\n?!\[[^\]]*\]\(media/"# + escaped + #"\)\n?"#) else {
            return
        }
        let range = NSRange(bodyText.startIndex..<bodyText.endIndex, in: bodyText)
        bodyText = regex.stringByReplacingMatches(in: bodyText, range: range, withTemplate: "\n")
            .replacingOccurrences(of: "\n\n\n", with: "\n\n")
        autoSaveTask?.cancel()
        persistChangesIfNeeded(force: true)
    }

    /// 批量流式哈希导入系统相册选中的高清原图。
    private func importPickedPhotos(_ items: [PhotosPickerItem]) async {
        isImportingMedia = true
        defer { isImportingMedia = false }

        var importedSnippets: [String] = []
        for item in items {
            if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
                defer { try? FileManager.default.removeItem(at: temp.fileURL) }
                if let imported = try? viewModel.notesVault.importMediaFile(
                    from: temp.fileURL,
                    altLabel: "相册原图",
                    isVideo: false
                ) {
                    importedSnippets.append(imported.markdown)
                }
            }
        }
        if !importedSnippets.isEmpty {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            insertBlockSnippet(importedSnippets.joined(separator: "\n\n"), persistImmediately: true)
            viewModel.showToast("已导入 \(importedSnippets.count) 张原图至本地图床")
        }
    }

    /// 流式哈希导入系统相册选中的高清视频（零整文件内存拷贝）。
    private func importPickedVideo(_ item: PhotosPickerItem) async {
        isImportingMedia = true
        defer { isImportingMedia = false }

        if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
            defer { try? FileManager.default.removeItem(at: temp.fileURL) }
            if let imported = try? viewModel.notesVault.importMediaFile(
                from: temp.fileURL,
                altLabel: "video",
                isVideo: true
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                insertBlockSnippet(imported.markdown, persistImmediately: true)
                viewModel.showToast("视频已存入本地图床")
            }
        }
    }

    /// 处理相机拍摄的照片或视频并导入本地图床。
    private func handleCameraCaptureResult(_ result: CameraMediaPickerRepresentable.PickResult) {
        switch result {
        case let .photoData(jpegData):
            if let imported = try? viewModel.notesVault.importMediaData(
                jpegData,
                fileExtension: "jpg",
                altLabel: "拍摄照片",
                isVideo: false
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                insertBlockSnippet(imported.markdown, persistImmediately: true)
                viewModel.showToast("拍摄照片已存入本地图床")
            }
        case let .video(videoURL):
            defer { try? FileManager.default.removeItem(at: videoURL) }
            if let imported = try? viewModel.notesVault.importMediaFile(
                from: videoURL,
                altLabel: "video",
                isVideo: true
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                insertBlockSnippet(imported.markdown, persistImmediately: true)
                viewModel.showToast("录制视频已存入本地图床")
            }
        case .cancelled:
            break
        }
    }
}

// ─── 五、阅读态本地图床原图卡片与内联视频卡片

/// 阅读态本地图床图片卡片（按真实宽高比自然渲染不裁切画面，下方带优雅图注栏，轻点弹出全屏双指缩放灯箱）。
private struct NoteReaderImageCardView: View {
    let altText: String
    let fileName: String
    let notesVault: NotesVaultStorage
    let isSyncing: Bool
    let onOpenLightbox: (URL, String) -> Void
    let onRequestSync: () -> Void

    @State private var previewImage: UIImage?
    @Environment(\.displayScale) private var scale

    private var resolvedFileURL: URL? {
        guard notesVault.hasMediaFile(fileName) else { return nil }
        return notesVault.resolveMediaFileURL(fileName)
    }

    private var captionTitle: String {
        let trimmed = altText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "图片" {
            return "本地图床原图"
        }
        return trimmed
    }

    private var formattedFileSize: String? {
        guard let url = resolvedFileURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 else {
            return nil
        }
        return PuarFormatters.formatBytes(size)
    }

    var body: some View {
        let shape = HandworkStyle.shape(14)
        let hairline = HandworkStyle.hairline(scale)

        if let fileURL = resolvedFileURL {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onOpenLightbox(fileURL, captionTitle)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        if let uiImg = previewImage {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 420)
                                .background(HandworkStyle.canvas)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在渲染图床图片…")
                                    .font(HandworkStyle.caption)
                                    .foregroundStyle(HandworkStyle.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .background(HandworkStyle.canvas)
                        }

                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.black.opacity(0.42), in: Circle())
                            .padding(10)
                    }
                }
                .buttonStyle(.plain)

                HandworkDivider()

                // 优雅图注与文件尺寸栏
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HandworkStyle.Clip.imageInk)

                    Text(verbatim: captionTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)

                    if let sizeText = formattedFileSize {
                        Text("· \(sizeText)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }

                    Spacer()

                    Text("轻点缩放与保存")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .background(HandworkStyle.surfaceElevated)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                    .allowsHitTesting(false)
            }
            .task(id: fileURL.path) {
                previewImage = await NoteMediaThumbnailCenter.shared.loadThumbnail(
                    fileURL: fileURL,
                    isVideo: false,
                    maxPixelSize: 1440
                )
            }
        } else {
            pendingMediaPlaceholderCard(
                isVideo: false,
                fileName: fileName,
                isSyncing: isSyncing,
                onRequestSync: onRequestSync
            )
        }
    }
}

/// 阅读态本地图床视频内联播放卡片（独立保活播放器实例，底部附带文件名、容量与原生分享导出入口）。
private struct NoteReaderVideoCardView: View {
    let altText: String
    let fileName: String
    let notesVault: NotesVaultStorage
    let isSyncing: Bool
    let onRequestSync: () -> Void

    @State private var player: AVPlayer?
    @Environment(\.displayScale) private var scale

    private var resolvedFileURL: URL? {
        guard notesVault.hasMediaFile(fileName) else { return nil }
        return notesVault.resolveMediaFileURL(fileName)
    }

    private var videoDisplayLabel: String {
        let trimmed = altText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed.lowercased() != "video" {
            return trimmed
        }
        let shortName = fileName.count > 20
            ? "\(fileName.prefix(10))…\((fileName as NSString).pathExtension)"
            : fileName
        return "图床视频 · \(shortName)"
    }

    private var formattedFileSize: String? {
        guard let url = resolvedFileURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 else {
            return nil
        }
        return PuarFormatters.formatBytes(size)
    }

    var body: some View {
        let shape = HandworkStyle.shape(14)
        let hairline = HandworkStyle.hairline(scale)

        if let fileURL = resolvedFileURL {
            VStack(alignment: .leading, spacing: 0) {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 224)
                    .background(Color.black)

                HandworkDivider()

                HStack(spacing: 8) {
                    Image(systemName: "film")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)

                    Text(verbatim: videoDisplayLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)

                    if let sizeText = formattedFileSize {
                        Text("· \(sizeText)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }

                    Spacer()

                    ShareLink(item: fileURL) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .semibold))
                            Text("分享导出")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(HandworkStyle.softAccent, in: Capsule())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .background(HandworkStyle.surfaceElevated)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                    .allowsHitTesting(false)
            }
            .onAppear {
                if player == nil {
                    player = AVPlayer(url: fileURL)
                }
            }
            .onChange(of: fileURL) { _, nextURL in
                player?.pause()
                player = AVPlayer(url: nextURL)
            }
            .onDisappear {
                player?.pause()
            }
        } else {
            pendingMediaPlaceholderCard(
                isVideo: true,
                fileName: fileName,
                isSyncing: isSyncing,
                onRequestSync: onRequestSync
            )
        }
    }
}

/// 远端尚未下载到本地时的精致待同步图床媒体占位卡。
@MainActor
private func pendingMediaPlaceholderCard(
    isVideo: Bool,
    fileName: String,
    isSyncing: Bool,
    onRequestSync: @escaping () -> Void
) -> some View {
    HandworkCard(padding: 13, fill: HandworkStyle.canvas) {
        HStack(spacing: 11) {
            HandworkIconTile(
                symbol: isVideo ? "video.badge.checkmark" : "icloud.and.arrow.down",
                tone: isVideo ? .accent : .media,
                size: 38,
                cornerRadius: 10,
                symbolSize: 16
            )

            VStack(alignment: .leading, spacing: 2.5) {
                Text(isVideo ? "图床视频待同步至本机" : "图床原图待同步至本机")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(verbatim: fileName)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                onRequestSync()
            } label: {
                Text(isSyncing ? "同步中…" : "拉取")
            }
            .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
            .disabled(isSyncing)
        }
    }
}

/// 编辑态胶片条点击视频缩略图弹出的轻量视频预览与导出表单。
private struct NoteQuickVideoPreviewSheet: View {
    let fileName: String
    let fileURL: URL

    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                    .clipShape(HandworkStyle.shape(14))
                    .padding(.horizontal, 16)

                Text(verbatim: fileName)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .lineLimit(1)
                    .padding(.horizontal, 20)

                HStack(spacing: 12) {
                    ShareLink(item: fileURL) {
                        Label("分享或导出视频", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                }

                Spacer()
            }
            .padding(.top, 16)
            .background(HandworkStyle.canvas)
            .navigationTitle("图床视频预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        player?.pause()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                player = AVPlayer(url: fileURL)
            }
            .onDisappear {
                player?.pause()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// ─── 六、流式标签折行布局与并发安全相机采集器

/// 自适应流式折行布局（用于编辑态与阅读态标签胶囊流自然排布）。
private struct NoteTagFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        guard !rows.isEmpty else { return .zero }

        var totalHeight: CGFloat = 0
        var widestRow: CGFloat = 0
        for (idx, row) in rows.enumerated() {
            widestRow = max(widestRow, row.width)
            totalHeight += row.height
            if idx < rows.count - 1 {
                totalHeight += verticalSpacing
            }
        }
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : widestRow,
            height: totalHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var cursorY = bounds.minY

        for row in rows {
            var cursorX = bounds.minX
            for item in row.items {
                let yOffset = cursorY + (row.height - item.size.height) * 0.5
                item.subview.place(
                    at: CGPoint(x: cursorX, y: yOffset),
                    proposal: ProposedViewSize(item.size)
                )
                cursorX += item.size.width + horizontalSpacing
            }
            cursorY += row.height + verticalSpacing
        }
    }

    private struct PlacedItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct RowLayout {
        var items: [PlacedItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [RowLayout] {
        var rows: [RowLayout] = []
        var current = RowLayout()

        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let clampedWidth = maxWidth.isFinite ? min(ideal.width, maxWidth) : ideal.width
            let itemSize = CGSize(width: clampedWidth, height: ideal.height)
            let requiredWidth = current.items.isEmpty
                ? itemSize.width
                : (current.width + horizontalSpacing + itemSize.width)

            if !current.items.isEmpty && requiredWidth > maxWidth {
                rows.append(current)
                current = RowLayout(
                    items: [PlacedItem(subview: subview, size: itemSize)],
                    width: itemSize.width,
                    height: itemSize.height
                )
            } else {
                current.items.append(PlacedItem(subview: subview, size: itemSize))
                current.width = requiredWidth
                current.height = max(current.height, itemSize.height)
            }
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

/// 严格满足并发安全隔离的系统相机拍照与高清视频录制桥接器。
private struct CameraMediaPickerRepresentable: UIViewControllerRepresentable {
    enum PickResult: Sendable {
        case photoData(Data)
        case video(URL)
        case cancelled
    }

    let captureVideo: Bool
    let onComplete: @MainActor @Sendable (PickResult) -> Void

    func makeCoordinator() -> Coordinator {
        let handler = onComplete
        return Coordinator { result in
            Task { @MainActor in
                handler(result)
            }
        }
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = captureVideo ? ["public.movie"] : ["public.image"]
        if captureVideo {
            picker.cameraCaptureMode = .video
            picker.videoQuality = .typeHigh
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let emitResult: @Sendable (PickResult) -> Void

        init(emitResult: @escaping @Sendable (PickResult) -> Void) {
            self.emitResult = emitResult
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            emitResult(.cancelled)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let videoURL = info[.mediaURL] as? URL {
                let copyURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("camera_\(UUID().uuidString).mov")
                try? FileManager.default.copyItem(at: videoURL, to: copyURL)
                emitResult(.video(copyURL))
                return
            }
            if let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage,
               let jpegData = image.jpegData(compressionQuality: 0.90) {
                emitResult(.photoData(jpegData))
                return
            }
            emitResult(.cancelled)
        }
    }
}

/// 工具栏媒体插入柔和色彩底座胶囊标签视图（独立值类型结构体，确保在相册选择器非隔离构建闭包中严格并发安全）。
private struct MediaToolbarCapsuleView: View {
    let title: String
    let symbol: String
    let tone: HandworkTone

    @Environment(\.displayScale) private var scale

    var body: some View {
        let hairline = HandworkStyle.hairline(scale)

        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(tone.ink)
        .padding(.horizontal, 10)
        .frame(height: 31)
        .background(tone.fill, in: HandworkStyle.shape(8.5))
        .overlay {
            HandworkStyle.shape(8.5)
                .strokeBorder(tone.ink.opacity(0.24), lineWidth: hairline)
        }
    }
}
