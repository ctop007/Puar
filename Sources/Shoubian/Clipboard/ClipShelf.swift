import AppKit
import SwiftUI

@MainActor
final class ClipShelfModel: ObservableObject {
    @Published var items: [ClipItem] = []
    @Published var selected: UUID?
    @Published var edge = ClipPanelEdge.bottom
    var select: (ClipItem) -> Void = { _ in }
    var accept: (ClipItem) -> Void = { _ in }
    var actions: (ClipItem) -> Void = { _ in }
}

final class ClipShelfHost: NSHostingView<ClipShelf> {
    var typeToSearch: ((NSEvent) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.isClipSearchInput { typeToSearch?(event) }
        else { super.keyDown(with: event) }
    }
}

extension NSEvent {
    var isClipSearchInput: Bool {
        !modifierFlags.contains(.command) && characters?.unicodeScalars.first.map {
            !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700
        } == true
    }
}

struct ClipShelf: View {
    @ObservedObject var model: ClipShelfModel

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { geometry in
                ScrollView(model.edge.isHorizontal ? .horizontal : .vertical) {
                    if model.edge.isHorizontal {
                        LazyHStack(spacing: 12) {
                            cards(width: min(216, max(120, geometry.size.width - 32)),
                                  height: max(40, geometry.size.height - 24))
                        }
                        .padding(.horizontal, 16)
                        .frame(height: geometry.size.height)
                    } else {
                        LazyVStack(spacing: 12) {
                            cards(width: max(80, geometry.size.width - 32), height: 174)
                        }
                        .padding(.vertical, 12)
                        .frame(width: geometry.size.width)
                    }
                }
                .onChange(of: model.selected, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .onChange(of: model.edge) {
                    if let id = model.selected { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func cards(width: CGFloat, height: CGFloat) -> some View {
        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
            ClipShelfCard(item: item, index: index, selected: model.selected == item.id,
                          actions: { model.actions(item) })
                .frame(width: width, height: height)
                .onTapGesture(count: 2) { model.accept(item) }
                .onTapGesture { model.select(item) }
                .accessibilityAction { model.accept(item) }
                .id(item.id)
        }
    }
}

@MainActor
private enum ClipSourceIcon {
    private static let cache = NSCache<NSString, NSImage>()
    private static let bundleIDs = [
        "邮件": "com.apple.mail", "mail": "com.apple.mail", "safari": "com.apple.Safari",
        "备忘录": "com.apple.Notes", "notes": "com.apple.Notes", "访达": "com.apple.finder",
        "finder": "com.apple.finder", "预览": "com.apple.Preview", "preview": "com.apple.Preview",
        "xcode": "com.apple.dt.Xcode", "google chrome": "com.google.Chrome"
    ]

    static func image(for source: String) -> NSImage? {
        guard !source.isEmpty else { return nil }
        if let icon = cache.object(forKey: source as NSString) { return icon }
        let workspace = NSWorkspace.shared
        let url = workspace.runningApplications.first {
            $0.localizedName == source || $0.bundleIdentifier == source
        }?.bundleURL ?? (bundleIDs[source.lowercased()] ?? (source.contains(".") ? source : nil))
            .flatMap { workspace.urlForApplication(withBundleIdentifier: $0) }
        guard let url else { return nil }
        let icon = workspace.icon(forFile: url.path)
        cache.countLimit = 64
        cache.setObject(icon, forKey: source as NSString)
        return icon
    }
}

private struct ClipShelfCard: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    let actions: () -> Void

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var sourceIcon: NSImage?

    var body: some View {
        let kind = ClipContentKind(item)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header(kind)
            content(kind)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .background(Color(nsColor: selected ? ClipPalette.selection : ClipPalette.card))
        .clipShape(shape)
        .overlay {
            let strokeColor = selected
                ? Color(nsColor: ClipPalette.selectionEdge)
                : (hovered ? Color(nsColor: ClipPalette.accent).opacity(0.42) : Color(nsColor: ClipPalette.border))
            shape.strokeBorder(strokeColor,
                               lineWidth: selected ? 2 : (contrast == .increased ? 1.5 : 1 / displayScale))
                .allowsHitTesting(false)
        }
        .shadow(color: selected ? Color(nsColor: ClipPalette.accent).opacity(0.22) : .black.opacity(hovered ? 0.10 : 0.06),
                radius: selected ? 6 : (hovered ? 4 : 2.5), y: selected || hovered ? 2.5 : 1.8)
        .offset(y: hovered && !selected && !reduceMotion ? -1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .task(id: item.source) { sourceIcon = ClipSourceIcon.image(for: item.source) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(kind.title)，\(item.title)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func header(_ kind: ClipContentKind) -> some View {
        HStack(spacing: 7) {
            Image(systemName: kind.symbol)
                .font(.system(size: 12, weight: .medium))
                .accessibilityHidden(true)
            Text(verbatim: kind.title).font(.system(size: 11.5, weight: .semibold))
            Spacer(minLength: 4)
            Button(action: actions) {
                ZStack {
                    if let sourceIcon, !hovered {
                        Image(nsImage: sourceIcon).resizable().scaledToFit().frame(width: 23, height: 23)
                    } else {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
                            .frame(width: 22, height: 19)
                            .background(Color(nsColor: ClipPalette.card).opacity(0.78), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("记录操作").accessibilityLabel("记录操作")
        }
        .foregroundStyle(Color(nsColor: kind.ink))
        .padding(.leading, 13).padding(.trailing, 9).frame(height: 36)
        .background {
            LinearGradient(colors: [Color(nsColor: kind.tint), Color(nsColor: kind.tint).opacity(0.62)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }

    @ViewBuilder private func content(_ kind: ClipContentKind) -> some View {
        switch kind {
        case .color(let swatch):
            VStack(alignment: .leading, spacing: 3) {
                ClipSwatchPreview(swatch: swatch, cornerRadius: 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 3)
                Text(verbatim: swatch.hex)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(nsColor: ClipPalette.ink))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(verbatim: swatch.rgb)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(nsColor: ClipPalette.secondary))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
        case .image:
            if let thumbnail = item.thumbnail {
                ClipShelfPicture(id: item.id, thumbnail: thumbnail).equatable()
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .allowsHitTesting(false)
                    .accessibilityLabel(item.title)
            }
        case .link(let url):
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: url.host ?? "")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Color(nsColor: kind.ink))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color(nsColor: kind.tint), in: Capsule())
                Text(verbatim: Self.linkDetail(url))
                    .font(.system(size: 12)).lineSpacing(2).lineLimit(2)
                    .foregroundStyle(Color(nsColor: ClipPalette.secondary))
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
        case .text, .snippet:
            let preview = item.preview
            VStack(alignment: .leading, spacing: 4) {
                if !preview.isEmpty {
                    Text(verbatim: item.title)
                        .font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Color(nsColor: ClipPalette.ink))
                }
                Text(verbatim: preview.isEmpty ? String(item.text.prefix(420)) : preview)
                    .font(.system(size: preview.isEmpty ? 13.5 : 12.5)).lineSpacing(3).lineLimit(preview.isEmpty ? 5 : 3)
                    .foregroundStyle(Color(nsColor: preview.isEmpty ? ClipPalette.ink : ClipPalette.secondary))
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
        }
    }

    private static func linkDetail(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = nil
        parts.host = nil
        parts.user = nil
        parts.password = nil
        parts.port = nil
        let path = parts.string ?? ""
        return path.isEmpty || path == "/" ? url.absoluteString : path.removingPercentEncoding ?? path
    }

    private var footer: some View {
        HStack(spacing: 5) {
            let source = item.group.isEmpty ? item.source : item.group
            if !source.isEmpty {
                Text(verbatim: source).lineLimit(1).truncationMode(.middle)
                Circle().fill(Color(nsColor: ClipPalette.secondary).opacity(0.5)).frame(width: 2, height: 2)
            }
            Text(item.date, format: Calendar.current.isDateInToday(item.date) ?
                 Date.FormatStyle().hour().minute() : Date.FormatStyle().month().day())
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 3)
            if index < 9 {
                ClipShelfKeycap(number: index + 1)
                    .frame(width: ClipKeycapView.size.width, height: ClipKeycapView.size.height)
                    .allowsHitTesting(false)
            }
        }
        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Color(nsColor: ClipPalette.secondary))
        .padding(.horizontal, 12).frame(height: 28)
        .background(Color(nsColor: ClipPalette.canvas).opacity(0.5))
    }
}

private struct ClipShelfPicture: NSViewRepresentable, Equatable {
    let id: UUID
    let thumbnail: Data

    func makeNSView(context: Context) -> ClipMattedImageView {
        let view = ClipMattedImageView()
        view.margin = 0
        view.padding = 6
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: ClipMattedImageView, context: Context) {
        view.image = ClipThumbnailCache.image(for: id, data: thumbnail)
    }
}

private struct ClipShelfKeycap: NSViewRepresentable {
    let number: Int
    func makeNSView(context: Context) -> ClipKeycapView { ClipKeycapView() }
    func updateNSView(_ view: ClipKeycapView, context: Context) { view.number = number }
}
