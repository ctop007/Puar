import AppKit
import SwiftUI

@MainActor
final class TranslatedDocument: NSView {
    private let snapshot: NSImage
    private var viewport = CGSize.zero
    private var blocks = [OCRBlock]()
    private var original = false
    private(set) var previewing = false
    private(set) var placements = [TranslatedPlacement]()
    private(set) var rtl = false
    override var isFlipped: Bool { true }

    init(image: CGImage) {
        snapshot = NSImage(cgImage: image, size: .zero)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { nil }

    func display(_ blocks: [OCRBlock], in size: CGSize, original: Bool, previewing: Bool = false, rtl: Bool) {
        guard self.blocks != blocks || viewport != size || self.original != original || self.previewing != previewing || self.rtl != rtl else { return }
        let reset = self.blocks != blocks || self.original != original
        self.blocks = blocks
        viewport = size
        self.original = original
        self.previewing = previewing
        self.rtl = rtl
        placements = OverlayLayout.place(blocks, in: size)
        let bottom = original ? size.height : placements.map(\.frame.maxY).max() ?? 0
        setFrameSize(CGSize(width: size.width, height: max(size.height, bottom)))
        setAccessibilityValue(blocks.map(\.text).joined(separator: "\n"))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        if reset { scroll(.zero) }
    }

    private func hitFrame(_ item: TranslatedPlacement) -> CGRect { original ? item.sourceFrame : item.frame }
    func text(at point: CGPoint) -> String? {
        placements.last(where: { hitFrame($0).contains(point) })?.text
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        for item in placements {
            let rect = hitFrame(item).intersection(visibleRect)
            if !rect.isEmpty { addCursorRect(rect, cursor: .pointingHand) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        dirtyRect.fill()
        snapshot.draw(in: CGRect(origin: .zero, size: viewport), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: nil)
        guard !original else { return }

        // 先擦除所有原文字形，避免排版变长的译文或识别预览与底图重影。
        let backdrop = previewing ? NSColor(srgbRed: 0.965, green: 0.972, blue: 0.968, alpha: 1) : NSColor.white
        backdrop.setFill()
        for item in placements where item.sourceFrame.insetBy(dx: -1, dy: -1).intersects(dirtyRect) {
            item.sourceFrame.insetBy(dx: -1, dy: -1).fill()
        }
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rtl ? .rightToLeft : .natural
        style.alignment = rtl ? .right : .left
        style.lineBreakMode = .byWordWrapping
        let textColor = previewing ? NSColor(white: 0.30, alpha: 1) : NSColor(white: 0.10, alpha: 1)
        let previewBorder = HandworkStyle.nsAccent.withAlphaComponent(0.32)
        for item in placements where item.frame.intersects(dirtyRect) {
            if previewing {
                let box = NSBezierPath(roundedRect: item.frame, xRadius: 3, yRadius: 3)
                backdrop.setFill()
                box.fill()
                previewBorder.setStroke()
                box.lineWidth = 1
                box.stroke()
            } else {
                NSColor.white.setFill()
                item.frame.fill()
            }
            (item.text as NSString).draw(with: item.textFrame, options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: item.font, .foregroundColor: textColor, .paragraphStyle: style])
        }
    }
}

private struct TranslatedScroll: NSViewRepresentable {
    let document: TranslatedDocument
    let blocks: [OCRBlock]
    let size: CGSize
    let original: Bool
    let previewing: Bool
    let rtl: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = document
        HandworkSlimScrollInstaller.apply(to: scroll)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        HandworkSlimScrollInstaller.apply(to: scroll)
        document.display(blocks, in: size, original: original, previewing: previewing, rtl: rtl)
    }
}

private struct TranslationSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { tick in
            let turn = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Circle().trim(from: 0, to: 0.68)
                .stroke(HandworkStyle.inkAccent, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? -90 : turn * 360))
                .background { Circle().stroke(.white.opacity(0.18), lineWidth: 1.7) }
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }
}

struct TranslationOverlay: View {
    @ObservedObject var desktop: DesktopTranslation
    @ObservedObject var model: TranslationModel
    let document: TranslatedDocument
    let close: () -> Void
    @Environment(\.displayScale) private var scale
    @State private var slowRecognition = false

    private var statusMessage: String {
        if model.phase == .recognizing && slowRecognition { return "首次加载系统识别模型较慢，请稍候（按 Esc 取消）" }
        if model.phase == .working && desktop.isPreviewingRecognizedText {
            let count = desktop.recognizedCharacterCount
            return count > 0 ? "已识别 \(count) 字，正在翻译…" : "已识别文字，正在翻译…"
        }
        return model.phase.message
    }

    var body: some View {
        let rtl = (desktop.showsOriginal || desktop.isPreviewingRecognizedText)
            ? desktop.sourceLanguage.isRightToLeft
            : desktop.targetLanguage.isRightToLeft
        GeometryReader { geo in
            ZStack {
                TranslatedScroll(document: document, blocks: desktop.visibleBlocks, size: geo.size,
                                 original: desktop.showsOriginal, previewing: desktop.isPreviewingRecognizedText, rtl: rtl)
                if !desktop.showsOriginal && !statusMessage.isEmpty {
                    statusPill
                }
                if !desktop.copyNotice.isEmpty {
                    copyPill.frame(maxHeight: .infinity, alignment: .top).padding(.top, 4)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
                .overlay {
                    Rectangle().strokeBorder(HandworkStyle.accent.opacity(0.56), lineWidth: HandworkStyle.hairline(scale))
                        .allowsHitTesting(false)
                }
                .accessibilityAction(.escape, close)
        }.ignoresSafeArea().clipped()
        .task(id: model.phase == .recognizing) {
            slowRecognition = false
            guard model.phase == .recognizing else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if !Task.isCancelled { slowRecognition = true }
        }
    }

    private var statusPill: some View {
        let shape = HandworkStyle.shape(15)
        return HStack(spacing: 7) {
            if model.phase == .working || model.phase == .recognizing {
                TranslationSpinner()
            } else {
                HandworkIcon("circle-alert", size: 13).foregroundStyle(HandworkStyle.warning).accessibilityHidden(true)
            }
            Text(verbatim: statusMessage).multilineTextAlignment(.center)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(HandworkStyle.textPrimary)
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(HandworkStyle.surface.opacity(0.84), in: shape)
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: HandworkStyle.hairline(scale)) }
        .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
        .environment(\.colorScheme, .dark)
        .padding(4)
        .allowsHitTesting(false)
    }

    private var copyPill: some View {
        let succeeded = desktop.copyNotice == "已复制"
        let tint = succeeded ? HandworkStyle.accent : HandworkStyle.danger
        return HandworkLabel(desktop.copyNotice, icon: succeeded ? "check" : "circle-alert", size: 11, weight: .semibold)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(succeeded ? HandworkStyle.inkAccent : HandworkStyle.dangerInk)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(succeeded ? HandworkStyle.softAccent : HandworkStyle.dangerSoft, in: Capsule())
            .overlay { Capsule().strokeBorder(tint.opacity(0.38), lineWidth: HandworkStyle.hairline(scale)) }
            .shadow(color: tint.opacity(0.26), radius: 4, y: 1)
            .allowsHitTesting(false)
    }
}

struct TranslationToolbar: View {
    // 原生菜单按钮会直接朗读图像描述。
    private static let moreIcon = Lucide.nsImage("ellipsis", size: 13.5, weight: .medium, accessibilityDescription: "更多操作")
    @ObservedObject var desktop: DesktopTranslation
    @ObservedObject var model: TranslationModel
    let copyAll: () -> Void
    let edit: () -> Void
    let close: () -> Void
    @State private var settingsOpen = false
    @State private var closeHovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let plate = HandworkStyle.shape(11)
        HStack(spacing: 3) {
            HStack(spacing: 1) {
                languagePicker("原文语言", selection: $desktop.source, automatic: "自动识别")
                HandworkIcon("arrow-right", size: 9.5, weight: .medium).foregroundStyle(HandworkStyle.textSecondary)
                    .accessibilityHidden(true)
                languagePicker("目标语言", selection: $desktop.target, automatic: "自动选择")
            }
            .background(HandworkStyle.surfaceElevated, in: HandworkStyle.shape(7))
            HandworkDivider(vertical: true).frame(height: 15).padding(.horizontal, 2)
            Button { desktop.showsOriginal.toggle() } label: {
                HandworkLabel(desktop.showsOriginal ? "显示译文" : "显示原图", icon: desktop.showsOriginal ? "align-left" : "image", size: 12)
                    .foregroundStyle(desktop.showsOriginal ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                    .padding(.horizontal, 7)
            }
            .background(desktop.showsOriginal ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated,
                        in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .disabled(desktop.original.isEmpty)
            let copyingOriginal = desktop.showsOriginal || desktop.isPreviewingRecognizedText
            Button(action: copyAll) { HandworkIcon("copy", size: 12.5) }
                .disabled(desktop.visibleBlocks.isEmpty)
                .accessibilityLabel(copyingOriginal ? "复制原文" : "复制译文")
                .help(copyingOriginal ? "复制全部原文" : "复制全部译文")
            Button(action: desktop.retry) { HandworkIcon("refresh-cw", size: 12.5) }
                .disabled(model.phase == .recognizing || model.phase == .working)
                .accessibilityLabel("重试").help("重新翻译")
            Menu {
                if model.results.count > 1 {
                    Section("显示译文") {
                        ForEach(model.results) { result in
                            Button(result.name) {
                                desktop.selectedService = result.id
                                desktop.showsOriginal = false
                            }.disabled(result.blocks.isEmpty)
                        }
                    }
                }
                Button(copyingOriginal ? "复制全部原文" : "复制全部译文", action: copyAll)
                    .disabled(desktop.visibleBlocks.isEmpty)
                Button("编辑原文…", action: edit).disabled(desktop.original.isEmpty)
                Button("翻译设置…") { settingsOpen = true }
            } label: {
                Image(nsImage: Self.moreIcon).renderingMode(.template)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary).frame(width: 24, height: 24).contentShape(Rectangle())
            }
                .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
                .accessibilityLabel("更多操作")
                .popover(isPresented: $settingsOpen) {
                    TranslationSettings(close: { settingsOpen = false }).frame(width: 430, height: 370)
                }
            Button(action: close) {
                HandworkIcon("x", size: 11.5, weight: .semibold)
                    .foregroundStyle(closeHovered ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(closeHovered ? HandworkStyle.dangerSoft : .clear, in: HandworkStyle.shape(8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { closeHovered = $0 }
            .accessibilityLabel("关闭").help("关闭（Esc）")
        }
        .controlSize(.small)
        .buttonStyle(HandworkGhostIconButtonStyle())
        .padding(.horizontal, 5).padding(.vertical, 4)
        .background {
            plate.fill(HandworkStyle.surface.opacity(0.80))
                .background(.regularMaterial, in: plate)
                .overlay { plate.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale)) }
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        }
        .padding(2)
    }

    private func languagePicker(_ title: String, selection: Binding<CaptureLanguage>, automatic: String) -> some View {
        TranslationLanguageMenu(title: title, selection: selection, choices: CaptureLanguage.allCases, automatic: automatic)
            .fixedSize()
    }
}
