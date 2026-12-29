import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import PuarShared

/// 支持通过 `FileTransferable` 直接流式拷贝系统相册原图或 4K 原画视频到临时磁盘文件（零整文件内存占用）。
struct PickedMediaTempFile: Transferable {
    let fileURL: URL
    let originalFileName: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PuarPhotoPicker", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let rawName = received.file.lastPathComponent
            let safeName = PuarFormatters.sanitizeFileName(rawName)
            let dest = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMediaTempFile(fileURL: dest, originalFileName: safeName)
        }
    }
}

/// 双向高速流式文件快传页面。
struct TransferTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    let onOpenPairing: () -> Void

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var quickText = ""
    @State private var previewingOutboxItem: OutboxFileItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 发送文件、相册照片/原画视频与文字到电脑
                HandworkCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("发送到 Mac 电脑")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Text("流式分块直传，支持多选原图、4K 原画视频与任意大文件")
                                .font(.system(size: 12))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        HandworkBadge(text: "流式直传")
                    }
                    .padding(.bottom, 12)

                    HStack(spacing: 10) {
                        PhotosPicker(
                            selection: $selectedPhotoItems,
                            maxSelectionCount: 30,
                            matching: .any(of: [.images, .videos])
                        ) {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.on.rectangle.angled")
                                Text("相册照片 / 视频")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(HandworkTheme.pineAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(Color.white)
                        }

                        Button {
                            showFileImporter = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder")
                                Text("任意文件")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(HandworkTheme.pineAccent)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        TextField("输入链接或文字直达电脑剪贴板…", text: $quickText)
                            .font(.system(size: 13.5))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            let content = quickText
                            quickText = ""
                            viewModel.sendQuickText(content)
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .foregroundStyle(quickText.trimmingCharacters(in: .whitespaces).isEmpty ? HandworkTheme.inkSecondary : HandworkTheme.pineAccent)
                                .padding(9)
                                .background(HandworkTheme.subtleSurface, in: Circle())
                        }
                        .disabled(quickText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.top, 10)
                }

                // 2. 电脑发往手机的待收文件（Outbox）
                HandworkCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("电脑待发文件（Outbox）")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Text("支持缩略图、在线预览、流式单文件与批量归档下载")
                                .font(.system(size: 12))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        if viewModel.outboxItems.count > 1 {
                            Button("归档下载") {
                                viewModel.downloadAllOutboxAsArchive()
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkTheme.pineAccent)
                        }
                        Button {
                            Task { await viewModel.refreshOutbox(silent: false) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(HandworkTheme.pineAccent)
                        }
                    }
                    .padding(.bottom, 10)

                    if viewModel.outboxItems.isEmpty {
                        Text("当前暂无电脑待发文件。也可在其他 App 点击「分享 → 用 Puar 打开」直达快传。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkTheme.inkSecondary)
                    } else {
                        VStack(spacing: 9) {
                            ForEach(viewModel.outboxItems) { item in
                                outboxRow(item)
                            }
                        }
                    }
                }

                // 3. 实时传输队列
                if !viewModel.transferJobs.isEmpty {
                    Text("传输队列（\(viewModel.transferJobs.count)）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                        .padding(.horizontal, 4)

                    ForEach(viewModel.transferJobs) { job in
                        transferJobCard(job)
                    }
                }

                // 4. 最近传输历史记录
                if !viewModel.transferHistory.isEmpty {
                    Text("最近收发记录")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                        .padding(.horizontal, 4)

                    ForEach(viewModel.transferHistory.prefix(20)) { rec in
                        HandworkCard(padding: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.fileName)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(HandworkTheme.inkPrimary)
                                        .lineLimit(1)
                                    Text("\(rec.direction == .upload ? "发往" : "收自") \(rec.peerDeviceName) · \(PuarFormatters.formatBytes(rec.sizeBytes))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(HandworkTheme.inkSecondary)
                                }
                                Spacer()
                                if rec.direction == .download,
                                   let saved = rec.savedFileName {
                                    let localURL = viewModel.sharedStorage.receivedFilesDirURL.appendingPathComponent(saved)
                                    if FileManager.default.fileExists(atPath: localURL.path) {
                                        ShareLink(item: localURL) {
                                            HandworkBadge(text: "导出/分享")
                                        }
                                    } else {
                                        HandworkBadge(text: "已接收")
                                    }
                                } else {
                                    HandworkBadge(text: rec.direction == .upload ? "已发送" : "已接收")
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(HandworkTheme.canvasBackground)
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let picked = newItems
            selectedPhotoItems = []
            Task {
                var staged: [(fileURL: URL, displayName: String, deleteAfterUpload: Bool)] = []
                for item in picked {
                    if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
                        staged.append((temp.fileURL, temp.originalFileName, true))
                    }
                }
                viewModel.enqueueUploadFiles(staged)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result else { return }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PuarDocPicker", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var staged: [(fileURL: URL, displayName: String, deleteAfterUpload: Bool)] = []
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                let safeName = PuarFormatters.sanitizeFileName(url.lastPathComponent)
                let copyURL = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
                if (try? FileManager.default.copyItem(at: url, to: copyURL)) != nil {
                    staged.append((copyURL, safeName, true))
                }
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            viewModel.enqueueUploadFiles(staged)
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
    }

    private func outboxRow(_ item: OutboxFileItem) -> some View {
        HStack(spacing: 10) {
            if let thumbURL = viewModel.outboxThumbURL(for: item) {
                AsyncImage(url: thumbURL) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                    default:
                        Color.gray.opacity(0.15)
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture { previewingOutboxItem = item }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                    .lineLimit(1)
                Text("\(PuarFormatters.formatBytes(item.size)) · \(item.mimeType)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
            }
            Spacer()

            if item.isMediaPreviewable {
                Button {
                    previewingOutboxItem = item
                } label: {
                    Image(systemName: "eye")
                        .foregroundStyle(HandworkTheme.inkSecondary)
                }
            }

            Button("接收") {
                viewModel.downloadOutboxItem(item)
            }
            .buttonStyle(.borderedProminent)
            .tint(HandworkTheme.pineAccent)
            .controlSize(.small)
        }
        .padding(10)
        .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func transferJobCard(_ job: TransferJobItem) -> some View {
        HandworkCard(padding: 13) {
            HStack {
                Image(systemName: job.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(HandworkTheme.pineAccent)
                Text(job.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
                if job.status == .completed, job.direction == .download, let url = job.localFileURL {
                    ShareLink(item: url) {
                        HandworkBadge(text: "保存/分享")
                    }
                } else {
                    HandworkBadge(
                        text: {
                            switch job.status {
                            case .queued: "排队中"
                            case .running: PuarFormatters.formatSpeed(job.bytesPerSecond)
                            case .completed: "已完成"
                            case .failed: "失败"
                            }
                        }(),
                        background: job.status == .failed ? HandworkTheme.dangerRed.opacity(0.15) : HandworkTheme.pineSoft,
                        foreground: job.status == .failed ? HandworkTheme.dangerRed : HandworkTheme.pineAccent
                    )
                }
            }
            ProgressView(value: job.progress)
                .tint(HandworkTheme.pineAccent)
                .padding(.vertical, 6)
            Text(job.errorMessage ?? "\(PuarFormatters.formatBytes(job.transferredBytes)) / \(PuarFormatters.formatBytes(job.totalBytes))")
                .font(.system(size: 11.5))
                .foregroundStyle(job.errorMessage != nil ? HandworkTheme.dangerRed : HandworkTheme.inkSecondary)
        }
    }
}

/// 电脑待发媒体在线预览弹窗（`/api/outbox/preview/<id>`）。
private struct OutboxOnlinePreviewSheet: View {
    let item: OutboxFileItem
    let previewURL: URL
    let onDownload: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if item.isImage {
                    AsyncImage(url: previewURL) { phase in
                        switch phase {
                        case let .success(img):
                            img.resizable().scaledToFit()
                        case .failure:
                            Text("图片预览加载失败")
                        default:
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VideoPlayer(player: AVPlayer(url: previewURL))
                        .frame(maxWidth: .infinity, minHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }

                Button(action: onDownload) {
                    Text("下载并保存到手机")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(HandworkTheme.pineAccent, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(Color.white)
                }
            }
            .padding(16)
            .navigationTitle(item.fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
