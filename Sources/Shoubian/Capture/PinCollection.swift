import AppKit
import SwiftUI
import ImageIO

@MainActor
final class PinCollection: ObservableObject {
    @Published private(set) var pins = [PinnedImage]()
    let pasteboard: NSPasteboard
    var didCopy: (() -> Void)?
    var didSave: ((URL, CGRect) -> Void)?
    var showTextFeedback: ((CaptureTextCopy, CGRect) -> Void)?
    private let defaults: UserDefaults
    private let library: URL
    private var manager: NSWindow?
    private var managerCloseObserver: NSObjectProtocol?
    private var strips = [NSPanel]()
    private var next = 1
    private var session = UUID()

    init(pasteboard: NSPasteboard = .general, defaults: UserDefaults = .standard, library: URL? = nil) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.library = library ?? LocalStorageSummary.pinsDirectory
    }

    @discardableResult
    func add(_ snapshot: RegionSnapshot) -> PinnedImage {
        let pin = PinnedImage(snapshot, index: next, defaults: defaults)
        next += 1
        pin.collection = self
        pin.changed = { [weak self] in self?.refresh() }
        pin.closed = { [weak self, weak pin] in self?.pins.removeAll { $0 === pin }; self?.refresh() }
        pins.append(pin)
        pin.reveal()
        return pin
    }

    /// 将单张位图直接创建为悬浮贴图，居中显示在目标显示器上；超出可视区时等比缩放到屏内并保留原始 1:1 尺寸基准。
    @discardableResult
    func pin(image: CGImage, on screen: NSScreen? = nil) -> PinnedImage? {
        guard let targetScreen = screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return nil }
        let scale = max(1, targetScreen.backingScaleFactor)
        let actualSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let visible = targetScreen.visibleFrame
        let existingCount = pins.filter { !$0.hidden && !$0.collapsed && $0.screenID == targetScreen.captureDisplayID }.count
        let offset = CGFloat(existingCount % 8) * 16
        let rawFrame = CGRect(
            x: visible.midX - actualSize.width / 2 + offset,
            y: visible.midY - actualSize.height / 2 - offset,
            width: actualSize.width,
            height: actualSize.height
        )
        let pin = add(RegionSnapshot(image: image, frame: rawFrame))
        let maxW = max(160, visible.width * 0.82)
        let maxH = max(160, visible.height * 0.82)
        if pin.imageFrame.width > maxW || pin.imageFrame.height > maxH {
            let factor = min(maxW / pin.imageFrame.width, maxH / pin.imageFrame.height)
            pin.zoom(by: factor)
        }
        return pin
    }

    /// 将图片原始字节解码为已应用方向信息的 CGImage，供剪贴板图片贴图复用。
    nonisolated static func decodeImage(_ data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        if orientation != 1,
           let w = properties?[kCGImagePropertyPixelWidth] as? Int,
           let h = properties?[kCGImagePropertyPixelHeight] as? Int,
           w > 0, h > 0,
           let transformed = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: max(w, h),
               kCGImageSourceShouldCacheImmediately: true
           ] as CFDictionary) {
            return transformed
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    func copy(_ pin: PinnedImage) -> Bool {
        guard pin.canOutputImage() else { return false }
        guard CaptureController.copy(pin.bitmap, to: pasteboard) else {
            NSSound.beep()
            return false
        }
        pin.cancelTextExtraction()
        didCopy?()
        return true
    }

    func store(_ image: CGImage) async throws -> URL {
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let stem = CapturePNG.datedStem()
        return try await CapturePNG.write(image, to: library.appendingPathComponent(CapturePNG.filename(stem: stem)),
                                          automaticStem: stem)
    }

    func openImages(from owner: NSWindow?, inLibrary: Bool = false) {
        guard owner?.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if inLibrary {
            do { try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true) }
            catch { present(error, from: owner); return }
            panel.directoryURL = library
            panel.title = "贴图库"
        }
        let started = session
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak owner] response in
            guard response == .OK, let self, self.session == started,
                  let screen = owner?.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            let urls = panel.urls
            Task {
                for (i, url) in urls.enumerated() {
                    do {
                        let image = try await Task.detached(priority: .userInitiated) { try Self.readImage(url) }.value
                        guard self.session == started else { return }
                        let scale = screen.backingScaleFactor
                        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                        let offset = CGFloat(i % 8) * 16
                        self.add(RegionSnapshot(image: image, frame: CGRect(
                            x: screen.visibleFrame.midX - size.width / 2 + offset,
                            y: screen.visibleFrame.midY - size.height / 2 - offset, width: size.width, height: size.height)))
                    } catch {
                        guard self.session == started else { return }
                        self.present(error, from: owner)
                    }
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let owner { owner.makeKeyAndOrderFront(nil); panel.beginSheetModal(for: owner, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    nonisolated static func readImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url]) }
        return image
    }

    private func present(_ error: Error, from owner: NSWindow?) {
        let alert = NSAlert(error: error)
        if let owner, owner.isVisible, owner.attachedSheet == nil { alert.beginSheetModal(for: owner) { _ in } }
        else { alert.runModal() }
    }

    var hasHiddenPins: Bool { pins.contains(where: \.hidden) }
    func setAllHidden(_ hidden: Bool) {
        for pin in pins { pin.setHidden(hidden) }
        refresh()
    }

    var confirmClosingPins: (_ total: Int, _ edited: Int) -> Bool = { total, edited in
        let alert = NSAlert()
        alert.messageText = "关闭全部 \(total) 张贴图？"
        if edited > 0 { alert.informativeText = "其中 \(edited) 张贴图的标注尚未完成，关闭后会丢失。" }
        alert.addButton(withTitle: edited > 0 ? "继续编辑" : "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: edited > 0 ? "放弃标注并关闭" : "全部关闭").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    // 先统一征询，再由调用方关闭。后续退出检查被取消时不能提前销毁贴图。
    func canClosePins(askWhenUnedited: Bool = false) -> Bool {
        guard !pins.isEmpty else { return true }
        if let blocked = pins.first(where: { $0.writing || $0.window.attachedSheet != nil || $0.editor?.window.attachedSheet != nil }) {
            blocked.reveal()
            (blocked.editor?.window ?? blocked.window).makeKeyAndOrderFront(nil)
            return false
        }
        let drafts = pins.filter { $0.editor?.hasPendingChanges == true }
        guard askWhenUnedited || !drafts.isEmpty else { return true }
        guard confirmClosingPins(pins.count, drafts.count) else {
            drafts.first?.annotate()
            return false
        }
        return true
    }
    func confirmCloseAll(from owner: NSWindow?) {
        guard let owner, owner.attachedSheet == nil, !pins.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        owner.makeKeyAndOrderFront(nil)
        let current = pins
        guard canClosePins(askWhenUnedited: true) else { return }
        current.forEach { $0.close() }
    }
    func show() {
        if manager == nil {
            let window = NSWindow(contentRect:CGRect(x:0,y:0,width:425,height:330),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.title = "贴图"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PinManager(collection: self, owner: { [weak window] in window }))
            managerCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window, self.manager === window else { return }
                    if let observer = self.managerCloseObserver { NotificationCenter.default.removeObserver(observer) }
                    self.managerCloseObserver = nil
                    window.contentView = nil
                    self.manager = nil
                    MemoryRelief.releaseUnusedHeap()
                }
            }
            window.center(); manager = window
        }
        NSApp.activate(ignoringOtherApps:true); manager?.makeKeyAndOrderFront(nil)
    }
    func screenChanged() { pins.forEach { $0.constrain() }; refresh() }
    func shutdown() {
        session = UUID()
        pins.forEach { $0.close() }
        if let observer = managerCloseObserver { NotificationCenter.default.removeObserver(observer); managerCloseObserver = nil }
        manager?.contentView = nil; manager?.close(); manager = nil
        strips.forEach { $0.close() }; strips.removeAll()
    }
    private func refresh() {
        objectWillChange.send()
        strips.forEach { $0.close() }; strips.removeAll()
        for screen in NSScreen.screens {
            let hidden = pins.filter { $0.collapsed && !$0.hidden && $0.screenID == screen.captureDisplayID }
            guard !hidden.isEmpty else { continue }
            let r = CGRect(x:screen.visibleFrame.maxX-54,y:screen.visibleFrame.midY,width:54,height:32)
            let strip = NSPanel(contentRect:r,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            strip.level = .floating; strip.isOpaque = false; strip.backgroundColor = .clear
            strip.hidesOnDeactivate = false; strip.isReleasedWhenClosed = false
            strip.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            strip.contentView = NSHostingView(rootView:Button { hidden.forEach { $0.reveal() } } label: {
                HandworkLabel("\(hidden.count)", icon: "pin", size: 12)
            }.help("展开折叠的贴图"))
            strip.setFrame(r,display:true); strip.orderFrontRegardless(); strips.append(strip)
        }
    }
}

struct PinManager: View {
    @ObservedObject var collection: PinCollection
    var owner: () -> NSWindow? = { NSApp.keyWindow }

    var body: some View {
        VStack(spacing: 0) {
            if collection.pins.isEmpty {
                HandworkEmptyState(symbol: "pin", title: "暂无贴图", detail: "框选截图或从剪贴板图片中选择“贴图到桌面”。")
                    .frame(maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let horizontal = geometry.size.height < 245 || (collection.pins.count == 1 && geometry.size.width < 600)
                    let previewWidth = horizontal ? min(150, max(90, geometry.size.width * 0.28)) : nil
                    let columns = horizontal ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 184), spacing: 12)]
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(collection.pins.map(PinGalleryItem.init)) { item in
                                PinGalleryCard(item: item, previewWidth: previewWidth, copy: { collection.copy(item.pin) })
                            }
                        }.padding(horizontal ? 10 : 14)
                    }
                }
            }
            HandworkDivider()
            HStack(spacing: 7) {
                Button { collection.openImages(from: owner(), inLibrary: true) } label: {
                    HandworkLabel("打开贴图库…", icon: "folder")
                }.buttonStyle(HandworkSecondaryButtonStyle())
                Spacer(minLength: 0)
                if !collection.pins.isEmpty {
                    Button(collection.hasHiddenPins ? "显示全部" : "隐藏全部") {
                        collection.setAllHidden(!collection.hasHiddenPins)
                    }.buttonStyle(HandworkSecondaryButtonStyle())
                    Button("关闭全部贴图…", role: .destructive) {
                        collection.confirmCloseAll(from: owner())
                    }.buttonStyle(HandworkDestructiveButtonStyle())
                }
            }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 9)
        }
        .frame(minWidth: 340, minHeight: 185)
        .foregroundStyle(HandworkStyle.textPrimary).tint(HandworkStyle.accent)
        .handworkSlimScrollbars()
    }
}

private struct PinGalleryItem: Identifiable {
    let pin: PinnedImage
    let image: NSImage
    let pixels: String
    let hidden: Bool
    let collapsed: Bool
    let editing: Bool
    let writing: Bool
    var editTitle: String { editing ? "继续标注" : "标注" }
    let textExtraction: PinnedImage.TextExtraction
    var id: UUID { pin.id }

    // 窗口用引用保存；网格保留一份显示值，折叠、隐藏、旋转后都能刷新同一张卡片。
    @MainActor init(_ pin: PinnedImage) {
        self.pin = pin
        image = pin.image
        pixels = "\(pin.bitmap.width) × \(pin.bitmap.height) px"
        hidden = pin.hidden
        collapsed = pin.collapsed
        editing = pin.editor != nil
        writing = pin.writing
        textExtraction = pin.textExtraction
    }
}

private struct PinGalleryCard: View {
    let item: PinGalleryItem
    let previewWidth: CGFloat?
    let copy: () -> Bool
    @State private var hovered = false
    @State private var copyFeedback: UUID?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        HandworkCard(padding: 9, elevated: true) {
            let layout = previewWidth == nil ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button(action: item.pin.reveal) {
                    shape.fill(LinearGradient(colors: [HandworkStyle.canvas, HandworkStyle.surface],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .aspectRatio(1.75, contentMode: .fit)
                    .overlay {
                        Image(nsImage: item.image).resizable().interpolation(.high).scaledToFit()
                            .padding(6).accessibilityLabel(item.pin.name)
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale)) }
                }
                .buttonStyle(.plain)
                .frame(width: previewWidth)
                .accessibilityLabel("定位" + item.pin.name).help("在桌面显示" + item.pin.name)
                .contextMenu {
                    Button(item.editTitle, action: item.pin.annotate)
                    Button("保存到贴图库", action: item.pin.saveToLibrary)
                        .disabled(item.editing || item.writing)
                }
                details
            }
        }
        .overlay {
            HandworkStyle.shape(HandworkStyle.Radius.card)
                .strokeBorder(hovered ? HandworkStyle.accent.opacity(0.5) : .clear, lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copyFeedback = nil
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text(verbatim: item.pin.name).font(HandworkStyle.cardTitle).monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                if item.writing { HandworkBadge(text: "保存中", icon: "circle-arrow-down") }
                else if item.editing { HandworkBadge(text: "标注中", icon: "pen-tool") }
                else if item.hidden { HandworkBadge(text: "已隐藏", icon: "eye-off") }
                else if item.collapsed { HandworkBadge(text: "已折叠", icon: "fold-vertical", tone: .warning) }
            }
            HStack(spacing: 4) {
                HandworkBadge(text: item.pixels)
                Spacer(minLength: 0)
                if let feedback = item.textExtraction.feedback {
                    Text(verbatim: feedback).font(HandworkStyle.micro).lineLimit(1)
                        .foregroundStyle(extracted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                } else if copyFeedback != nil {
                    Text("已复制").font(HandworkStyle.micro).foregroundStyle(HandworkStyle.inkAccent)
                        .accessibilityHidden(true)
                }
            }
            HandworkDivider()
            HStack(spacing: 3) {
                Button(action: item.pin.annotate) {
                    ViewThatFits(in: .horizontal) {
                        HandworkLabel(item.editTitle, icon: "pen-tool", size: 12).fixedSize()
                        HandworkIcon("pen-tool", size: 12.5)
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).accessibilityLabel(item.editTitle).help(item.editTitle)
                Button(item.hidden || item.collapsed ? "展开" : "折叠") {
                    if item.hidden || item.collapsed { item.pin.reveal() } else { item.pin.collapse() }
                }.buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                Spacer(minLength: 0)
                extractButton
                Button {
                    copyFeedback = copy() ? UUID() : nil
                } label: {
                    HandworkIcon(copyFeedback == nil ? "copy" : "check", size: 12.5)
                        .foregroundStyle(copyFeedback == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .background(copyFeedback == nil ? .clear : HandworkStyle.softAccent,
                            in: HandworkStyle.shape(HandworkStyle.Radius.button))
                .disabled(item.editing)
                .help(item.editing ? "完成标注后可复制图片" : (copyFeedback == nil ? "复制图片" : "已复制"))
                .accessibilityLabel("复制图片").accessibilityValue(copyFeedback == nil ? "" : "已复制")
                Button(role: .destructive, action: item.pin.requestClose) {
                    HandworkIcon("x", size: 12.5).foregroundStyle(HandworkStyle.dangerInk)
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .disabled(item.writing)
                .accessibilityLabel("关闭" + item.pin.name).help("关闭" + item.pin.name)
            }.controlSize(.small)
        }
    }

    private var extracted: Bool {
        if case .finished(.copied) = item.textExtraction { return true }
        return false
    }

    private var extractButton: some View {
        let recognizing = item.textExtraction == .recognizing
        let feedback = recognizing ? "正在识别文字" : item.textExtraction.feedback
        return Button {
            copyFeedback = nil
            Task { await item.pin.copyRecognizedText() }
        } label: {
            if recognizing {
                ProgressView().controlSize(.mini)
            } else {
                HandworkIcon(extracted ? "check" : "scan-text", size: 12.5)
                    .foregroundStyle(extracted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            }
        }
        .buttonStyle(HandworkGhostIconButtonStyle())
        .background(extracted ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(HandworkStyle.Radius.button))
        .disabled(recognizing || item.editing)
        .help(item.editing ? "完成标注后可提取文字" : (feedback ?? "提取文字"))
        .accessibilityLabel("提取文字").accessibilityValue(feedback ?? "")
    }
}
