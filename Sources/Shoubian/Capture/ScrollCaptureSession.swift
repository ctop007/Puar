import AppKit
import ApplicationServices
import CoreMedia
import ScreenCaptureKit
import SwiftUI
import VideoToolbox

/// 自动滚动方向，兼容从顶向下阅读网页与从底向上翻阅聊天记录。
enum AutoScrollDirection: Sendable {
    case down
    case up

    var toggled: Self { self == .down ? .up : .down }
    var symbol: String { self == .down ? "arrow.down" : "arrow.up" }
    var label: String { self == .down ? "向下" : "向上" }
}

/// 长截图完成后的输出去向。
enum ScrollCaptureOutputAction {
    case copy(CGImage)
    case pin(CGImage)
    case save(CGImage)
    case cancel
}

/// 长截图悬浮界面的纯几何布局计算，便于单测验证各类边界屏幕与全屏选区场景。
enum ScrollCaptureLayout {
    static let borderOutset: CGFloat = 3
    static let previewGap: CGFloat = 10
    static let previewWidth: CGFloat = 186
    static let previewMinHeight: CGFloat = 140
    static let previewMaxHeight: CGFloat = 460

    /// 穿透边框向外扩出少量像素，避免边框压住选区边缘内容。
    static func guideFrame(selection: CGRect, screenFrame: CGRect) -> CGRect {
        selection.insetBy(dx: -borderOutset, dy: -borderOutset).intersection(screenFrame).integral
    }

    /// 优先将控制条放在选区下方，不足时翻到上方或贴边，避免遮挡滚动区域。
    static func controlsFrame(size: CGSize, selection: CGRect, visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: 6, dy: 6)
        let x = selection.midX - size.width / 2
        let below = CGRect(origin: CGPoint(x: x, y: selection.minY - 8 - size.height), size: size)
        if below.minY >= safe.minY { return CaptureGeometry.inside(below, safe) }
        let above = CGRect(origin: CGPoint(x: x, y: selection.maxY + 8), size: size)
        if above.maxY <= safe.maxY { return CaptureGeometry.inside(above, safe) }
        if let outside = RecordingScope.controlFrame(size: size, near: selection, in: safe) { return outside }
        return CaptureGeometry.inside(CGRect(origin: CGPoint(x: x, y: selection.minY + 10), size: size), safe)
    }

    /// 优先将长图缩略预览放在选区右侧，右侧不足时切到左侧；两侧均不足时返回 nil 自动隐藏。
    static func previewFrame(selection: CGRect, controlsFrame: CGRect, visible: CGRect) -> CGRect? {
        let safe = visible.insetBy(dx: 8, dy: 8)
        let targetHeight = min(previewMaxHeight, max(previewMinHeight, min(selection.height, safe.height)))
        guard safe.height >= previewMinHeight else { return nil }
        let preferredY = min(max(selection.maxY - targetHeight, safe.minY), safe.maxY - targetHeight)

        let rightCandidate = CGRect(x: selection.maxX + previewGap, y: preferredY, width: previewWidth, height: targetHeight)
        if safe.contains(rightCandidate) && !rightCandidate.intersects(controlsFrame) {
            return rightCandidate.integral
        }
        let leftCandidate = CGRect(x: selection.minX - previewGap - previewWidth, y: preferredY, width: previewWidth, height: targetHeight)
        if safe.contains(leftCandidate) && !leftCandidate.intersects(controlsFrame) {
            return leftCandidate.integral
        }
        // 若仅与控制条略微重叠，尝试向上调整预览窗避开控制条。
        for x in [selection.maxX + previewGap, selection.minX - previewGap - previewWidth] {
            let lifted = CGRect(x: x, y: controlsFrame.maxY + 8, width: previewWidth, height: min(targetHeight, safe.maxY - controlsFrame.maxY - 8))
            if lifted.height >= previewMinHeight && safe.contains(lifted) && !lifted.intersects(selection) {
                return lifted.integral
            }
        }
        return nil
    }
}

/// 长截图悬浮控制条与缩略预览的共享界面状态。
@MainActor
private final class ScrollCaptureViewModel: ObservableObject {
    enum Tone {
        case normal, active, warning, accent
    }

    @Published var pixelWidth: Int = 0
    @Published var pixelHeight: Int = 0
    @Published var baseHeight: Int = 0
    @Published var statusText: String = "在选区内向下或向上滚动"
    @Published var tone: Tone = .normal
    @Published var autoScrolling = false
    @Published var direction: AutoScrollDirection = .down
    @Published var needsAccessibilityHint = false
    @Published var previewImage: CGImage?
    @Published var frameCount: Int = 0
    @Published var statusSlotWidth: CGFloat = 196

    var dimensionText: String {
        pixelWidth > 0 && pixelHeight > 0 ? "\(pixelWidth) × \(pixelHeight)" : "准备中…"
    }

    var growthPixels: Int {
        max(0, pixelHeight - baseHeight)
    }

    var previewDimensionSummary: String {
        if growthPixels > 0 {
            return "\(pixelHeight)px (+\(growthPixels))"
        }
        return pixelHeight > 0 ? "\(pixelHeight) px" : "准备中"
    }
}

/// 选区外框的透明穿透绘制视图，内部完全透明不拦截鼠标与滚轮事件。
@MainActor
private final class ScrollGuideBorderView: NSView {
    private let borderLayer = CAShapeLayer()
    private let cornersLayer = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 2
        borderLayer.lineDashPattern = [6, 4]
        cornersLayer.fillColor = nil
        cornersLayer.lineWidth = 3
        cornersLayer.lineCap = .round
        cornersLayer.lineJoin = .round
        layer?.addSublayer(borderLayer)
        layer?.addSublayer(cornersLayer)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(selectionInSelf rect: CGRect, autoScrolling: Bool) {
        let stroke = (autoScrolling ? recordingSelectionColor : HandworkStyle.nsAccent).cgColor
        borderLayer.strokeColor = stroke
        cornersLayer.strokeColor = stroke
        borderLayer.frame = bounds
        cornersLayer.frame = bounds

        let outline = rect.insetBy(dx: -1, dy: -1)
        borderLayer.path = CGPath(roundedRect: outline, cornerWidth: 3, cornerHeight: 3, transform: nil)

        let arm = min(14, min(outline.width, outline.height) / 4)
        let corners = CGMutablePath()
        // 左下角
        corners.move(to: CGPoint(x: outline.minX, y: outline.minY + arm))
        corners.addLine(to: CGPoint(x: outline.minX, y: outline.minY))
        corners.addLine(to: CGPoint(x: outline.minX + arm, y: outline.minY))
        // 右下角
        corners.move(to: CGPoint(x: outline.maxX - arm, y: outline.minY))
        corners.addLine(to: CGPoint(x: outline.maxX, y: outline.minY))
        corners.addLine(to: CGPoint(x: outline.maxX, y: outline.minY + arm))
        // 左上角
        corners.move(to: CGPoint(x: outline.minX, y: outline.maxY - arm))
        corners.addLine(to: CGPoint(x: outline.minX, y: outline.maxY))
        corners.addLine(to: CGPoint(x: outline.minX + arm, y: outline.maxY))
        // 右上角
        corners.move(to: CGPoint(x: outline.maxX - arm, y: outline.maxY))
        corners.addLine(to: CGPoint(x: outline.maxX, y: outline.maxY))
        corners.addLine(to: CGPoint(x: outline.maxX, y: outline.maxY - arm))
        cornersLayer.path = corners
    }
}

/// 悬浮在选区旁的长截图控制条，不抢占底层滚动窗口焦点。
private struct ScrollControlsView: View {
    @ObservedObject var model: ScrollCaptureViewModel
    let toggleAutoScroll: () -> Void
    let toggleDirection: () -> Void
    let openAccessibility: () -> Void
    let save: () -> Void
    let pin: () -> Void
    let copy: () -> Void
    let cancel: () -> Void

    private var dotColor: Color {
        switch model.tone {
        case .normal: HandworkStyle.accent
        case .active: Color(red: 0.23, green: 0.63, blue: 1)
        case .warning: HandworkStyle.warningInk
        case .accent: HandworkStyle.inkAccent
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text(verbatim: model.dimensionText)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .frame(minWidth: 84, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(model.statusText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(model.tone == .warning ? HandworkStyle.warningInk : HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: model.statusSlotWidth, alignment: .leading)
                }

                Divider()
                    .frame(height: 16)

                HStack(spacing: 5) {
                    Button(action: toggleAutoScroll) {
                        HStack(spacing: 4) {
                            Image(systemName: model.autoScrolling ? "stop.fill" : "play.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(model.autoScrolling ? "停止滚动" : "自动滚动")
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(model.autoScrolling ? "停止自动滚动（空格）" : "自动\(model.direction.label)滚动并拼接（空格）")

                    compactIconButton(
                        symbol: model.direction.symbol,
                        tip: "当前自动\(model.direction.label)滚动，点击切换方向（聊天记录在底部时可切为向上）",
                        accessibility: "切换自动滚动方向，当前\(model.direction.label)",
                        action: toggleDirection
                    )
                }
                .fixedSize(horizontal: true, vertical: false)

                Divider()
                    .frame(height: 16)

                HStack(spacing: 5) {
                    compactIconButton(symbol: "square.and.arrow.down", tip: "保存长截图为 PNG", accessibility: "保存长截图为 PNG", action: save)
                    compactIconButton(symbol: "pin", tip: "贴图到桌面（支持标注与取字）", accessibility: "贴图到桌面", action: pin)

                    Button(action: cancel) {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("取消")
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(HandworkStyle.dangerInk)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("取消长截图（Esc）")
                    .accessibilityLabel("取消长截图")

                    Button(action: copy) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("完成")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("完成并复制长截图（↩）")
                    .accessibilityLabel("完成长截图")
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize(horizontal: true, vertical: false)

            if model.needsAccessibilityHint {
                HStack(spacing: 8) {
                    Text("自动滚动需要辅助功能权限，也可直接手动滚轮或触控板滚动。")
                        .font(.system(size: 11))
                        .foregroundStyle(HandworkStyle.warningInk)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    Button(action: openAccessibility) {
                        Text("打开权限设置")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: HandworkStyle.shape(10))
        .overlay {
            HandworkStyle.shape(10)
                .strokeBorder(HandworkStyle.strokeStrong, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: true, vertical: true)
    }

    private func compactIconButton(
        symbol: String,
        tip: String,
        accessibility: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
                .frame(width: 16, height: 14)
        }
        .buttonStyle(HandworkSecondaryButtonStyle())
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .help(tip)
        .accessibilityLabel(accessibility)
    }
}

/// 贴靠在选区侧边的长图实时缩略预览卡片，底部同步提供一键完成与取消快捷操作。
private struct ScrollPreviewCard: View {
    @ObservedObject var model: ScrollCaptureViewModel
    let copy: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("长图预览")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Text(verbatim: model.previewDimensionSummary)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(model.growthPixels > 0 ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .padding(.horizontal, 9)
            .padding(.top, 8)

            GeometryReader { proxy in
                if let image = model.previewImage {
                    Image(decorative: image, scale: 1, orientation: .up)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: proxy.size.width, maxHeight: proxy.size.height, alignment: .top)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(HandworkStyle.stroke, lineWidth: 0.5)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(HandworkStyle.surface.opacity(0.5))
                        .overlay {
                            ProgressView().controlSize(.small)
                        }
                }
            }
            .padding(.horizontal, 7)

            HStack(spacing: 6) {
                Button(action: cancel) {
                    Text("取消")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HandworkStyle.dangerInk)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .help("取消长截图（Esc）")

                Button(action: copy) {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("完成")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkPrimaryButtonStyle())
                .controlSize(.small)
                .help("完成并复制长截图（↩）")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .background(.regularMaterial, in: HandworkStyle.shape(10))
        .overlay {
            HandworkStyle.shape(10)
                .strokeBorder(HandworkStyle.strokeStrong, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

/// 悬浮控制条托管视图：保留 intrinsicContentSize 以便窗口精确获知真实尺寸（避免零尺寸隐形面板），
/// 同时剔除 min/max 反向窗口约束防止按钮文字被挤压换行，并允许非活跃状态下首次鼠标点击直接触发按钮。
@MainActor
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onIntrinsicSizeChange: ((CGSize) -> Void)?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = [.intrinsicContentSize]
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var mouseDownCanMoveWindow: Bool { false }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        let size = intrinsicContentSize
        if size.width > 1, size.height > 1 {
            onIntrinsicSizeChange?(CGSize(width: ceil(size.width), height: ceil(size.height)))
        }
    }
}

/// 长截图专用的彻底非激活悬浮面板，点击控制条按钮时绝不抢夺底层被滚动窗口的输入焦点。
@MainActor
private final class ScrollFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 后台 ScreenCaptureKit 选区帧流采集器：采用收帧与拼接双队列背压隔离，确保 IOSurface 秒级归还不丢帧。
private final class ScrollStreamCapture: NSObject, @unchecked Sendable, SCStreamOutput, SCStreamDelegate {
    private let sampleQueue = DispatchQueue(label: "shoubian.scrollcapture.sample", qos: .userInteractive)
    private let stitchQueue = DispatchQueue(label: "shoubian.scrollcapture.stitch", qos: .userInitiated)
    private let pendingLock = NSLock()
    private var pendingFrames: [CGImage] = []
    private var workerScheduled = false
    private static let maxPendingFrames = 4
    private let stitcher: ScrollStitcher
    private var stream: SCStream?
    private var accepting = true
    private var hasAdoptedStreamFrame = false
    private var lastPreviewUptime: TimeInterval = 0
    private var receivedFrames = 0
    private var droppedFrames = 0
    private var appendedCount = 0
    private var unchangedCount = 0
    private var backwardCount = 0
    private var mismatchCount = 0
    private var lastMismatchLogUptime: TimeInterval = 0

    let onUpdate: @Sendable (ScrollStitchResult, Int, Int, CGImage?, ScrollExpandDirection) -> Void
    let onError: @Sendable (String) -> Void

    init(
        initialImage: CGImage?,
        onUpdate: @escaping @Sendable (ScrollStitchResult, Int, Int, CGImage?, ScrollExpandDirection) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        self.stitcher = ScrollStitcher()
        self.onUpdate = onUpdate
        self.onError = onError
        super.init()
        if let initialImage {
            // 将静态截图作为预热占位首帧，待采集流真实首帧到达后自动对齐替换。
            let result = stitcher.setPlaceholderInitialFrame(initialImage)
            let preview = stitcher.makePreviewImage()
            onUpdate(result, stitcher.pixelWidth, stitcher.totalHeight, preview, stitcher.lastExpandDirection)
        }
    }

    func start(displayID: CGDirectDisplayID, localRegion: CGRect) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        // 排除 Puar 自身所有窗口，确保穿透框、控制条与预览窗绝不被截入长图。
        let selfApps = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: selfApps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        let scale = max(1, CGFloat(filter.pointPixelScale))
        let contentBounds = CGRect(origin: .zero, size: filter.contentRect.size)
        let clampedRegion = contentBounds.width >= 16 && contentBounds.height >= 16
            ? localRegion.intersection(contentBounds)
            : localRegion
        let effectiveRegion = (clampedRegion.width >= 16 && clampedRegion.height >= 16) ? clampedRegion : localRegion
        config.sourceRect = effectiveRegion
        config.width = max(16, Int((effectiveRegion.width * scale).rounded()))
        config.height = max(16, Int((effectiveRegion.height * scale).rounded()))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 6

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        self.stream = stream
        try await stream.startCapture()
    }

    func stopAndReport(reason: String) {
        let activeStream = stream
        stream = nil
        pendingLock.lock()
        accepting = false
        pendingFrames.removeAll()
        pendingLock.unlock()
        let stats = stitchQueue.sync { () -> [String: String] in
            return [
                "reason": reason,
                "received": String(receivedFrames),
                "dropped": String(droppedFrames),
                "appended": String(appendedCount),
                "unchanged": String(unchangedCount),
                "backward": String(backwardCount),
                "mismatch": String(mismatchCount),
                "width": String(stitcher.pixelWidth),
                "height": String(stitcher.totalHeight)
            ]
        }
        AppLog.info("Capture", "长截图会话结束", metadata: stats)
        if let activeStream {
            Task { try? await activeStream.stopCapture() }
        }
    }

    func finalizeSnapshot() -> (image: CGImage?, frames: Int) {
        pendingLock.lock()
        accepting = false
        let remaining = pendingFrames
        pendingFrames.removeAll()
        pendingLock.unlock()
        return stitchQueue.sync {
            // 完成瞬间将队列中尚未消费的最后几帧补齐拼接，防止遗漏末尾一截画面。
            for frame in remaining {
                _ = processFrameOnStitchQueue(frame, emitUpdate: false)
            }
            return (stitcher.renderFinalImage(), stitcher.appendedFrames)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        pendingLock.lock()
        let wasAccepting = accepting
        accepting = false
        pendingFrames.removeAll()
        pendingLock.unlock()
        guard wasAccepting else { return }
        onError("屏幕采集已中断：" + error.localizedDescription)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        autoreleasepool {
            guard type == .screen else { return }
            pendingLock.lock()
            let isAccepting = accepting
            pendingLock.unlock()
            guard isAccepting else { return }

            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let rawStatus = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: rawStatus),
                  status == .complete,
                  let pixelBuffer = sample.imageBuffer else { return }

            // 立即将像素拷贝为脱离底层 IOSurface 的独立内存图像，保证 SCStream 帧池永不枯竭。
            guard let detachedFrame = Self.copyDetachedCGImage(from: pixelBuffer) else { return }

            var shouldSchedule = false
            pendingLock.lock()
            if accepting {
                if pendingFrames.count >= Self.maxPendingFrames {
                    // 背压保护：移除中间较旧的一帧但保留最新帧与前一衔接帧，避免队列积压造成大跨度跳帧。
                    pendingFrames.remove(at: 1)
                    droppedFrames += 1
                }
                pendingFrames.append(detachedFrame)
                if !workerScheduled {
                    workerScheduled = true
                    shouldSchedule = true
                }
            }
            pendingLock.unlock()

            if shouldSchedule {
                stitchQueue.async { [weak self] in
                    self?.drainPendingFrames()
                }
            }
        }
    }

    private func drainPendingFrames() {
        while true {
            var nextFrame: CGImage?
            pendingLock.lock()
            if accepting, !pendingFrames.isEmpty {
                nextFrame = pendingFrames.removeFirst()
            } else {
                workerScheduled = false
            }
            pendingLock.unlock()

            guard let frame = nextFrame else { return }
            autoreleasepool {
                _ = processFrameOnStitchQueue(frame, emitUpdate: true)
            }
        }
    }

    @discardableResult
    private func processFrameOnStitchQueue(_ frame: CGImage, emitUpdate: Bool) -> ScrollStitchResult {
        receivedFrames += 1
        let result: ScrollStitchResult
        if !hasAdoptedStreamFrame {
            hasAdoptedStreamFrame = true
            if let adopted = stitcher.adoptStreamBaseFrame(frame) {
                AppLog.info("Capture", "长截图采集流首帧已就绪",
                            metadata: ["width": String(frame.width), "height": String(frame.height)])
                result = adopted
            } else {
                result = stitcher.append(frame)
            }
        } else {
            result = stitcher.append(frame)
        }

        guard emitUpdate else { return result }
        let now = ProcessInfo.processInfo.systemUptime
        var preview: CGImage?
        switch result {
        case .initial, .reachedLimit:
            preview = stitcher.makePreviewImage()
            lastPreviewUptime = now
        case .appended(let delta, let totalHeight):
            appendedCount += 1
            if appendedCount == 1 {
                AppLog.info("Capture", "长截图首次拼接成功",
                            metadata: ["delta": String(delta), "height": String(totalHeight)])
            }
            if now - lastPreviewUptime >= 0.12 {
                preview = stitcher.makePreviewImage()
                lastPreviewUptime = now
            }
        case .unchanged:
            unchangedCount += 1
        case .scrolledBackward:
            backwardCount += 1
        case .mismatch:
            mismatchCount += 1
            if now - lastMismatchLogUptime >= 1.5 {
                lastMismatchLogUptime = now
                AppLog.warn("Capture", "长截图帧未匹配",
                            metadata: ["mismatch": String(mismatchCount),
                                       "received": String(receivedFrames),
                                       "dropped": String(droppedFrames),
                                       "width": String(frame.width),
                                       "height": String(frame.height)])
            }
        }
        onUpdate(result, stitcher.pixelWidth, stitcher.totalHeight, preview, stitcher.lastExpandDirection)
        return result
    }

    /// 直接将 CVPixelBuffer 拷贝到独立堆内存位图，彻底斩断对底层 IOSurface 的持有，防止 SCStream 停止供帧。
    private static func copyDetachedCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, bytesPerRow >= width * 4,
              let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            var converted: CGImage?
            if VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &converted) == noErr {
                return converted
            }
            return nil
        }

        let byteCount = bytesPerRow * height
        let data = Data(bytes: baseAddress, count: byteCount)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

/// 滚动长截图交互会话：管理透明穿透框、控制条、缩略预览、实时双向拼接流与平滑自动滚动。
@MainActor
final class ScrollCaptureSession {
    let screen: NSScreen
    let selection: CGRect

    private let model = ScrollCaptureViewModel()
    private let guideView = ScrollGuideBorderView()
    private var guidePanel: ScrollFloatingPanel?
    private var controlsPanel: ScrollFloatingPanel?
    private var previewPanel: ScrollFloatingPanel?

    /// 供自动化测试检验悬浮控制条与预览面板的实际可见帧尺寸与可交互状态。
    var activeControlsPanel: NSPanel? { controlsPanel }
    var activePreviewPanel: NSPanel? { previewPanel }
    var activeGuidePanel: NSPanel? { guidePanel }
    private var streamCapture: ScrollStreamCapture?
    private var streamTask: Task<Void, Never>?
    private var autoScrollTask: Task<Void, Never>?
    private var keyMonitors: [Any] = []
    private var autoScrollMouseMonitors: [Any] = []
    private var active = false
    private var autoScrollStartTime: TimeInterval = 0
    private var autoScrollIdleTicks = 0
    private var autoScrollAppendedPixels = 0
    private var autoScrollUsedPixelMode = false
    private var autoScrollDiscreteMode = false
    private var accumulatedMouseDelta: CGFloat = 0
    private var lastAppendTime: TimeInterval = 0
    private var onComplete: ((ScrollCaptureOutputAction) -> Void)?

    init(screen: NSScreen, selection: CGRect, initialImage: CGImage?, onComplete: @escaping (ScrollCaptureOutputAction) -> Void) {
        self.screen = screen
        self.selection = selection
        self.onComplete = onComplete
        if let initialImage {
            model.pixelWidth = initialImage.width
            model.pixelHeight = initialImage.height
            model.baseHeight = initialImage.height
        }
        streamCapture = ScrollStreamCapture(
            initialImage: initialImage,
            onUpdate: { [weak self] result, width, height, preview, direction in
                Task { @MainActor [weak self] in
                    self?.handleStitchUpdate(result, width: width, height: height, preview: preview, direction: direction)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.handleStreamError(message)
                }
            }
        )
    }

    func start(startStream: Bool = true) {
        guard !active else { return }
        active = true
        model.statusSlotWidth = max(136, min(204, screen.visibleFrame.width - 520))
        if startStream {
            activateUnderlyingApplicationIfNeeded()
        }
        presentOverlays()
        installKeyMonitors()

        guard startStream else { return }
        guard let displayID = screen.captureDisplayID else {
            handleStreamError("无法获取当前显示器信息。")
            return
        }
        let localRegion = RecordingScope.localRegion(selection, screen: screen.frame)
        guard localRegion.width >= 16, localRegion.height >= 16 else {
            handleStreamError("选区过小，请重新框选。")
            return
        }
        AppLog.info("Capture", "启动长截图会话",
                    metadata: ["region": NSStringFromRect(localRegion), "scale": String(format: "%.1f", screen.backingScaleFactor)])
        streamTask = Task { [weak self] in
            do {
                try await self?.streamCapture?.start(displayID: displayID, localRegion: localRegion)
            } catch {
                guard !Task.isCancelled else { return }
                self?.handleStreamError("启动长截图采集失败：" + error.localizedDescription)
            }
        }
    }

    func cancel() {
        finish(with: .cancel)
    }

    /// 构造带本应用标记与方向的滚轮合成事件，防止被自家鼠标滚轮反转器再次取反。
    /// 支持带手势相位的平滑像素滚动，以及兼容终端与远程桌面的离散行滚动。
    nonisolated static func makeSyntheticScrollEvent(
        deltaPixels: Int32,
        direction: AutoScrollDirection = .down,
        phase: Int64 = 0,
        discreteLineUnits: Bool = false
    ) -> CGEvent? {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        source.localEventsSuppressionInterval = 0
        let units: CGScrollEventUnit = discreteLineUnits ? .line : .pixel
        let wheel1: Int32
        if deltaPixels == 0 {
            wheel1 = 0
        } else if discreteLineUnits {
            wheel1 = direction == .down ? -max(1, abs(deltaPixels)) : max(1, abs(deltaPixels))
        } else {
            wheel1 = direction == .down ? -abs(deltaPixels) : abs(deltaPixels)
        }
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: units,
            wheelCount: 1,
            wheel1: wheel1,
            wheel2: 0,
            wheel3: 0
        ) else { return nil }
        if !discreteLineUnits {
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(wheel1))
            event.setIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Int64(wheel1) * 65536)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        event.setIntegerValueField(.eventSourceUserData, value: MouseScrollReverser.syntheticEventMarker)
        return event
    }

    /// 若进入长截图前前台仍是 Puar（如从工作台点击开始框选），自动将活跃状态归还给选区下方的目标窗口。
    private func activateUnderlyingApplicationIfNeeded() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == selfPID,
              let cgCenter = cgCenterPoint(),
              let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return
        }
        let cgSelection: CGRect? = NSScreen.screens.first.map { primary in
            CGRect(x: selection.minX, y: primary.frame.maxY - selection.maxY, width: selection.width, height: selection.height)
        }
        var fallbackPID: pid_t?
        for entry in windowList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != selfPID,
                  let alpha = entry[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            if bounds.contains(cgCenter) {
                NSRunningApplication(processIdentifier: ownerPID)?.activate()
                return
            }
            if fallbackPID == nil, let cgSelection, bounds.intersects(cgSelection) {
                fallbackPID = ownerPID
            }
        }
        if let fallbackPID {
            NSRunningApplication(processIdentifier: fallbackPID)?.activate()
        }
    }

    // MARK: - 界面搭建与布局

    private static let overlayWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    private static let fallbackControlsMinSize = CGSize(width: 520, height: 42)

    private static func measuredControlsSize(for view: NSView) -> CGSize {
        view.layoutSubtreeIfNeeded()
        let intrinsic = view.intrinsicContentSize
        if intrinsic.width > 16, intrinsic.height > 16 {
            return CGSize(width: ceil(intrinsic.width), height: ceil(intrinsic.height))
        }
        let fitting = view.fittingSize
        if fitting.width > 16, fitting.height > 16 {
            return CGSize(width: ceil(fitting.width), height: ceil(fitting.height))
        }
        return fallbackControlsMinSize
    }

    private func presentOverlays() {
        let guideRect = ScrollCaptureLayout.guideFrame(selection: selection, screenFrame: screen.frame)
        let guide = makeFloatingPanel(frame: guideRect, content: guideView, ignoresMouse: true)
        guide.title = "长截图范围"
        let localSelection = selection.offsetBy(dx: -guideRect.minX, dy: -guideRect.minY)
        guideView.frame = CGRect(origin: .zero, size: guideRect.size)
        guideView.update(selectionInSelf: localSelection, autoScrolling: false)
        guide.orderFrontRegardless()
        guidePanel = guide

        let controlsView = FirstMouseHostingView(rootView: ScrollControlsView(
            model: model,
            toggleAutoScroll: { [weak self] in self?.toggleAutoScroll() },
            toggleDirection: { [weak self] in self?.toggleDirection() },
            openAccessibility: { PermissionState.openAccessibilitySettings() },
            save: { [weak self] in self?.complete(mode: .save) },
            pin: { [weak self] in self?.complete(mode: .pin) },
            copy: { [weak self] in self?.complete(mode: .copy) },
            cancel: { [weak self] in self?.cancel() }
        ))
        controlsView.onIntrinsicSizeChange = { [weak self] _ in
            self?.resizeControlsPanelIfNeeded()
        }
        let controlsSize = Self.measuredControlsSize(for: controlsView)
        let controlsRect = ScrollCaptureLayout.controlsFrame(size: controlsSize, selection: selection, visible: screen.visibleFrame)
        let controls = makeFloatingPanel(frame: controlsRect, content: controlsView, ignoresMouse: false)
        controls.title = "长截图控制条"
        controls.hasShadow = true
        controlsPanel = controls

        if let previewRect = ScrollCaptureLayout.previewFrame(selection: selection, controlsFrame: controlsRect, visible: screen.visibleFrame) {
            let previewHost = FirstMouseHostingView(rootView: ScrollPreviewCard(
                model: model,
                copy: { [weak self] in self?.complete(mode: .copy) },
                cancel: { [weak self] in self?.cancel() }
            ))
            previewHost.sizingOptions = []
            let preview = makeFloatingPanel(frame: previewRect, content: previewHost, ignoresMouse: false)
            preview.title = "长截图预览"
            preview.hasShadow = true
            preview.orderFrontRegardless()
            previewPanel = preview
        }

        // 确保主操作栏始终处于最顶层可见，不被任何同级浮窗覆盖。
        controls.orderFrontRegardless()
    }

    private func makeFloatingPanel(frame: CGRect, content: NSView, ignoresMouse: Bool) -> ScrollFloatingPanel {
        let panel = ScrollFloatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = Self.overlayWindowLevel
        panel.sharingType = .none
        panel.ignoresMouseEvents = ignoresMouse
        if !ignoresMouse {
            panel.becomesKeyOnlyIfNeeded = true
        }
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = content
        panel.setFrame(frame, display: true)
        return panel
    }

    private func resizeControlsPanelIfNeeded() {
        guard let controlsPanel, let content = controlsPanel.contentView else { return }
        let size = Self.measuredControlsSize(for: content)
        guard abs(size.width - controlsPanel.frame.width) > 1 || abs(size.height - controlsPanel.frame.height) > 1 else { return }
        let nextFrame = ScrollCaptureLayout.controlsFrame(size: size, selection: selection, visible: screen.visibleFrame)
        controlsPanel.setFrame(nextFrame, display: true)
    }

    // MARK: - 实时拼接反馈与双向自动滚动

    private func handleStitchUpdate(
        _ result: ScrollStitchResult,
        width: Int,
        height: Int,
        preview: CGImage?,
        direction: ScrollExpandDirection
    ) {
        guard active else { return }
        if width > 0 { model.pixelWidth = width }
        if height > 0 { model.pixelHeight = height }
        if let preview { model.previewImage = preview }

        switch result {
        case .initial(_, let initHeight):
            model.baseHeight = initHeight
            model.statusText = "在选区内向下或向上滚动"
            model.tone = .normal
        case .appended(let delta, _):
            model.frameCount += 1
            lastAppendTime = ProcessInfo.processInfo.systemUptime
            autoScrollIdleTicks = 0
            if model.autoScrolling {
                autoScrollAppendedPixels += delta
                model.statusText = "正在自动\(model.direction.label)滚动（+\(delta) px）"
                model.tone = .active
            } else {
                let dirLabel = direction == .up ? "向上" : "向下"
                model.statusText = "已\(dirLabel)拼接（+\(delta) px）"
                model.tone = .accent
            }
        case .unchanged:
            break
        case .scrolledBackward:
            model.statusText = "已回到截取范围内，继续滚动即可扩展"
            model.tone = .normal
        case .mismatch:
            model.statusText = "滚动过快，请略微回滚后再继续"
            model.tone = .warning
        case .reachedLimit:
            stopAutoScroll()
            model.statusText = "已达单张长图最大高度，可点击完成"
            model.tone = .warning
        }
        resizeControlsPanelIfNeeded()
    }

    private func handleStreamError(_ message: String) {
        guard active else { return }
        AppLog.warn("Capture", "长截图采集异常", metadata: ["message": message])
        stopAutoScroll()
        model.statusText = message
        model.tone = .warning
        resizeControlsPanelIfNeeded()
    }

    private func toggleDirection() {
        model.direction = model.direction.toggled
        if model.autoScrolling {
            startAutoScroll()
        } else {
            model.statusText = "自动滚动方向：\(model.direction.label)"
            model.tone = .normal
            resizeControlsPanelIfNeeded()
        }
    }

    private func toggleAutoScroll() {
        if model.autoScrolling {
            stopAutoScroll()
            model.statusText = "已暂停自动滚动，可手动继续滚动"
            model.tone = .normal
            resizeControlsPanelIfNeeded()
            return
        }
        guard AXIsProcessTrusted() else {
            model.needsAccessibilityHint = true
            model.statusText = "自动滚动需要辅助功能权限"
            model.tone = .warning
            resizeControlsPanelIfNeeded()
            return
        }
        model.needsAccessibilityHint = false
        startAutoScroll()
    }

    private func startAutoScroll() {
        stopAutoScroll()
        let direction = model.direction
        model.autoScrolling = true
        model.statusText = "正在自动\(direction.label)滚动，按空格或移动鼠标暂停"
        model.tone = .active
        autoScrollStartTime = ProcessInfo.processInfo.systemUptime
        autoScrollIdleTicks = 0
        autoScrollAppendedPixels = 0
        autoScrollUsedPixelMode = false
        autoScrollDiscreteMode = false
        accumulatedMouseDelta = 0
        lastAppendTime = autoScrollStartTime
        updateBorderStyle()
        installAutoScrollMouseMonitors()
        resizeControlsPanelIfNeeded()

        activateUnderlyingApplicationIfNeeded()
        // 底层窗口激活后重新确保操作栏与预览卡置于屏幕最前层。
        previewPanel?.orderFrontRegardless()
        controlsPanel?.orderFrontRegardless()
        // 移动光标至选区中心并取消系统默认 250ms 事件抑制，再投递一次鼠标移动唤醒目标视图。
        if let cgPoint = cgCenterPoint() {
            CGWarpMouseCursorPosition(cgPoint)
            CGAssociateMouseAndMouseCursorPosition(1)
            if let source = CGEventSource(stateID: .hidSystemState) {
                source.localEventsSuppressionInterval = 0
                if let moveEvent = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: cgPoint, mouseButton: .left) {
                    moveEvent.post(tap: .cghidEventTap)
                }
            }
        }
        autoScrollTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            var tickCount = 0
            while !Task.isCancelled {
                guard let self, self.active, self.model.autoScrolling else { return }
                let useDiscrete = self.autoScrollDiscreteMode
                if let cgPoint = self.cgCenterPoint() {
                    if useDiscrete {
                        if let event = Self.makeSyntheticScrollEvent(deltaPixels: 3, direction: direction, discreteLineUnits: true) {
                            event.location = cgPoint
                            event.post(tap: .cghidEventTap)
                        }
                    } else {
                        let phase: Int64 = self.autoScrollUsedPixelMode ? 2 : 1
                        if let event = Self.makeSyntheticScrollEvent(deltaPixels: 18, direction: direction, phase: phase, discreteLineUnits: false) {
                            event.location = cgPoint
                            event.post(tap: .cghidEventTap)
                            self.autoScrollUsedPixelMode = true
                        }
                    }
                }
                tickCount += 1
                let waitMs = useDiscrete ? 50 : 32
                do { try await Task.sleep(for: .milliseconds(waitMs)) } catch { return }
                guard self.active, self.model.autoScrolling else { return }

                // 平滑像素滚动约 450ms 仍无新内容时，自动补发手势结束并切换为离散行模式重试。
                if !self.autoScrollDiscreteMode && self.autoScrollAppendedPixels == 0 && tickCount >= 14 {
                    self.postPixelScrollEndIfNeeded()
                    self.autoScrollDiscreteMode = true
                    self.autoScrollIdleTicks = 0
                    self.lastAppendTime = ProcessInfo.processInfo.systemUptime
                    AppLog.info("Capture", "自动滚动切换为离散行模式重试", metadata: ["direction": direction.label])
                    continue
                }

                let idleDuration = ProcessInfo.processInfo.systemUptime - self.lastAppendTime
                let idleThreshold = self.autoScrollDiscreteMode ? 24 : 45
                if idleDuration > 0.30 {
                    self.autoScrollIdleTicks += 1
                    if self.autoScrollIdleTicks >= idleThreshold {
                        let hadGrowth = self.autoScrollAppendedPixels > 0
                        self.stopAutoScroll()
                        if hadGrowth {
                            self.model.statusText = "已到达边界，可点击完成"
                            self.model.tone = .accent
                        } else {
                            self.model.statusText = direction == .down
                                ? "当前方向已到底，可点 ↑ 向上滚动或手动滚动"
                                : "当前方向已到顶，可点 ↓ 向下滚动或手动滚动"
                            self.model.tone = .warning
                        }
                        self.resizeControlsPanelIfNeeded()
                        return
                    }
                } else {
                    self.autoScrollIdleTicks = 0
                }
            }
        }
    }

    private func postPixelScrollEndIfNeeded() {
        guard autoScrollUsedPixelMode, !autoScrollDiscreteMode else { return }
        autoScrollUsedPixelMode = false
        if let cgPoint = cgCenterPoint(),
           let endEvent = Self.makeSyntheticScrollEvent(deltaPixels: 0, direction: model.direction, phase: 4, discreteLineUnits: false) {
            endEvent.location = cgPoint
            endEvent.post(tap: .cghidEventTap)
        }
    }

    private func stopAutoScroll() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
        postPixelScrollEndIfNeeded()
        autoScrollUsedPixelMode = false
        autoScrollDiscreteMode = false
        removeAutoScrollMouseMonitors()
        if model.autoScrolling {
            model.autoScrolling = false
            updateBorderStyle()
        }
    }

    private func installAutoScrollMouseMonitors() {
        removeAutoScrollMouseMonitors()
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]
        let handleMouse: (NSEvent) -> Void = { [weak self] event in
            guard let self, self.active, self.model.autoScrolling else { return }
            // 启动 500ms 宽限期内忽略光标归位与按钮松手引发的微动事件。
            guard ProcessInfo.processInfo.systemUptime - self.autoScrollStartTime > 0.50 else { return }
            switch event.type {
            case .leftMouseDown, .rightMouseDown:
                let location = NSEvent.mouseLocation
                if let controlsFrame = self.controlsPanel?.frame, controlsFrame.contains(location) {
                    return
                }
                if let previewFrame = self.previewPanel?.frame, previewFrame.contains(location) {
                    return
                }
                self.stopAutoScroll()
                self.model.statusText = "检测到鼠标操作，已暂停自动滚动"
                self.model.tone = .normal
                self.resizeControlsPanelIfNeeded()
            case .mouseMoved, .leftMouseDragged:
                let location = NSEvent.mouseLocation
                // 当用户移动鼠标靠近操作栏或预览卡片准备点击完成/停止时，不提前打断或刷新布局，确保鼠标一击即中。
                if let controlsFrame = self.controlsPanel?.frame.insetBy(dx: -36, dy: -36), controlsFrame.contains(location) {
                    return
                }
                if let previewFrame = self.previewPanel?.frame.insetBy(dx: -24, dy: -24), previewFrame.contains(location) {
                    return
                }
                self.accumulatedMouseDelta += hypot(event.deltaX, event.deltaY)
                if self.accumulatedMouseDelta > 120 {
                    self.stopAutoScroll()
                    self.model.statusText = "检测到鼠标操作，已暂停自动滚动"
                    self.model.tone = .normal
                    self.resizeControlsPanelIfNeeded()
                }
            default:
                break
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handleMouse) {
            autoScrollMouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            handleMouse(event)
            return event
        }) {
            autoScrollMouseMonitors.append(local)
        }
    }

    private func removeAutoScrollMouseMonitors() {
        autoScrollMouseMonitors.forEach(NSEvent.removeMonitor)
        autoScrollMouseMonitors.removeAll()
    }

    private func updateBorderStyle() {
        guard let guidePanel else { return }
        let localSelection = selection.offsetBy(dx: -guidePanel.frame.minX, dy: -guidePanel.frame.minY)
        guideView.update(selectionInSelf: localSelection, autoScrolling: model.autoScrolling)
    }

    private func cgCenterPoint() -> CGPoint? {
        guard let primary = NSScreen.screens.first else { return nil }
        return CGPoint(x: selection.midX, y: primary.frame.maxY - selection.midY)
    }

    // MARK: - 键盘监控与结束输出

    private func installKeyMonitors() {
        let mask: NSEvent.EventTypeMask = [.keyDown]
        let handleKey: (NSEvent) -> Bool = { [weak self] event in
            guard let self, self.active else { return false }
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
            switch event.keyCode {
            case 53: // Esc 取消
                self.cancel()
                return true
            case 36, 76: // Return / Enter 完成并复制
                self.complete(mode: .copy)
                return true
            case 49: // Space 切换自动滚动
                self.toggleAutoScroll()
                return true
            default:
                return false
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            _ = handleKey(event)
        }) {
            keyMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            handleKey(event) ? nil : event
        }) {
            keyMonitors.append(local)
        }
    }

    private enum OutputMode { case copy, pin, save }

    private func complete(mode: OutputMode) {
        guard active else { return }
        stopAutoScroll()
        guard let snapshot = streamCapture?.finalizeSnapshot(), let image = snapshot.image else {
            finish(with: .cancel)
            return
        }
        AppLog.info("Capture", "完成长截图输出",
                    metadata: ["mode": String(describing: mode),
                               "frames": String(snapshot.frames),
                               "width": String(image.width),
                               "height": String(image.height)])
        switch mode {
        case .copy: finish(with: .copy(image))
        case .pin: finish(with: .pin(image))
        case .save: finish(with: .save(image))
        }
    }

    private func finish(with action: ScrollCaptureOutputAction) {
        guard active else { return }
        active = false
        stopAutoScroll()
        streamTask?.cancel()
        streamTask = nil
        let reason: String
        switch action {
        case .copy: reason = "copy"
        case .pin: reason = "pin"
        case .save: reason = "save"
        case .cancel: reason = "cancel"
        }
        streamCapture?.stopAndReport(reason: reason)
        streamCapture = nil
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors.removeAll()

        for panel in [guidePanel, controlsPanel, previewPanel] {
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel?.close()
        }
        guidePanel = nil
        controlsPanel = nil
        previewPanel = nil

        let callback = onComplete
        onComplete = nil
        callback?(action)
    }

    deinit {
        keyMonitors.forEach(NSEvent.removeMonitor)
        autoScrollMouseMonitors.forEach(NSEvent.removeMonitor)
    }
}
