import AppKit
import SwiftUI
import ImageIO

@MainActor
final class PinCollection: ObservableObject {
    @Published private(set) var pins = [PinnedImage]()
    let pasteboard: NSPasteboard
    var didCopy: (() -> Void)?
    var showTextFeedback: ((CaptureTextCopy, CGRect) -> Void)?
    private let defaults: UserDefaults
    private let library: URL
    private var manager: NSWindow?
    private var strips = [NSPanel]()
    private var next = 1
    private var session = UUID()

    init(pasteboard: NSPasteboard = .general, defaults: UserDefaults = .standard, library: URL? = nil) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.library = library ?? LocalStorageSummary.pinsDirectory
    }

    func add(_ snapshot: RegionSnapshot) {
        let pin = PinnedImage(snapshot, index: next, defaults: defaults)
        next += 1
        pin.collection = self
        pin.changed = { [weak self] in self?.refresh() }
        pin.closed = { [weak self, weak pin] in self?.pins.removeAll { $0 === pin }; self?.refresh() }
        pins.append(pin)
        pin.reveal()
    }

    func copy(_ pin: PinnedImage) -> Bool {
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

    func confirmCloseAll(from owner: NSWindow?) {
        guard let owner, owner.attachedSheet == nil, !pins.isEmpty else { return }
        let current = pins
        let alert = NSAlert()
        alert.messageText = "关闭全部 \(current.count) 张贴图？"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "全部关闭").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        owner.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: owner) { response in
            if response == .alertSecondButtonReturn { current.forEach { $0.close() } }
        }
    }
    func show() {
        if manager == nil {
            let window = NSWindow(contentRect:CGRect(x:0,y:0,width:425,height:330),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.title = "贴图"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PinManager(collection: self, owner: { [weak window] in window }))
            window.center(); manager = window
        }
        NSApp.activate(ignoringOtherApps:true); manager?.makeKeyAndOrderFront(nil)
    }
    func screenChanged() { pins.forEach { $0.constrain() }; refresh() }
    func shutdown() {
        session = UUID()
        pins.forEach { $0.close() }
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
                Label("\(hidden.count)", systemImage:"pin.fill")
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
                HandworkEmptyState(symbol: "pin", title: "暂无贴图", detail: "框选截图后选择“贴图”。")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 184), spacing: 12)], spacing: 12) {
                        ForEach(collection.pins.map(PinGalleryItem.init)) { item in
                            PinGalleryCard(item: item, copy: { collection.copy(item.pin) })
                        }
                    }.padding(14)
                }
            }
            HandworkDivider()
            HStack(spacing: 7) {
                Button { collection.openImages(from: owner(), inLibrary: true) } label: {
                    Label("打开贴图库…", systemImage: "folder")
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
    }
}

private struct PinGalleryItem: Identifiable {
    let pin: PinnedImage
    let image: NSImage
    let pixels: String
    let hidden: Bool
    let collapsed: Bool
    let textExtraction: PinnedImage.TextExtraction
    var id: UUID { pin.id }

    // 窗口用引用保存；网格保留一份显示值，折叠、隐藏、旋转后都能刷新同一张卡片。
    @MainActor init(_ pin: PinnedImage) {
        self.pin = pin
        image = pin.image
        pixels = "\(pin.bitmap.width) × \(pin.bitmap.height) px"
        hidden = pin.hidden
        collapsed = pin.collapsed
        textExtraction = pin.textExtraction
    }
}

private struct PinGalleryCard: View {
    let item: PinGalleryItem
    let copy: () -> Bool
    @State private var hovered = false
    @State private var copyFeedback: UUID?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        HandworkCard(padding: 9, elevated: true) {
            VStack(alignment: .leading, spacing: 8) {
                shape.fill(LinearGradient(colors: [HandworkStyle.canvas, HandworkStyle.surface],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .aspectRatio(1.75, contentMode: .fit)
                    .overlay {
                        Image(nsImage: item.image).resizable().interpolation(.high).scaledToFit()
                            .padding(6).accessibilityLabel(item.pin.name)
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale)) }
                HStack(spacing: 5) {
                    Text(verbatim: item.pin.name).font(HandworkStyle.cardTitle).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 0)
                    if item.hidden { HandworkBadge(text: "已隐藏", icon: "eye.slash") }
                    else if item.collapsed { HandworkBadge(text: "已折叠", icon: "rectangle.compress.vertical", tone: .warning) }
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
                    Button(action: item.pin.reveal) {
                        ViewThatFits(in: .horizontal) {
                            Label("定位", systemImage: "scope").fixedSize()
                            Image(systemName: "scope")
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle()).accessibilityLabel("定位").help("定位")
                    Button(item.hidden || item.collapsed ? "展开" : "折叠") {
                        if item.hidden || item.collapsed { item.pin.reveal() } else { item.pin.collapse() }
                    }.buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                    Spacer(minLength: 0)
                    extractButton
                    Button {
                        copyFeedback = copy() ? UUID() : nil
                    } label: {
                        Image(systemName: copyFeedback == nil ? "doc.on.doc" : "checkmark")
                            .foregroundStyle(copyFeedback == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .background(copyFeedback == nil ? .clear : HandworkStyle.softAccent,
                                in: HandworkStyle.shape(HandworkStyle.Radius.button))
                    .help(copyFeedback == nil ? "复制图片" : "已复制")
                    .accessibilityLabel("复制图片").accessibilityValue(copyFeedback == nil ? "" : "已复制")
                    Button(role: .destructive, action: item.pin.close) {
                        Image(systemName: "xmark").foregroundStyle(HandworkStyle.dangerInk)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .accessibilityLabel("关闭" + item.pin.name).help("关闭" + item.pin.name)
                }.controlSize(.small)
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
                Image(systemName: extracted ? "checkmark" : "text.viewfinder")
                    .foregroundStyle(extracted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            }
        }
        .buttonStyle(HandworkGhostIconButtonStyle())
        .background(extracted ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(HandworkStyle.Radius.button))
        .disabled(recognizing)
        .help(feedback ?? "提取文字").accessibilityLabel("提取文字").accessibilityValue(feedback ?? "")
    }
}
