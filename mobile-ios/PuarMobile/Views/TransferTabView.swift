import AVKit
import ImageIO
import PhotosUI
import PuarShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// ─── 一、快传主工作台视图（极简顶栏 + 条件队列 + 收发动态流 + 底部三键操作栏）

/// 局域网双向高速流式快传主工作台（对标 AirDrop 极简高屏效体验）。
struct TransferTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    var onOpenSettings: () -> Void = {}
    var onOpenPairing: () -> Void = {}

    @Bindable private var themeManager = HandworkThemeManager.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    // 底部快传操作栏状态
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showQuickTextSheet = false

    // 收发动态筛选状态
    @State private var timelineFilter: TransferTimelineFilter = .all

    // 在线与本地媒体预览状态
    @State private var previewingOutboxItem: OutboxFileItem?
    @State private var activeLightboxItem: LocalMediaPreviewItem?
    @State private var activeVideoAudioItem: LocalMediaPreviewItem?

    /// 仅展示运行中、排队中或失败的实时传输任务（已完成条目自动汇入下方收发动态流）。
    private var visibleTransferJobs: [TransferJobItem] {
        viewModel.transferJobs.filter { $0.status != .completed }
    }

    private var connectedComputerName: String {
        switch viewModel.connectionState {
        case let .connected(comp, _, _):
            return comp.deviceName
        case let .searching(paired, _), let .verifying(paired, _):
            return paired.deviceName
        default:
            return "我的 Mac"
        }
    }

    private var hasAnyHistoryOrJobs: Bool {
        !viewModel.transferHistory.isEmpty || !viewModel.transferJobs.isEmpty
    }

    var body: some View {
        let _ = themeManager.accentRGB

        NavigationStack {
            VStack(spacing: 0) {
                PuarTabTopBar(
                    title: "快传",
                    connectionState: viewModel.connectionState,
                    onOpenSettings: onOpenSettings
                ) {
                    if hasAnyHistoryOrJobs {
                        Menu {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                Task { await viewModel.refreshOutbox(silent: false) }
                            } label: {
                                Label("刷新电脑待收文件", systemImage: "arrow.clockwise")
                            }

                            if viewModel.transferJobs.contains(where: { $0.status == .completed || $0.status == .failed }) {
                                Button {
                                    viewModel.clearFinishedTransferJobs()
                                } label: {
                                    Label("清除失败与已完成任务", systemImage: "checkmark.circle")
                                }
                            }

                            if !viewModel.transferHistory.isEmpty {
                                Divider()
                                Button(role: .destructive) {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    viewModel.clearAllTransferHistory()
                                } label: {
                                    Label("清空全部收发记录", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(HandworkStyle.textSecondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("快传更多操作")
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // ① 条件性单行轻提示（仅未绑定或信任失效时浮现，已连接完全零占位）
                        conditionalConnectionNotice

                        // ② 条件性「待接收队列」卡片（仅电脑有待发文件时浮现）
                        if !viewModel.outboxItems.isEmpty {
                            macOutboxQueueCard
                        }

                        // ③ 条件性「传输中任务」紧凑条（仅存在运行中/排队/失败任务时浮现）
                        if !visibleTransferJobs.isEmpty {
                            activeTransferJobsSection
                        }

                        // ④ 主体收发记录流
                        transferHistoryStreamSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await viewModel.refreshOutbox(silent: false)
                }
            }
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomTransferActionDock
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: selectedPhotoItems) { _, newItems in
                handlePickedPhotoVideoItems(newItems)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                handleImportedDocumentURLs(result)
            }
            .sheet(isPresented: $showQuickTextSheet) {
                QuickTextSendSheet(
                    peerName: connectedComputerName,
                    onSend: { text in
                        viewModel.sendQuickText(text)
                    },
                    onEmptyClipboardNotice: {
                        viewModel.showToast("当前系统剪贴板暂无文本内容")
                    }
                )
            }
            .sheet(item: $previewingOutboxItem) { item in
                if let previewURL = viewModel.outboxPreviewURL(for: item) {
                    OutboxOnlinePreviewSheet(
                        item: item,
                        previewURL: previewURL,
                        onDownload: {
                            viewModel.downloadOutboxItem(item)
                            previewingOutboxItem = nil
                        }
                    )
                }
            }
            .fullScreenCover(item: $activeLightboxItem) { preview in
                HandworkImageLightboxModal(
                    title: preview.title,
                    fileURL: preview.fileURL,
                    onClose: { activeLightboxItem = nil }
                )
            }
            .sheet(item: $activeVideoAudioItem) { preview in
                LocalMediaPlayerSheet(
                    item: preview,
                    onClose: { activeVideoAudioItem = nil }
                )
            }
        }
    }

    // ─── 二、条件性轻提示条

    @ViewBuilder
    private var conditionalConnectionNotice: some View {
        switch viewModel.connectionState {
        case .unpaired:
            let nearbyHint: String = {
                if let first = viewModel.discoveredComputers.first {
                    return "附近发现「\(first.deviceName)」· 绑定后自动直连"
                }
                return "未绑定电脑 · 扫码绑定后同网自动直连"
            }()
            PuarSubtleNoticeBanner(
                icon: "qrcode.viewfinder",
                text: nearbyHint,
                tone: .accent,
                actionTitle: "去绑定",
                action: onOpenPairing
            )

        case let .authRevoked(previous, _):
            PuarSubtleNoticeBanner(
                icon: "exclamationmark.shield.fill",
                text: "「\(previous.deviceName)」信任凭证失效，请重新绑定",
                tone: .danger,
                actionTitle: "重新绑定",
                action: onOpenPairing
            )

        default:
            EmptyView()
        }
    }

    // ─── 三、条件性「待接收队列」卡片

    private var macOutboxQueueCard: some View {
        HandworkCard(padding: 13, stroke: HandworkStyle.accent.opacity(0.28)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(HandworkStyle.accent)
                        .frame(width: 7, height: 7)

                    Text("来自 \(connectedComputerName) · \(viewModel.outboxItems.count) 个文件")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if viewModel.outboxItems.count > 1 {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            viewModel.downloadAllOutboxAsArchive()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.zipper")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("打包 ZIP")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 4.5)
                            .background(HandworkStyle.softAccent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(spacing: 8) {
                    ForEach(viewModel.outboxItems) { item in
                        outboxItemRow(item)
                    }
                }
            }
        }
    }

    private func outboxItemRow(_ item: OutboxFileItem) -> some View {
        let visual = TransferFileVisuals.describe(fileName: item.fileName)
        let rowShape = HandworkStyle.shape(11)
        let hairline = HandworkStyle.hairline(scale)

        return HStack(spacing: 10) {
            Group {
                if item.isMediaPreviewable {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        previewingOutboxItem = item
                    } label: {
                        outboxItemLeading(item: item, visual: visual)
                    }
                    .buttonStyle(.plain)
                } else {
                    outboxItemLeading(item: item, visual: visual)
                }
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.downloadOutboxItem(item)
            } label: {
                Text("接收")
            }
            .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
        }
        .padding(9)
        .background(HandworkStyle.canvas, in: rowShape)
        .overlay {
            rowShape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                .allowsHitTesting(false)
        }
    }

    private func outboxItemLeading(item: OutboxFileItem, visual: TransferFileVisualDescriptor) -> some View {
        HStack(spacing: 10) {
            if item.isImage, let thumbURL = viewModel.outboxThumbURL(for: item) {
                AsyncImage(url: thumbURL) { phase in
                    switch phase {
                    case let .success(image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        HandworkIconTile(
                            symbol: visual.symbol,
                            size: 40,
                            cornerRadius: 9,
                            symbolSize: 16,
                            customFill: visual.fill,
                            customInk: visual.ink
                        )
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(HandworkStyle.shape(9))
                .overlay {
                    HandworkStyle.shape(9)
                        .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
                }
            } else {
                HandworkIconTile(
                    symbol: visual.symbol,
                    size: 40,
                    cornerRadius: 9,
                    symbolSize: 16,
                    customFill: visual.fill,
                    customInk: visual.ink
                )
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.fileName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(
                    item.isMediaPreviewable
                        ? "\(PuarFormatters.formatBytes(item.size)) · 轻点在线预览"
                        : "\(PuarFormatters.formatBytes(item.size)) · \(visual.typeLabel)"
                )
                .font(.system(size: 11.5))
                .foregroundStyle(HandworkStyle.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
    }

    // ─── 四、条件性「传输中任务」紧凑条

    private var activeTransferJobsSection: some View {
        VStack(spacing: 8) {
            ForEach(visibleTransferJobs) { job in
                compactTransferJobBar(job)
            }
        }
    }

    private func compactTransferJobBar(_ job: TransferJobItem) -> some View {
        let isFailed = (job.status == .failed)
        let isUpload = (job.direction == .upload)
        let percent = Int((min(1.0, max(0.0, job.progress)) * 100.0).rounded())

        return HandworkCard(
            padding: 11,
            stroke: isFailed ? HandworkStyle.danger.opacity(0.32) : nil
        ) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: isFailed ? "exclamationmark.triangle.fill" : (isUpload ? "arrow.up.circle.fill" : "arrow.down.circle.fill"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isFailed ? HandworkStyle.danger : HandworkStyle.accent)

                    Text(job.fileName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    if isFailed {
                        Text("失败")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.dangerInk)
                    } else if job.status == .queued {
                        Text("排队中")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(HandworkStyle.textSecondary)
                    } else {
                        Text("\(PuarFormatters.formatSpeed(job.bytesPerSecond)) · \(percent)%")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(HandworkStyle.inkAccent)
                    }
                }

                if let errorMsg = job.errorMessage, isFailed {
                    Text(errorMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.dangerInk)
                        .lineLimit(2)
                } else {
                    GeometryReader { proxy in
                        let clamped = min(1.0, max(0.0, job.progress))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(HandworkStyle.softFill)
                            Capsule()
                                .fill(HandworkStyle.accent)
                                .frame(width: max(6, proxy.size.width * clamped))
                        }
                    }
                    .frame(height: 4.5)
                    .animation(.easeOut(duration: 0.18), value: job.progress)
                }
            }
        }
    }

    // ─── 五、主体收发记录流

    private var receivedHistoryRecords: [TransferHistoryRecord] {
        viewModel.transferHistory.filter { $0.direction == .download }
    }

    private var sentHistoryRecords: [TransferHistoryRecord] {
        viewModel.transferHistory.filter { $0.direction == .upload }
    }

    private var filteredTimelineRecords: [TransferHistoryRecord] {
        switch timelineFilter {
        case .all:
            return viewModel.transferHistory
        case .received:
            return receivedHistoryRecords
        case .sent:
            return sentHistoryRecords
        }
    }

    @ViewBuilder
    private var transferHistoryStreamSection: some View {
        if !viewModel.transferHistory.isEmpty {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    compactFilterChip(.all, title: "全部", count: viewModel.transferHistory.count)
                    compactFilterChip(.received, title: "收到", count: receivedHistoryRecords.count)
                    compactFilterChip(.sent, title: "发出", count: sentHistoryRecords.count)
                }

                Spacer(minLength: 4)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await viewModel.refreshOutbox(silent: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(HandworkStyle.surface, in: Circle())
                        .overlay {
                            Circle()
                                .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新待收文件")
            }
            .padding(.top, 2)
        }

        if filteredTimelineRecords.isEmpty {
            emptyTimelineCard
        } else {
            LazyVStack(spacing: 9) {
                ForEach(filteredTimelineRecords) { record in
                    historyRecordRowCard(record)
                }
            }
        }
    }

    private func compactFilterChip(_ filter: TransferTimelineFilter, title: String, count: Int) -> some View {
        let selected = (timelineFilter == filter)
        let hairline = HandworkStyle.hairline(scale)

        return Button {
            guard timelineFilter != filter else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                timelineFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                Text(String(count))
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(selected ? HandworkStyle.inkAccent.opacity(0.85) : HandworkStyle.textTertiary)
            }
            .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
                Capsule()
                    .fill(selected ? HandworkStyle.softAccent : HandworkStyle.surface)
                    .shadow(
                        color: (selected || scheme == .dark) ? .clear : .black.opacity(0.038),
                        radius: 4,
                        y: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .overlay { let _ = hairline }
    }

    private var emptyTimelineCard: some View {
        let copy: (symbol: String, title: String, detail: String) = {
            switch timelineFilter {
            case .all:
                return (
                    "arrow.left.arrow.right",
                    "局域网极速直传",
                    "通过下方快传坞发送原图、4K 视频、任意文件或文字，电脑发来的文件也会自动出现在这里。"
                )
            case .received:
                return (
                    "tray.and.arrow.down",
                    "暂无收到文件",
                    "在电脑端拖入文件发送后，可在此直接原画预览并分享导出。"
                )
            case .sent:
                return (
                    "paperplane",
                    "暂无发出记录",
                    "向电脑发送的照片、文档与文字记录将柔和留存于此。"
                )
            }
        }()

        return VStack(spacing: 0) {
            HandworkEmptyState(
                symbol: copy.symbol,
                title: copy.title,
                detail: copy.detail
            )
        }
        .padding(.top, 52)
    }

    private func historyRecordRowCard(_ record: TransferHistoryRecord) -> some View {
        let localURL = viewModel.resolvedReceivedFileURL(for: record)
        let visual = TransferFileVisuals.describe(fileName: record.fileName)
        let isLocalImage = (localURL != nil && visual.category == .image)
        let isLocalPlayableMedia = (localURL != nil && (visual.category == .video || visual.category == .audio))
        let isInteractivePreview = isLocalImage || isLocalPlayableMedia
        let hairline = HandworkStyle.hairline(scale)

        return HandworkCard(padding: 11.5) {
            HStack(spacing: 11) {
                Group {
                    if isInteractivePreview, let validURL = localURL {
                        Button {
                            openLocalFilePreview(record: record, fileURL: validURL, isImage: isLocalImage)
                        } label: {
                            historyRowMainContent(
                                record: record,
                                localURL: localURL,
                                visual: visual,
                                isLocalImage: isLocalImage,
                                isLocalPlayableMedia: isLocalPlayableMedia
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        historyRowMainContent(
                            record: record,
                            localURL: localURL,
                            visual: visual,
                            isLocalImage: false,
                            isLocalPlayableMedia: false
                        )
                    }
                }

                HStack(spacing: 4) {
                    if let localURL {
                        ShareLink(item: localURL) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .frame(width: 32, height: 32)
                                .background(HandworkStyle.softAccent, in: Circle())
                        }
                        .accessibilityLabel("分享 \(record.fileName)")
                    }

                    Menu {
                        if isInteractivePreview, let validURL = localURL {
                            Button {
                                openLocalFilePreview(record: record, fileURL: validURL, isImage: isLocalImage)
                            } label: {
                                Label(
                                    isLocalImage ? "查看高清原图" : "播放音视频",
                                    systemImage: isLocalImage ? "photo" : "play.circle"
                                )
                            }
                        }

                        if let localURL {
                            ShareLink(item: localURL) {
                                Label("导出或分享", systemImage: "square.and.arrow.up")
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.2)) {
                                viewModel.deleteTransferHistoryRecord(record)
                            }
                        } label: {
                            Label("删除记录", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                }
            }
        }
        .contextMenu {
            if isInteractivePreview, let validURL = localURL {
                Button {
                    openLocalFilePreview(record: record, fileURL: validURL, isImage: isLocalImage)
                } label: {
                    Label(isLocalImage ? "查看原图" : "播放媒体", systemImage: isLocalImage ? "photo" : "play.fill")
                }
            }
            Button(role: .destructive) {
                viewModel.deleteTransferHistoryRecord(record)
            } label: {
                Label("删除记录", systemImage: "trash")
            }
        }
        .overlay(alignment: .bottom) {
            let _ = hairline
        }
    }

    private func historyRowMainContent(
        record: TransferHistoryRecord,
        localURL: URL?,
        visual: TransferFileVisualDescriptor,
        isLocalImage: Bool,
        isLocalPlayableMedia: Bool
    ) -> some View {
        HStack(spacing: 11) {
            if isLocalImage, let validURL = localURL {
                LocalDownsampledThumbnailView(
                    fileURL: validURL,
                    size: 44,
                    cornerRadius: 10
                )
            } else if isLocalPlayableMedia {
                ZStack(alignment: .bottomTrailing) {
                    HandworkIconTile(
                        symbol: visual.symbol,
                        size: 44,
                        cornerRadius: 10,
                        symbolSize: 18,
                        customFill: visual.fill,
                        customInk: visual.ink
                    )

                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(visual.ink, in: Circle())
                        .offset(x: 2, y: 2)
                }
            } else {
                HandworkIconTile(
                    symbol: visual.symbol,
                    size: 44,
                    cornerRadius: 10,
                    symbolSize: 18,
                    customFill: visual.fill,
                    customInk: visual.ink
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(record.fileName)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    Text(record.direction == .download ? "收到" : "发出")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(record.direction == .download ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)

                    Text("·")
                        .foregroundStyle(HandworkStyle.textTertiary)

                    Text(PuarFormatters.formatBytes(record.sizeBytes))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)

                    Text("·")
                        .foregroundStyle(HandworkStyle.textTertiary)

                    Text(Self.formatTimestampMillis(record.completedAtMillis))
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 2)
        }
        .contentShape(Rectangle())
    }

    // ─── 六、整体悬浮 28pt 大胶囊快传坞（375pt iPhone SE 绝不换行挤压）

    private var bottomTransferActionDock: some View {
        let dockShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let hairline = HandworkStyle.hairline(scale)

        return HStack(spacing: 6) {
            PhotosPicker(
                selection: $selectedPhotoItems,
                maxSelectionCount: 30,
                matching: .any(of: [.images, .videos])
            ) {
                TransferDockPhotoButtonLabel()
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showFileImporter = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("文件")
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(HandworkStyle.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(HandworkStyle.softFill.opacity(0.65), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showQuickTextSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("发文字")
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(HandworkStyle.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(HandworkStyle.softFill.opacity(0.65), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .background {
            dockShape
                .fill(HandworkStyle.surface)
                .shadow(
                    color: scheme == .dark ? .black.opacity(0.35) : .black.opacity(0.085),
                    radius: 16,
                    y: 4
                )
        }
        .overlay {
            if scheme == .dark {
                dockShape
                    .strokeBorder(Color.white.opacity(0.075), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // ─── 七、媒体选择与预览辅助

    private func openLocalFilePreview(record: TransferHistoryRecord, fileURL: URL, isImage: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let item = LocalMediaPreviewItem(
            id: record.id,
            title: record.fileName,
            fileURL: fileURL,
            sizeBytes: record.sizeBytes
        )
        if isImage {
            activeLightboxItem = item
        } else {
            activeVideoAudioItem = item
        }
    }

    private func handlePickedPhotoVideoItems(_ newItems: [PhotosPickerItem]) {
        guard !newItems.isEmpty else { return }
        let pickedBatch = newItems
        selectedPhotoItems = []
        Task {
            var stagedFiles: [(fileURL: URL, displayName: String, deleteAfterUpload: Bool)] = []
            for item in pickedBatch {
                if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
                    stagedFiles.append((temp.fileURL, temp.originalFileName, true))
                }
            }
            viewModel.enqueueUploadFiles(stagedFiles)
        }
    }

    private func handleImportedDocumentURLs(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, !urls.isEmpty else { return }
        let stagingFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PuarDocPicker", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingFolder, withIntermediateDirectories: true)

        var stagedFiles: [(fileURL: URL, displayName: String, deleteAfterUpload: Bool)] = []
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            let safeName = PuarFormatters.sanitizeFileName(url.lastPathComponent)
            let localCopyURL = stagingFolder.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
            if (try? FileManager.default.copyItem(at: url, to: localCopyURL)) != nil {
                stagedFiles.append((localCopyURL, safeName, true))
            }
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        viewModel.enqueueUploadFiles(stagedFiles)
    }

    private static func formatTimestampMillis(_ millis: Int64) -> String {
        guard millis > 0 else { return "刚刚" }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let calendar = Calendar.current
        let formatter = DateFormatter()
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "今天 HH:mm"
        } else if calendar.isDateInYesterday(date) {
            formatter.dateFormat = "昨天 HH:mm"
        } else {
            formatter.dateFormat = "MM-dd HH:mm"
        }
        return formatter.string(from: date)
    }
}

// ─── 八、独立值类型照片按钮标签（严格满足 Swift 6 PhotosPicker 并发合规）

/// 快传底栏「照片视频」主题色胶囊标签视图。
private struct TransferDockPhotoButtonLabel: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 13.5, weight: .semibold))
            Text("照片视频")
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(HandworkStyle.onAccent)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(
            LinearGradient(
                colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: Capsule()
        )
    }
}

// ─── 九、极简「发一段文字给电脑」弹窗

/// 轻盈直观的文字速发弹窗（支持一键粘贴系统剪贴板并发送）。
private struct QuickTextSendSheet: View {
    let peerName: String
    let onSend: (String) -> Void
    let onEmptyClipboardNotice: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale

    @State private var draftText = ""
    @FocusState private var isFocused: Bool

    private var trimmedText: String {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let shape = HandworkStyle.shape(12)

        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextField(
                    "输入或粘贴文本、链接、验证码，立即发送到 \(peerName)…",
                    text: $draftText,
                    axis: .vertical
                )
                .font(.system(size: 15))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(5...10)
                .focused($isFocused)
                .padding(12)
                .frame(minHeight: 120, alignment: .topLeading)
                .background(HandworkStyle.surface, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isFocused ? HandworkStyle.accent.opacity(0.75) : HandworkStyle.stroke,
                        lineWidth: isFocused ? 1.2 : HandworkStyle.hairline(scale)
                    )
                    .allowsHitTesting(false)
                }

                HStack(spacing: 10) {
                    Button {
                        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !clip.isEmpty else {
                            onEmptyClipboardNotice()
                            return
                        }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onSend(clip)
                        dismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("粘贴剪贴板并发送")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())

                    Spacer(minLength: 4)

                    Button {
                        guard !trimmedText.isEmpty else { return }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onSend(trimmedText)
                        dismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("发送")
                        }
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .disabled(trimmedText.isEmpty)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle("发一段文字给电脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            .onAppear {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    isFocused = true
                }
            }
        }
        .presentationDetents([.height(290), .medium])
        .presentationDragIndicator(.visible)
    }
}

// ─── 十、收发筛选枚举与文件类型语义映射

private enum TransferTimelineFilter: String, CaseIterable, Hashable {
    case all
    case received
    case sent
}

private enum TransferFileCategory: Sendable {
    case image
    case video
    case audio
    case archive
    case pdf
    case codeAndDoc
    case other
}

private struct TransferFileVisualDescriptor {
    let category: TransferFileCategory
    let symbol: String
    let typeLabel: String
    let ink: Color
    let fill: Color
}

@MainActor
private enum TransferFileVisuals {
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "bmp"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm"
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus"
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg"
    ]
    private static let codeExtensions: Set<String> = [
        "swift", "js", "ts", "tsx", "jsx", "py", "go", "rs", "java", "kt", "c", "cpp", "h", "html", "css", "json", "yaml", "yml", "toml", "sh", "sql"
    ]
    private static let docExtensions: Set<String> = [
        "md", "markdown", "txt", "rtf", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "pages", "numbers", "key"
    ]

    static func describe(fileName: String) -> TransferFileVisualDescriptor {
        let ext = (fileName as NSString).pathExtension.lowercased()

        if imageExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .image,
                symbol: "photo.fill",
                typeLabel: "图片",
                ink: HandworkStyle.Clip.imageInk,
                fill: HandworkStyle.Clip.imageTint
            )
        }
        if videoExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .video,
                symbol: "film.fill",
                typeLabel: "视频",
                ink: HandworkStyle.Clip.imageInk,
                fill: HandworkStyle.Clip.imageTint
            )
        }
        if ext == "pdf" {
            return TransferFileVisualDescriptor(
                category: .pdf,
                symbol: "doc.richtext.fill",
                typeLabel: "PDF 文档",
                ink: HandworkStyle.dynamicColor(light: 0xB83E72, dark: 0xF49AC1),
                fill: HandworkStyle.dynamicColor(light: 0xFCEEF4, dark: 0x3A212D)
            )
        }
        if archiveExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .archive,
                symbol: "doc.zipper",
                typeLabel: "压缩归档",
                ink: HandworkStyle.Clip.violetInk,
                fill: HandworkStyle.Clip.violetTint
            )
        }
        if audioExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .audio,
                symbol: "waveform",
                typeLabel: "音频",
                ink: HandworkStyle.dynamicColor(light: 0x1F5FAF, dark: 0x8CC2FF),
                fill: HandworkStyle.dynamicColor(light: 0xEAF3FE, dark: 0x1E2D40)
            )
        }
        if codeExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .codeAndDoc,
                symbol: "chevron.left.forwardslash.chevron.right",
                typeLabel: "代码文件",
                ink: HandworkStyle.Clip.snippetInk,
                fill: HandworkStyle.Clip.snippetTint
            )
        }
        if docExtensions.contains(ext) {
            return TransferFileVisualDescriptor(
                category: .codeAndDoc,
                symbol: "doc.text.fill",
                typeLabel: "文档资料",
                ink: HandworkStyle.Clip.snippetInk,
                fill: HandworkStyle.Clip.snippetTint
            )
        }
        return TransferFileVisualDescriptor(
            category: .other,
            symbol: "doc.fill",
            typeLabel: ext.isEmpty ? "通用文件" : "\(ext.uppercased()) 文件",
            ink: HandworkStyle.textSecondary,
            fill: HandworkStyle.softFill
        )
    }
}

// ─── 十一、本地原图降采样小缩略图组件

/// 基于系统图像源按需降采样生成 44pt 高清圆角缩略图（完全满足 Swift 6 严格并发安全）。
private struct LocalDownsampledThumbnailView: View {
    let fileURL: URL
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 10

    @State private var thumbnail: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let maxPixel = max(96, Int(size * max(scale, 2.0)))

        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else {
                HandworkIconTile(
                    symbol: "photo.fill",
                    tone: .media,
                    size: size,
                    cornerRadius: cornerRadius,
                    symbolSize: 18
                )
            }
        }
        .frame(width: size, height: size)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
        .task(id: fileURL) {
            let targetURL = fileURL
            let cgImg = await Task.detached(priority: .utility) { () -> CGImage? in
                Self.makeDownsampledCGImage(at: targetURL, maxPixelSize: maxPixel)
            }.value
            if let cgImg {
                thumbnail = UIImage(cgImage: cgImg)
            }
        }
    }

    private nonisolated static func makeDownsampledCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }
}

// ─── 十二、本地音视频播放器弹窗与电脑待收文件在线预览弹窗

private struct LocalMediaPreviewItem: Identifiable, Sendable {
    let id: String
    let title: String
    let fileURL: URL
    let sizeBytes: Int64
}

private struct LocalMediaPlayerSheet: View {
    let item: LocalMediaPreviewItem
    let onClose: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black)

                    if let player {
                        VideoPlayer(player: player)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)

                HandworkCard(padding: 13) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text("已保存 · \(PuarFormatters.formatBytes(item.sizeBytes))")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }

                        Spacer(minLength: 8)

                        ShareLink(item: item.fileURL) {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("导出分享")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.onAccent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(HandworkStyle.accent, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                        }
                    }
                }
            }
            .padding(16)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", action: onClose)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
            .onAppear {
                let instance = AVPlayer(url: item.fileURL)
                player = instance
                instance.play()
            }
            .onDisappear {
                player?.pause()
                player = nil
            }
        }
    }
}

private struct OutboxOnlinePreviewSheet: View {
    let item: OutboxFileItem
    let previewURL: URL
    let onDownload: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var imageScale: CGFloat = 1.0
    @State private var lastImageScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if item.isImage {
                    ZStack {
                        HandworkStyle.shape(16)
                            .fill(HandworkStyle.surface)

                        AsyncImage(url: previewURL) { phase in
                            switch phase {
                            case let .success(image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .scaleEffect(imageScale)
                                    .onTapGesture(count: 2) {
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                            if imageScale > 1.05 {
                                                imageScale = 1.0
                                                lastImageScale = 1.0
                                            } else {
                                                imageScale = 2.2
                                                lastImageScale = 2.2
                                            }
                                        }
                                    }
                                    .gesture(
                                        MagnificationGesture()
                                            .onChanged { value in
                                                imageScale = min(4.5, max(1.0, lastImageScale * value))
                                            }
                                            .onEnded { _ in
                                                lastImageScale = imageScale
                                            }
                                    )
                                    .padding(8)
                            case .failure:
                                HandworkEmptyState(
                                    symbol: "photo.badge.exclamationmark",
                                    title: "图片预览加载失败",
                                    detail: "可直接点击下方按钮将原文件接收至本机查看。"
                                )
                            default:
                                VStack(spacing: 10) {
                                    ProgressView()
                                        .tint(HandworkStyle.accent)
                                    Text("正在从电脑加载高清预览…")
                                        .font(HandworkStyle.caption)
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(HandworkStyle.shape(16))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black)

                        if let player {
                            VideoPlayer(player: player)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        } else {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
                    .onAppear {
                        let instance = AVPlayer(url: previewURL)
                        player = instance
                        instance.play()
                    }
                    .onDisappear {
                        player?.pause()
                        player = nil
                    }
                }

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onDownload()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("接收并保存到手机（\(PuarFormatters.formatBytes(item.size))）")
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(HandworkPrimaryButtonStyle())
            }
            .padding(16)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle(item.fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
        }
    }
}
