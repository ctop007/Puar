import AVKit
import ImageIO
import PhotosUI
import PuarShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// ─── 一、快传主工作台视图

/// 局域网双向高速流式快传核心工作台。
struct TransferTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    let onOpenPairing: () -> Void

    @Bindable private var themeManager = HandworkThemeManager.shared
    @Environment(\.displayScale) private var scale

    // 四维投送矩阵与闪传便签状态
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var isQuickNoteExpanded = false
    @State private var quickText = ""
    @FocusState private var isQuickTextFocused: Bool

    // 收发动态分段筛选状态
    @State private var timelineFilter: TransferTimelineFilter = .all

    // 在线与本地媒体预览弹窗状态
    @State private var previewingOutboxItem: OutboxFileItem?
    @State private var activeLightboxItem: LocalMediaPreviewItem?
    @State private var activeVideoAudioItem: LocalMediaPreviewItem?

    var body: some View {
        // 订阅动态品牌主题色变更以实时刷新界面色调
        let _ = themeManager.accentRGB

        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                // ① 顶部跨端设备状态横幅
                crossDeviceStatusBanner

                // ② 四维便当盒投送矩阵与沉浸式闪传便签卡
                bentoSendMatrixSection

                if isQuickNoteExpanded {
                    quickTextComposerCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // ③ 实时传输队列与电脑待收收件箱
                if !viewModel.transferJobs.isEmpty {
                    activeTransferQueueSection
                }

                if shouldDisplayOutboxSection {
                    macOutboxSection
                }

                // ④ 收发动态时间线与本地文件直接预览导出
                transferTimelineSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(HandworkStyle.canvas)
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

    // ─── 二、顶部跨端设备状态横幅

    @ViewBuilder
    private var crossDeviceStatusBanner: some View {
        let hairline = HandworkStyle.hairline(scale)

        if case let .connected(comp, host, port) = viewModel.connectionState {
            // 已连接状态：紧凑展示电脑名称、局域网地址、直传目录与设置同步快捷入口
            let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
            HStack(spacing: 11) {
                HandworkIconTile(
                    symbol: "laptopcomputer.and.iphone",
                    tone: .accent,
                    size: 42,
                    cornerRadius: 11,
                    symbolSize: 17,
                    customFill: HandworkStyle.surface.opacity(0.92)
                )

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        Text(comp.deviceName)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)

                        HandworkBadge(
                            text: "直传至 \(comp.saveDirName)",
                            icon: "folder.fill",
                            tone: .accent
                        )
                    }

                    Text("\(host):\(port) · 局域网原画流式直通")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button {
                        viewModel.triggerManualFullSync()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 30, height: 30)
                            .background(HandworkStyle.surface.opacity(0.88), in: HandworkStyle.shape(8))
                            .overlay {
                                HandworkStyle.shape(8)
                                    .strokeBorder(HandworkStyle.accent.opacity(0.25), lineWidth: hairline)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("立即全量同步并刷新待收文件")

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenPairing()
                    } label: {
                        Text("设置")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                }
            }
            .padding(13)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [
                            HandworkStyle.softAccent.opacity(0.88),
                            HandworkStyle.surface
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                shape.strokeBorder(HandworkStyle.accent.opacity(0.32), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        } else if let nearbyMac = viewModel.discoveredComputers.first {
            // 未连接但嗅探到附近在线电脑：直接展示设备名称与一键去连接入口
            let extraCount = viewModel.discoveredComputers.count - 1
            HandworkCard(
                padding: 13,
                fill: HandworkStyle.surface,
                stroke: HandworkStyle.accent.opacity(0.34)
            ) {
                HStack(spacing: 11) {
                    HandworkIconTile(
                        symbol: "desktopcomputer",
                        tone: .accent,
                        size: 40,
                        cornerRadius: 11,
                        symbolSize: 17
                    )

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(
                            extraCount > 0
                                ? "发现附近 Mac：\(nearbyMac.deviceName) 等 \(extraCount + 1) 台"
                                : "发现附近 Mac：\(nearbyMac.deviceName)"
                        )
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                        Text("\(nearbyMac.host):\(nearbyMac.port) 在线待命 · 轻点一键连接互传")
                            .font(.system(size: 11.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenPairing()
                    } label: {
                        Text("去连接")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                }
            }
        } else {
            // 未连接且暂无附近广播：展示温润状态引导横幅一键唤起扫码绑定
            let bannerMeta = disconnectedBannerCopy(for: viewModel.connectionState)
            HandworkCard(padding: 13) {
                HStack(spacing: 11) {
                    HandworkIconTile(
                        symbol: bannerMeta.symbol,
                        tone: bannerMeta.tone,
                        size: 40,
                        cornerRadius: 11,
                        symbolSize: 17
                    )

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(bannerMeta.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)

                        Text(bannerMeta.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenPairing()
                    } label: {
                        Text(bannerMeta.actionTitle)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                }
            }
        }
    }

    private func disconnectedBannerCopy(for state: PuarConnectionState) -> (
        symbol: String,
        tone: HandworkTone,
        title: String,
        subtitle: String,
        actionTitle: String
    ) {
        switch state {
        case let .searching(paired, _):
            return (
                "dot.radiowaves.left.and.right",
                .warning,
                "正在自动寻找「\(paired.deviceName)」",
                "同一无线局域网下电脑开启快传后将自动无感连接",
                "连接设置"
            )
        case let .verifying(paired, host):
            return (
                "lock.shield.fill",
                .accent,
                "正在与「\(paired.deviceName)」免密握手",
                "正在校验节点 \(host) 安全访问凭证…",
                "查看状态"
            )
        case .paused:
            return (
                "pause.circle.fill",
                .neutral,
                "同网自动连接已暂停",
                "恢复连接后即可向电脑满速直传原图与大文件",
                "去恢复"
            )
        case let .authRevoked(prev, _):
            return (
                "exclamationmark.shield.fill",
                .danger,
                "「\(prev.deviceName)」信任凭证已失效",
                "请重新扫码完成一次信任绑定",
                "重新绑定"
            )
        case .unpaired, .connected:
            return (
                "qrcode.viewfinder",
                .accent,
                "连接 Mac 开启局域网满速快传",
                "一次扫码永久信任，原图与 4K 视频零压缩直达电脑",
                "扫码绑定"
            )
        }
    }

    // ─── 三、四维便当盒投送矩阵与沉浸式多行便签投送卡

    private var bentoSendMatrixSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 11),
            GridItem(.flexible(), spacing: 11)
        ]

        return LazyVGrid(columns: columns, spacing: 11) {
            // 卡片一：照片与原画视频
            PhotosPicker(
                selection: $selectedPhotoItems,
                maxSelectionCount: 30,
                matching: .any(of: [.images, .videos])
            ) {
                BentoActionCardView(
                    symbol: "photo.on.rectangle.angled",
                    tone: .accent,
                    cornerTag: "最多 30 项",
                    title: "照片与原画视频",
                    subtitle: "原图 / 4K 视频流式直传"
                )
            }
            .buttonStyle(.plain)

            // 卡片二：任意文件与文档
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showFileImporter = true
            } label: {
                BentoActionCardView(
                    symbol: "folder.fill",
                    tone: .link,
                    cornerTag: "系统文件",
                    title: "任意文件与文档",
                    subtitle: "PDF / 压缩包 / 任意大文件"
                )
            }
            .buttonStyle(.plain)

            // 卡片三：投送本机剪贴板
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.pushCurrentSystemPasteboard()
            } label: {
                BentoActionCardView(
                    symbol: "doc.on.clipboard.fill",
                    tone: .media,
                    cornerTag: "一键秒投",
                    title: "投送本机剪贴板",
                    subtitle: "读取系统图文秒发电脑"
                )
            }
            .buttonStyle(.plain)

            // 卡片四：闪传文字与链接
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    isQuickNoteExpanded.toggle()
                }
                if isQuickNoteExpanded {
                    isQuickTextFocused = true
                } else {
                    isQuickTextFocused = false
                }
            } label: {
                BentoActionCardView(
                    symbol: "paperplane.fill",
                    tone: .violet,
                    cornerTag: isQuickNoteExpanded ? "收起便签" : "展开便签",
                    title: "闪传文字 / 链接",
                    subtitle: "长文本 / 网址直达电脑",
                    highlightedStroke: isQuickNoteExpanded ? HandworkStyle.Clip.violetInk.opacity(0.45) : nil
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// 沉浸式多行便签投送卡（点击「闪传文字 / 链接」平滑展开）。
    private var quickTextComposerCard: some View {
        let fieldShape = HandworkStyle.shape(HandworkStyle.Radius.field)
        let hairline = HandworkStyle.hairline(scale)
        let trimmedText = quickText.trimmingCharacters(in: .whitespacesAndNewlines)

        return HandworkCard(
            padding: 14,
            elevated: true,
            stroke: HandworkStyle.Clip.violetInk.opacity(0.32)
        ) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    HandworkBadge(
                        text: "闪传文字与链接便签",
                        icon: "paperplane.fill",
                        tone: .violet
                    )

                    if !trimmedText.isEmpty {
                        Text("\(trimmedText.count) 字符")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }

                    Spacer()

                    Button {
                        isQuickTextFocused = false
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            isQuickNoteExpanded = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起闪传文字便签卡")
                }

                // 柔和无框多行输入区
                TextField(
                    "输入或粘贴长文本、网址链接、代码片段，发送后直达电脑剪贴板…",
                    text: $quickText,
                    axis: .vertical
                )
                .font(.system(size: 14))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(4...9)
                .focused($isQuickTextFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(HandworkStyle.canvas, in: fieldShape)
                .overlay {
                    fieldShape.strokeBorder(
                        isQuickTextFocused ? HandworkStyle.Clip.violetInk.opacity(0.75) : HandworkStyle.stroke,
                        lineWidth: isQuickTextFocused ? 1.25 : hairline
                    )
                    .allowsHitTesting(false)
                }

                // 底部快捷操作栏：粘贴并发送、清空、立即发送
                HStack(spacing: 8) {
                    Button {
                        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !clip.isEmpty else {
                            viewModel.showToast("当前系统剪贴板暂无文本内容")
                            return
                        }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.sendQuickText(clip)
                    } label: {
                        HStack(spacing: 4.5) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("粘贴并发送")
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))

                    if !quickText.isEmpty {
                        Button("清空") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            quickText = ""
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    }

                    Spacer(minLength: 4)

                    Button {
                        guard !trimmedText.isEmpty else { return }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        let payload = trimmedText
                        quickText = ""
                        isQuickTextFocused = false
                        viewModel.sendQuickText(payload)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("立即发送")
                        }
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                    .disabled(trimmedText.isEmpty)
                }
            }
        }
    }

    // ─── 四、实时传输队列与电脑待收收件箱

    private var activeTransferQueueSection: some View {
        let hasFinishedJobs = viewModel.transferJobs.contains {
            $0.status == .completed || $0.status == .failed
        }

        return VStack(alignment: .leading, spacing: 10) {
            HandworkSectionHeader(
                title: "实时传输队列",
                count: viewModel.transferJobs.count
            ) {
                if hasFinishedJobs {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.2)) {
                            viewModel.clearFinishedTransferJobs()
                        }
                    } label: {
                        Text("清除已完成")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                }
            }

            VStack(spacing: 9) {
                ForEach(viewModel.transferJobs) { job in
                    transferJobCard(job)
                }
            }
        }
    }

    private func transferJobCard(_ job: TransferJobItem) -> some View {
        let isFailed = (job.status == .failed)
        let isUpload = (job.direction == .upload)
        let tone: HandworkTone = isFailed ? .danger : (isUpload ? .accent : .link)
        let symbol = isFailed
            ? "exclamationmark.triangle.fill"
            : (isUpload ? "arrow.up.doc.fill" : "arrow.down.doc.fill")

        return HandworkCard(
            padding: 13,
            stroke: isFailed ? HandworkStyle.danger.opacity(0.32) : nil
        ) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    HandworkIconTile(
                        symbol: symbol,
                        tone: tone,
                        size: 36,
                        cornerRadius: 10,
                        symbolSize: 15
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.fileName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(
                            job.errorMessage
                                ?? "\(isUpload ? "上传" : "接收") · \(PuarFormatters.formatBytes(job.transferredBytes)) / \(PuarFormatters.formatBytes(job.totalBytes))"
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(isFailed ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if job.status == .completed,
                       job.direction == .download,
                       let localURL = job.localFileURL,
                       FileManager.default.fileExists(atPath: localURL.path) {
                        ShareLink(item: localURL) {
                            HandworkBadge(
                                text: "导出分享",
                                icon: "square.and.arrow.up",
                                tone: .accent
                            )
                        }
                    } else {
                        HandworkBadge(
                            text: jobBadgeText(for: job),
                            tone: jobBadgeTone(for: job),
                            dot: job.status == .running
                        )
                    }
                }

                // 平滑圆角进度条
                GeometryReader { proxy in
                    let clamped = min(1.0, max(0.0, job.progress))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(HandworkStyle.softFill)
                        Capsule()
                            .fill(isFailed ? HandworkStyle.danger : HandworkStyle.accent)
                            .frame(width: max(6, proxy.size.width * clamped))
                    }
                }
                .frame(height: 5.5)
                .animation(.easeOut(duration: 0.2), value: job.progress)
            }
        }
    }

    private func jobBadgeText(for job: TransferJobItem) -> String {
        switch job.status {
        case .queued:
            return "排队中"
        case .running:
            return PuarFormatters.formatSpeed(job.bytesPerSecond)
        case .completed:
            return "已完成"
        case .failed:
            return "传输失败"
        }
    }

    private func jobBadgeTone(for job: TransferJobItem) -> HandworkTone {
        switch job.status {
        case .queued:
            return .neutral
        case .running, .completed:
            return .accent
        case .failed:
            return .danger
        }
    }

    private var shouldDisplayOutboxSection: Bool {
        if !viewModel.outboxItems.isEmpty { return true }
        if case .connected = viewModel.connectionState { return true }
        return false
    }

    /// 电脑待收收件箱区域（支持单文件预览接收、一键刷新与多文件打包归档下载）。
    private var macOutboxSection: some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text("电脑待收收件箱")
                                .font(HandworkStyle.sectionTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)

                            if !viewModel.outboxItems.isEmpty {
                                HandworkBadge(
                                    text: "\(viewModel.outboxItems.count)",
                                    tone: .accent
                                )
                            }
                        }

                        Text("电脑投送至手机的待收文件，支持在线预览与归档接收")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer(minLength: 4)

                    if viewModel.outboxItems.count > 1 {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            viewModel.downloadAllOutboxAsArchive()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.zipper")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("打包 ZIP 接收")
                            }
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task {
                            await viewModel.refreshOutbox(silent: false)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 30, height: 30)
                            .background(HandworkStyle.softAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("刷新电脑待收收件箱")
                }

                if viewModel.outboxItems.isEmpty {
                    HStack(spacing: 10) {
                        HandworkIconTile(
                            symbol: "tray",
                            tone: .neutral,
                            size: 36,
                            cornerRadius: 10,
                            symbolSize: 15.5
                        )

                        Text("当前暂无电脑待发文件 · 在电脑端拖入文件即可在此预览或一键接收")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(11))
                } else {
                    VStack(spacing: 9) {
                        ForEach(viewModel.outboxItems) { item in
                            outboxItemRow(item)
                        }
                    }
                }
            }
        }
    }

    private func outboxItemRow(_ item: OutboxFileItem) -> some View {
        let visual = TransferFileVisuals.describe(fileName: item.fileName)
        let rowShape = HandworkStyle.shape(12)
        let hairline = HandworkStyle.hairline(scale)

        return HStack(spacing: 10) {
            // 左侧与标题主体区：若支持在线媒体预览，轻点即可打开预览页
            Group {
                if item.isMediaPreviewable {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        previewingOutboxItem = item
                    } label: {
                        outboxItemLeadingInfo(item: item, visual: visual)
                    }
                    .buttonStyle(.plain)
                } else {
                    outboxItemLeadingInfo(item: item, visual: visual)
                }
            }

            // 右侧独立预览与接收操作区
            HStack(spacing: 6) {
                if item.isMediaPreviewable {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        previewingOutboxItem = item
                    } label: {
                        Image(systemName: "eye")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(HandworkStyle.surface, in: HandworkStyle.shape(8))
                            .overlay {
                                HandworkStyle.shape(8)
                                    .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("在线预览 \(item.fileName)")
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.downloadOutboxItem(item)
                } label: {
                    Text("接收")
                }
                .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
            }
        }
        .padding(10.5)
        .background(HandworkStyle.canvas, in: rowShape)
        .overlay {
            rowShape.strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                .allowsHitTesting(false)
        }
    }

    private func outboxItemLeadingInfo(item: OutboxFileItem, visual: TransferFileVisualDescriptor) -> some View {
        HStack(spacing: 11) {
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
                            size: 44,
                            cornerRadius: 10,
                            symbolSize: 18,
                            customFill: visual.fill,
                            customInk: visual.ink
                        )
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(HandworkStyle.shape(10))
                .overlay {
                    HandworkStyle.shape(10)
                        .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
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
                Text(item.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    Text("\(PuarFormatters.formatBytes(item.size)) · \(visual.typeLabel)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textSecondary)

                    if item.isMediaPreviewable {
                        Text("可预览")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(HandworkStyle.softAccent, in: Capsule())
                    }
                }
            }

            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
    }

    // ─── 五、收发动态时间线与本地已收文件直接预览导出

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

    private var transferTimelineSection: some View {
        let allCount = viewModel.transferHistory.count
        let receivedCount = receivedHistoryRecords.count
        let sentCount = sentHistoryRecords.count

        return VStack(alignment: .leading, spacing: 11) {
            HandworkSectionHeader(
                title: "收发动态",
                count: allCount > 0 ? allCount : nil,
                subtitle: "轻点已接收的图片或音视频可直接原画预览与导出"
            ) {
                if !viewModel.transferHistory.isEmpty {
                    Menu {
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            viewModel.clearAllTransferHistory()
                        } label: {
                            Label("确认清空全部收发记录", systemImage: "trash")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .semibold))
                            Text("清空历史")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 5.5)
                        .background(HandworkStyle.surface, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
                        }
                    }
                }
            }

            // 带实时数字计数胶囊的弹性分段切换器
            HandworkSegmentedPicker(
                options: [
                    .init(value: TransferTimelineFilter.all, title: "全部动态", count: allCount),
                    .init(value: TransferTimelineFilter.received, title: "已接收", count: receivedCount),
                    .init(value: TransferTimelineFilter.sent, title: "已发送", count: sentCount)
                ],
                selection: $timelineFilter,
                title: "收发动态分类切换"
            )

            if filteredTimelineRecords.isEmpty {
                HandworkCard(padding: 16) {
                    timelineEmptyStateView
                }
            } else {
                VStack(spacing: 9) {
                    ForEach(filteredTimelineRecords) { record in
                        historyRecordCard(record)
                    }
                }
            }
        }
    }

    private var timelineEmptyStateView: some View {
        switch timelineFilter {
        case .all:
            HandworkEmptyState(
                symbol: "arrow.left.arrow.right.circle",
                title: "暂无跨端收发动态",
                detail: "从上方四维投送矩阵选择相册原图、4K 视频或任意文档，即可满速直传至电脑。"
            )
        case .received:
            HandworkEmptyState(
                symbol: "tray.and.arrow.down",
                title: "暂无已接收文件",
                detail: "在电脑端将文件拖入快传窗口后，接收到的图片、音视频与文档都会保存在此处供随时预览分享。"
            )
        case .sent:
            HandworkEmptyState(
                symbol: "paperplane",
                title: "暂无已发送记录",
                detail: "向电脑发送照片、文档或剪贴板内容后，传输记录会实时呈现在这里。"
            )
        }
    }

    private func historyRecordCard(_ record: TransferHistoryRecord) -> some View {
        let localURL = viewModel.resolvedReceivedFileURL(for: record)
        let visual = TransferFileVisuals.describe(fileName: record.fileName)
        let isLocalImage = (localURL != nil && visual.category == .image)
        let isLocalPlayableMedia = (localURL != nil && (visual.category == .video || visual.category == .audio))
        let isInteractivePreview = isLocalImage || isLocalPlayableMedia
        let hairline = HandworkStyle.hairline(scale)

        return HandworkCard(padding: 12) {
            HStack(spacing: 10) {
                // 左侧缩略图与文件名主体区域：若为本地存在的图片或音视频，点击直接弹出全屏灯箱或播放器
                Group {
                    if isInteractivePreview, let validURL = localURL {
                        Button {
                            openLocalFilePreview(
                                record: record,
                                fileURL: validURL,
                                isImage: isLocalImage
                            )
                        } label: {
                            historyRecordMainContent(
                                record: record,
                                localURL: localURL,
                                visual: visual,
                                isLocalImage: isLocalImage,
                                isLocalPlayableMedia: isLocalPlayableMedia
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        historyRecordMainContent(
                            record: record,
                            localURL: localURL,
                            visual: visual,
                            isLocalImage: false,
                            isLocalPlayableMedia: false
                        )
                    }
                }

                // 右侧独立分享导出与单条管理菜单
                HStack(spacing: 6) {
                    if let localURL {
                        ShareLink(item: localURL) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .frame(width: 32, height: 32)
                                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(9))
                                .overlay {
                                    HandworkStyle.shape(9)
                                        .strokeBorder(HandworkStyle.accent.opacity(0.24), lineWidth: hairline)
                                }
                        }
                        .accessibilityLabel("分享或导出 \(record.fileName)")
                    }

                    Menu {
                        if isInteractivePreview, let validURL = localURL {
                            Button {
                                openLocalFilePreview(
                                    record: record,
                                    fileURL: validURL,
                                    isImage: isLocalImage
                                )
                            } label: {
                                Label(
                                    isLocalImage ? "全屏缩放预览" : "播放音视频",
                                    systemImage: isLocalImage ? "arrow.up.left.and.arrow.down.right" : "play.circle"
                                )
                            }
                        }

                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.2)) {
                                viewModel.deleteTransferHistoryRecord(record)
                            }
                        } label: {
                            Label("删除此条记录", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("管理记录 \(record.fileName)")
                }
            }
        }
        .contextMenu {
            if isInteractivePreview, let validURL = localURL {
                Button {
                    openLocalFilePreview(
                        record: record,
                        fileURL: validURL,
                        isImage: isLocalImage
                    )
                } label: {
                    Label(
                        isLocalImage ? "全屏查看原图" : "播放媒体文件",
                        systemImage: isLocalImage ? "photo" : "play.fill"
                    )
                }
            }

            Button(role: .destructive) {
                viewModel.deleteTransferHistoryRecord(record)
            } label: {
                Label("删除此条记录", systemImage: "trash")
            }
        }
    }

    private func historyRecordMainContent(
        record: TransferHistoryRecord,
        localURL: URL?,
        visual: TransferFileVisualDescriptor,
        isLocalImage: Bool,
        isLocalPlayableMedia: Bool
    ) -> some View {
        HStack(spacing: 11) {
            // 左侧缩略图或彩色文件类型徽章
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

            // 中间标题与方向字节时间戳信息
            VStack(alignment: .leading, spacing: 3.5) {
                Text(record.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    HandworkBadge(
                        text: record.direction == .download ? "已接收" : "已发送",
                        tone: record.direction == .download ? .accent : .neutral
                    )

                    Text("\(record.peerDeviceName) · \(PuarFormatters.formatBytes(record.sizeBytes))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(Self.formatTimestampMillis(record.completedAtMillis))
                        .font(.system(size: 11))
                        .foregroundStyle(HandworkStyle.textTertiary)

                    if isLocalImage {
                        Text("轻点全屏缩放")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(HandworkStyle.inkAccent)
                    } else if isLocalPlayableMedia {
                        Text("轻点立即播放")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(HandworkStyle.inkAccent)
                    }
                }
            }

            Spacer(minLength: 2)
        }
        .contentShape(Rectangle())
    }

    private func openLocalFilePreview(
        record: TransferHistoryRecord,
        fileURL: URL,
        isImage: Bool
    ) {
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

    // ─── 六、相册与系统文件选择流式入队处理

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

// ─── 七、收发动态筛选枚举与彩色文件类型语义映射

/// 收发动态时间线分段选项。
private enum TransferTimelineFilter: String, CaseIterable, Hashable {
    case all
    case received
    case sent
}

/// 文件扩展名分类语义。
private enum TransferFileCategory: Sendable {
    case image
    case video
    case audio
    case archive
    case pdf
    case codeAndDoc
    case other
}

/// 彩色文件类型图标徽章视觉描述。
private struct TransferFileVisualDescriptor {
    let category: TransferFileCategory
    let symbol: String
    let typeLabel: String
    let ink: Color
    let fill: Color
}

/// 按文件扩展名生成高辨识度彩色图标徽章（视频琥珀色、压缩包靛紫色、便携文档玫红色、音频海蓝色、代码文档松绿色）。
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

// ─── 八、本地原图降采样小缩略图组件

/// 基于系统图像源按需降采样生成小尺寸高清缩略图（避免加载大图耗尽内存，完全满足严格并发安全）。
private struct LocalDownsampledThumbnailView: View {
    let fileURL: URL
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 10

    @State private var thumbnail: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(cornerRadius)
        let maxPixel = max(96, Int(size * max(scale, 2.0)))

        ZStack(alignment: .bottomTrailing) {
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

            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(3.5)
                .background(.black.opacity(0.55), in: Circle())
                .padding(2.5)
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

// ─── 九、本地音视频原生播放弹窗与电脑待收文件在线预览弹窗

/// 本地媒体预览数据载体。
private struct LocalMediaPreviewItem: Identifiable, Sendable {
    let id: String
    let title: String
    let fileURL: URL
    let sizeBytes: Int64
}

/// 已接收本地音视频原生播放弹窗（带文件名标题、自动启停播放器与系统分享入口）。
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

                            Text("本地已保存文件 · \(PuarFormatters.formatBytes(item.sizeBytes))")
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
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: item.fileURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        onClose()
                    }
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

/// 电脑待收收件箱文件在线预览弹窗（支持高清图片双指缩放查看与音视频在线流式播放）。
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

/// 便当盒四维投送矩阵单张动作卡片（独立值类型结构体，确保在相册选择器非隔离构建闭包中零并发警告）。
private struct BentoActionCardView: View {
    let symbol: String
    let tone: HandworkTone
    let cornerTag: String
    let title: String
    let subtitle: String
    var highlightedStroke: Color? = nil

    var body: some View {
        HandworkCard(
            padding: 14,
            stroke: highlightedStroke
        ) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top) {
                    HandworkIconTile(
                        symbol: symbol,
                        tone: tone,
                        size: 40,
                        cornerRadius: 11,
                        symbolSize: 17
                    )

                    Spacer(minLength: 4)

                    Text(cornerTag)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tone.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(tone.fill, in: Capsule())
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .contentShape(Rectangle())
        }
    }
}
