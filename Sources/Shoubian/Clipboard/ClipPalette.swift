import AppKit
import SwiftUI

enum ClipPalette {
    static let surface = color("Surface", 0xFFFFFF, 0x1D2220)
    static let canvas = color("Canvas", 0xF6F7F5, 0x161A18)
    static let card = color("Card", 0xFFFFFF, 0x242A27)
    static var selection: NSColor { HandworkStyle.nsSoftAccent }
    static var accent: NSColor { HandworkStyle.nsAccent }
    static var selectionEdge: NSColor { accent }
    static var accentInk: NSColor { HandworkStyle.nsInkAccent }
    static let ink = color("Ink", 0x181C1A, 0xEEF2F0)
    static let secondary = color("Secondary", 0x5E6862, 0x9CA8A2)
    static let border = color("Border", 0xDFE5E1, 0x333C38)
    static let tabThumb = color("TabThumb", 0xFFFFFF, 0x1D3A30)
    static var textTint: NSColor { HandworkStyle.nsSoftAccent }
    static let linkInk = color("LinkInk", 0x485BA7, 0xACBCFF)
    static let linkTint = color("LinkTint", 0xECEFFE, 0x262D42)
    static let imageInk = color("ImageInk", 0x85571B, 0xEDBF80)
    static let imageTint = color("ImageTint", 0xFAF0DE, 0x3A2E20)
    static let snippetInk = color("SnippetInk", 0x386A42, 0xA4DCA6)
    static let snippetTint = color("SnippetTint", 0xEDF5E9, 0x29392A)
    static let checkerBase = color("CheckerBase", 0xF8F8F8, 0x393939)
    static let checkerAlternate = color("CheckerAlternate", 0xDADADA, 0x515151)

    private static func color(_ name: String, _ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: NSColor.Name("Clipboard" + name)) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }

    @MainActor static func hairline(in view: NSView) -> CGFloat {
        1 / (view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1)
    }
}

struct ClipColorSwatch {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: Double
    private let inputAlpha: String?

    private static let function = #/
        (?i:(rgba?)) \(
            \h* ([0-9]+) \h* ,
            \h* ([0-9]+) \h* ,
            \h* ([0-9]+) \h*
            (?: , \h* (1(?:\.0+)?|0(?:\.[0-9]+)?|\.[0-9]+) \h* )?
        \)
    /#

    init?(_ text: String) {
        self.init(trimmed: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    fileprivate init?(trimmed text: String) {
        switch text.first {
        case "#":
            let digits = text.dropFirst()
            let length = digits.utf8.count
            guard [3, 4, 6, 8].contains(length), digits.allSatisfy(\.isHexDigit) else { return nil }
            let expanded = length <= 4 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            guard let value = UInt32(expanded, radix: 16) else { return nil }
            let rgba = expanded.count == 8 ? value : (value << 8) | 0xFF
            red = UInt8(rgba >> 24)
            green = UInt8(truncatingIfNeeded: rgba >> 16)
            blue = UInt8(truncatingIfNeeded: rgba >> 8)
            alpha = Double(rgba & 0xFF) / 255
            inputAlpha = nil
        case "r", "R":
            guard let match = text.wholeMatch(of: Self.function) else { return nil }
            let (_, name, r, g, b, a) = match.output
            guard (name.count == 4) == (a != nil),
                  let red = UInt8(r), let green = UInt8(g), let blue = UInt8(b) else { return nil }
            self.red = red
            self.green = green
            self.blue = blue
            if let a {
                guard let value = Double(a), (0...1).contains(value) else { return nil }
                alpha = value
                inputAlpha = a.first == "." ? "0" + a : String(a)
            } else {
                alpha = 1
                inputAlpha = nil
            }
        default:
            return nil
        }
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }

    var color: Color { Color(nsColor: nsColor) }

    var hex: String {
        let base = String(format: "#%02X%02X%02X", red, green, blue)
        return alpha < 1 ? base + String(format: "%02X", Int((alpha * 255).rounded())) : base
    }

    var rgb: String {
        let components = "\(red), \(green), \(blue)"
        guard alpha < 1 else { return "RGB(\(components))" }
        // 十六进制的透明度用三位小数即可还原原字节；函数输入保留其原始精度。
        let opacity = inputAlpha ?? alpha.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...3)))
        return "RGBA(\(components), \(opacity))"
    }
}

struct ClipSwatchPreview: View {
    let swatch: ClipColorSwatch
    let cornerRadius: CGFloat
    var checkSize: CGFloat = 8
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        swatch.color
            .background {
                if swatch.alpha < 1 {
                    ClipboardTransparencyGrid(side: checkSize, base: Color(nsColor: ClipPalette.checkerBase),
                                              ink: Color(nsColor: ClipPalette.checkerAlternate))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: ClipPalette.ink).opacity(0.22), lineWidth: 1 / scale))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ClipboardTransparencyGrid: View {
    var side: CGFloat = 9
    var base = HandworkStyle.surfaceElevated
    var ink = HandworkStyle.stroke.opacity(0.55)

    static func checks(in size: CGSize, side: CGFloat) -> Path {
        var squares = Path()
        for row in 0..<Int(ceil(size.height / side)) {
            for column in stride(from: row % 2, to: Int(ceil(size.width / side)), by: 2) {
                squares.addRect(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
            }
        }
        return squares
    }

    var body: some View {
        Canvas { context, size in
            context.fill(Self.checks(in: size, side: side), with: .color(ink))
        }.background(base).accessibilityHidden(true)
    }
}

extension ClipItem {
    var singleLineText: String? {
        guard !isImage, text.contains(where: \.isNewline) else { return nil }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func replacingText(with text: String) -> ClipItem {
        ClipItem(id: id, text: text, source: source, date: date, name: name, group: group)
    }
}

enum ClipContentKind {
    case text, link(URL), image, snippet, color(ClipColorSwatch)

    init(_ item: ClipItem, snippet: Bool = false) {
        if item.isImage { self = .image; return }
        let string = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let swatch = ClipColorSwatch(trimmed: string) { self = .color(swatch); return }
        if snippet || !item.group.isEmpty { self = .snippet; return }
        if string.prefix(4).lowercased() == "http", let url = URL(string: string),
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
           string.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
            self = .link(url)
        } else {
            self = .text
        }
    }

    var title: String {
        switch self {
        case .text: "文本"
        case .link: "链接"
        case .image: "图片"
        case .snippet: "片段"
        case .color: "颜色"
        }
    }
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .snippet: "bookmark.fill"
        case .color: "eyedropper"
        }
    }
    var ink: NSColor {
        switch self {
        case .text, .color: ClipPalette.accentInk
        case .link: ClipPalette.linkInk
        case .image: ClipPalette.imageInk
        case .snippet: ClipPalette.snippetInk
        }
    }
    var tint: NSColor {
        switch self {
        case .text, .color: ClipPalette.textTint
        case .link: ClipPalette.linkTint
        case .image: ClipPalette.imageTint
        case .snippet: ClipPalette.snippetTint
        }
    }
}

final class ClipKeycapView: NSView {
    static let size = NSSize(width: 26, height: 17)
    var number: Int? {
        didSet {
            isHidden = number == nil
            setAccessibilityElement(number != nil)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(number.map { "⌘\($0)" })
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    override var intrinsicContentSize: NSSize { number == nil ? .zero : Self.size }

    override func draw(_ dirtyRect: NSRect) {
        guard let number else { return }
        let pixel = ClipPalette.hairline(in: self)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: pixel / 2, dy: pixel / 2), xRadius: 5, yRadius: 5)
        ClipPalette.canvas.setFill()
        path.fill()
        ClipPalette.border.setStroke()
        path.lineWidth = pixel
        path.stroke()
        let text = NSAttributedString(string: "⌘\(number)", attributes: SafeDrawingFont.attributes(
            font: SafeDrawingFont.monospacedDigitSystem(ofSize: 10.5, weight: .medium),
            foregroundColor: ClipPalette.secondary
        ))
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded()))
    }
}

final class ClipPanelSurface: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func updateLayer() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 14
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            layer.backgroundColor = ClipPalette.surface.cgColor
            layer.borderColor = ClipPalette.border.cgColor
            layer.borderWidth = ClipPalette.hairline(in: self)
        }
    }
}

/// 只替换分段器的绘制，点击、键盘导航和辅助功能仍由原生控件处理。
final class ClipTabCell: NSSegmentedCell {
    override func draw(withFrame frame: NSRect, in controlView: NSView) {
        guard segmentCount > 0 else { return }
        let pixel = ClipPalette.hairline(in: controlView)
        let track = frame.insetBy(dx: pixel, dy: pixel)
        let outline = NSBezierPath(roundedRect: track, xRadius: 8, yRadius: 8)
        ClipPalette.canvas.setFill()
        outline.fill()
        ClipPalette.border.setStroke()
        outline.lineWidth = pixel
        outline.stroke()

        let slots = track.insetBy(dx: 2, dy: 2)
        let width = slots.width / CGFloat(segmentCount)
        for index in 0..<segmentCount {
            let position = controlView.userInterfaceLayoutDirection == .rightToLeft ? segmentCount - index - 1 : index
            let segment = CGRect(x: slots.minX + CGFloat(position) * width, y: slots.minY, width: width, height: slots.height)
            let selected = isSelected(forSegment: index)
            if selected {
                let thumb = NSBezierPath(roundedRect: segment, xRadius: 6, yRadius: 6)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.05)
                shadow.shadowBlurRadius = 2
                shadow.shadowOffset = NSSize(width: 0, height: -0.5)
                shadow.set()
                ClipPalette.tabThumb.setFill()
                thumb.fill()
                NSGraphicsContext.restoreGraphicsState()
                ClipPalette.accent.withAlphaComponent(0.28).setStroke()
                thumb.lineWidth = pixel
                thumb.stroke()
            }
            let text = NSAttributedString(string: label(forSegment: index) ?? "", attributes: SafeDrawingFont.attributes(
                font: SafeDrawingFont.system(ofSize: controlSize == .small ? 11.5 : 12, weight: selected ? .semibold : .medium),
                foregroundColor: selected ? ClipPalette.accentInk : ClipPalette.secondary
            ))
            let size = text.size()
            text.draw(at: CGPoint(x: (segment.midX - size.width / 2).rounded(), y: (segment.midY - size.height / 2).rounded()))
        }
    }
}
