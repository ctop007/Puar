import AppKit
import CoreGraphics
import Foundation

/// 统一的官方 Lucide 矢量图标渲染目录，在主应用与访达扩展间共享高保真几何绘制。
package enum LucideIconCatalog {
    /// 图标视觉字重档位，用于计算光学自适应描边粗细。
    package enum StrokeWeight: Int, Hashable, Sendable {
        case light = -1
        case regular = 0
        case medium = 1
        case semibold = 2
        case bold = 3
    }

    private struct GeometryPaths: @unchecked Sendable {
        let strokePath: CGPath
        let fillPath: CGPath?
    }

    private struct ImageKey: Hashable {
        let name: String
        let sizeTenths: Int
        let weight: StrokeWeight
    }

    private static let lock = NSLock()
    private static var geometryCache = [String: GeometryPaths]()
    private static var imageCache = [ImageKey: NSImage]()

    /// 解析规范化的 Lucide 图标标识，兼容语义别名映射。
    package static func canonicalName(for rawName: String) -> String {
        if definitions[rawName] != nil { return rawName }
        if let mapped = aliases[rawName] { return mapped }
        return rawName
    }

    /// 判断指定图标标识是否已收录在矢量图标目录中。
    package static func contains(_ rawName: String) -> Bool {
        let key = canonicalName(for: rawName)
        return definitions[key] != nil
    }

    /// 根据显示字号与字重计算 24×24 基准空间下的光学描边宽度，保证大小尺寸视觉灰度一致。
    package static func opticalStrokeWidth(for pointSize: CGFloat, weight: StrokeWeight) -> CGFloat {
        let base: CGFloat
        if pointSize <= 10.5 {
            base = 2.24
        } else if pointSize <= 13.0 {
            base = 2.08
        } else if pointSize <= 16.0 {
            base = 1.98
        } else if pointSize <= 22.0 {
            base = 1.86
        } else {
            base = 1.72
        }
        let delta: CGFloat = switch weight {
        case .light: -0.22
        case .regular: 0.0
        case .medium: 0.08
        case .semibold: 0.20
        case .bold: 0.34
        }
        return max(1.35, min(2.65, base + delta))
    }

    /// 生成支持系统动态着色与高分屏矢量重绘的模板 NSImage。
    package static func templateImage(
        _ rawName: String,
        size: CGFloat = 14,
        weight: StrokeWeight = .regular,
        accessibilityDescription: String? = nil
    ) -> NSImage? {
        let keyName = canonicalName(for: rawName)
        guard definitions[keyName] != nil else { return nil }
        let clampedSize = max(6, size)
        let cacheKey = ImageKey(name: keyName, sizeTenths: Int((clampedSize * 10).rounded()), weight: weight)
        if accessibilityDescription == nil {
            lock.lock()
            if let cached = imageCache[cacheKey] {
                lock.unlock()
                return cached
            }
            lock.unlock()
        }
        guard let geometry = geometry(for: keyName) else { return nil }
        let strokeWidth = opticalStrokeWidth(for: clampedSize, weight: weight)
        let canvasSize = NSSize(width: clampedSize, height: clampedSize)
        let image = NSImage(size: canvasSize, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawGeometry(geometry, in: ctx, rect: rect, strokeWidth: strokeWidth, color: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        if accessibilityDescription == nil {
            lock.lock()
            if imageCache.count >= 512 { imageCache.removeAll(keepingCapacity: true) }
            imageCache[cacheKey] = image
            lock.unlock()
        }
        return image
    }

    /// 直接在指定 CoreGraphics 上下文（翻转坐标系，左上角为原点）中绘制矢量图标。
    package static func draw(
        _ rawName: String,
        in ctx: CGContext,
        rect: CGRect,
        weight: StrokeWeight = .regular,
        color: CGColor
    ) -> Bool {
        let keyName = canonicalName(for: rawName)
        guard let geometry = geometry(for: keyName) else { return false }
        let side = min(rect.width, rect.height)
        let strokeWidth = opticalStrokeWidth(for: side, weight: weight)
        drawGeometry(geometry, in: ctx, rect: rect, strokeWidth: strokeWidth, color: color)
        return true
    }

    private static func drawGeometry(
        _ geometry: GeometryPaths,
        in ctx: CGContext,
        rect: CGRect,
        strokeWidth: CGFloat,
        color: CGColor
    ) {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return }
        // 预留极微小的光学安全边距，防止大线宽下圆头线帽在 24×24 边缘被裁切。
        let inset = side * 0.02
        let usable = max(1, side - inset * 2)
        let scale = usable / 24.0
        let offsetX = rect.minX + (rect.width - usable) * 0.5
        let offsetY = rect.minY + (rect.height - usable) * 0.5

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.translateBy(x: offsetX, y: offsetY)
        ctx.scaleBy(x: scale, y: scale)

        if !geometry.strokePath.isEmpty {
            ctx.addPath(geometry.strokePath)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(strokeWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        if let fillPath = geometry.fillPath, !fillPath.isEmpty {
            ctx.addPath(fillPath)
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private static func geometry(for canonicalKey: String) -> GeometryPaths? {
        lock.lock()
        if let cached = geometryCache[canonicalKey] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let spec = definitions[canonicalKey] else { return nil }
        let parsed = parseGeometry(spec)
        lock.lock()
        geometryCache[canonicalKey] = parsed
        lock.unlock()
        return parsed
    }

    private static func parseGeometry(_ spec: String) -> GeometryPaths {
        let stroke = CGMutablePath()
        var fill: CGMutablePath?
        let tokens = spec.split(separator: " ")
        var index = 0
        func nextFloat() -> CGFloat {
            guard index < tokens.count, let value = Double(tokens[index]) else { return 0 }
            index += 1
            return CGFloat(value)
        }
        while index < tokens.count {
            let op = tokens[index]
            index += 1
            switch op {
            case "M":
                let x = nextFloat(), y = nextFloat()
                stroke.move(to: CGPoint(x: x, y: y))
            case "L":
                let x = nextFloat(), y = nextFloat()
                stroke.addLine(to: CGPoint(x: x, y: y))
            case "Q":
                let cx = nextFloat(), cy = nextFloat(), x = nextFloat(), y = nextFloat()
                stroke.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case "C":
                let x1 = nextFloat(), y1 = nextFloat(), x2 = nextFloat(), y2 = nextFloat(), x = nextFloat(), y = nextFloat()
                stroke.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
            case "Z":
                stroke.closeSubpath()
            case "R":
                let x = nextFloat(), y = nextFloat(), w = nextFloat(), h = nextFloat(), r = nextFloat()
                let rect = CGRect(x: x, y: y, width: w, height: h)
                let clamped = min(max(0, r), min(w, h) * 0.5)
                if clamped > 0 {
                    stroke.addRoundedRect(in: rect, cornerWidth: clamped, cornerHeight: clamped)
                } else {
                    stroke.addRect(rect)
                }
            case "O":
                let cx = nextFloat(), cy = nextFloat(), rx = nextFloat(), ry = nextFloat()
                stroke.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
            case "D":
                let cx = nextFloat(), cy = nextFloat(), r = nextFloat()
                let target = fill ?? CGMutablePath()
                target.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                fill = target
            default:
                break
            }
        }
        return GeometryPaths(strokePath: stroke, fillPath: fill)
    }

    private static let aliases: [String: String] = [
        "1.circle": "list-ordered",
        "accessibility": "accessibility",
        "app": "app-window",
        "app.dashed": "square-dashed",
        "arrow.clockwise": "refresh-cw",
        "arrow.counterclockwise": "rotate-ccw",
        "arrow.down": "arrow-down",
        "arrow.down.circle": "circle-arrow-down",
        "arrow.down.circle.fill": "circle-arrow-down",
        "arrow.down.wide.short": "arrow-down-wide-narrow",
        "arrow.left": "arrow-left",
        "arrow.left.arrow.right": "arrow-left-right",
        "arrow.right": "arrow-right",
        "arrow.triangle.2.circlepath": "refresh-cw",
        "arrow.triangle.branch": "git-branch",
        "arrow.up": "arrow-up",
        "arrow.up.arrow.down": "arrow-up-down",
        "arrow.up.arrow.down.circle": "arrow-up-down",
        "arrow.up.circle": "circle-arrow-up",
        "arrow.up.circle.fill": "circle-arrow-up",
        "arrow.up.forward.app": "external-link",
        "arrow.up.forward.square": "square-arrow-out-up-right",
        "arrow.up.right": "arrow-up-right",
        "arrow.up.right.square": "square-arrow-out-up-right",
        "arrow.up.to.line": "arrow-up-to-line",
        "arrow.uturn.backward": "undo-2",
        "arrow.uturn.backward.circle": "rotate-ccw",
        "arrow.uturn.forward": "redo-2",
        "arrow.uturn.left": "corner-up-left",
        "arrowshape.turn.up.right": "forward",
        "bold": "bold",
        "bolt": "zap",
        "bolt.shield.fill": "shield-check",
        "book": "book-open",
        "book.pages": "book-open-text",
        "bookmark": "bookmark",
        "bookmark.fill": "bookmark",
        "building.2.fill": "building-2",
        "calendar": "calendar",
        "calendar.badge.clock": "calendar-clock",
        "character.book.closed": "clipboard-type",
        "character.bubble": "languages",
        "character.bubble.fill": "languages",
        "chart.pie.fill": "chart-pie",
        "checkerboard.rectangle": "grid-2x2",
        "checklist": "list-todo",
        "checklist.checked": "list-checks",
        "checkmark": "check",
        "checkmark.circle": "circle-check",
        "checkmark.circle.fill": "circle-check-big",
        "checkmark.seal.fill": "badge-check",
        "checkmark.shield": "shield-check",
        "checkmark.shield.fill": "shield-check",
        "checkmark.square.fill": "square-check-big",
        "chevron.down": "chevron-down",
        "chevron.left": "chevron-left",
        "chevron.left.forwardslash.chevron.right": "code-xml",
        "chevron.right": "chevron-right",
        "chevron.up": "chevron-up",
        "chevron.up.chevron.down": "chevrons-up-down",
        "circle": "circle",
        "circle.fill": "dot-fill",
        "clipboard": "clipboard",
        "clock": "clock",
        "clock.arrow.circlepath": "history",
        "command": "command",
        "computermouse": "mouse",
        "cpu": "cpu",
        "cube.fill": "box",
        "cup.and.saucer.fill": "coffee",
        "cursorarrow": "mouse-pointer",
        "cursorarrow.click.2": "mouse-pointer-click",
        "desktopcomputer": "monitor",
        "dice": "dices",
        "display": "monitor",
        "display.trianglebadge.exclamationmark": "monitor-off",
        "doc": "file",
        "doc.on.doc": "copy",
        "doc.plaintext": "file-text",
        "doc.text": "file-text",
        "doc.text.magnifyingglass": "file-search",
        "doc.zipper": "file-archive",
        "document": "file",
        "document.badge.plus": "file-plus",
        "document.on.document": "files",
        "ellipsis": "ellipsis",
        "ellipsis.circle": "circle-ellipsis",
        "eraser": "eraser",
        "exclamationmark.circle": "circle-alert",
        "exclamationmark.circle.fill": "circle-alert",
        "exclamationmark.octagon.fill": "octagon-alert",
        "exclamationmark.triangle": "triangle-alert",
        "exclamationmark.triangle.fill": "triangle-alert",
        "externaldrive": "database",
        "eye": "eye",
        "eye.slash": "eye-off",
        "eyedropper": "pipette",
        "face.smiling": "smile",
        "fanblades": "fan",
        "film": "film",
        "film.stack": "film",
        "flag": "flag",
        "folder": "folder",
        "folder.badge.gearshape": "folder-cog",
        "folder.badge.plus": "folder-plus",
        "folder.badge.questionmark": "folder-search",
        "folder.fill": "folder",
        "gauge.with.dots.needle.50percent": "gauge",
        "gearshape": "settings",
        "gearshape.2": "cog",
        "gearshape.2.fill": "cog",
        "globe": "globe",
        "h.square": "heading-2",
        "hammer": "hammer",
        "hammer.fill": "hammer",
        "hand.raised": "shield-check",
        "hand.raised.fill": "shield-check",
        "highlighter": "highlighter",
        "info.circle": "info",
        "info.circle.fill": "info",
        "internaldrive": "hard-drive",
        "iphone": "smartphone",
        "iphone.radiowaves.left.and.right": "monitor-smartphone",
        "iphone.slash": "wifi-off",
        "italic": "italic",
        "key.fill": "key-round",
        "laptopcomputer": "laptop",
        "line.3.horizontal": "grip-vertical",
        "line.3.horizontal.decrease": "list-filter",
        "link": "link",
        "list.bullet": "list",
        "list.bullet.rectangle": "list-todo",
        "list.clipboard": "clipboard-list",
        "list.number": "list-ordered",
        "lock.fill": "lock",
        "macwindow": "app-window-mac",
        "macwindow.badge.plus": "app-window",
        "magnifyingglass": "search",
        "memorychip": "memory-stick",
        "menubar.rectangle": "panel-top",
        "mic": "mic",
        "mic.fill": "mic",
        "mic.slash": "mic-off",
        "minus.circle": "circle-minus",
        "network": "globe",
        "nosign": "ban",
        "note.text": "notebook-text",
        "number": "hash",
        "paintpalette": "palette",
        "paperplane": "send",
        "paperplane.fill": "send",
        "pause.circle": "circle-pause",
        "pause.circle.fill": "circle-pause",
        "pause.fill": "pause",
        "pencil": "pencil",
        "pencil.circle": "pen-line",
        "pencil.tip": "pen-tool",
        "person.fill": "user",
        "photo": "image",
        "photo.badge.plus": "image-plus",
        "photo.on.rectangle": "images",
        "pin": "pin",
        "pin.fill": "pin",
        "play.circle.fill": "circle-play",
        "play.fill": "play",
        "plus": "plus",
        "plus.circle": "circle-plus",
        "point.3.connected.trianglepath.dotted": "waypoints",
        "power": "power",
        "power.circle": "power",
        "qrcode.viewfinder": "qr-code",
        "questionmark.app.dashed": "circle-help",
        "record.circle": "circle-dot",
        "rectangle.compress.vertical": "fold-vertical",
        "rectangle.expand.vertical": "unfold-vertical",
        "rectangle.grid.2x2": "layout-grid",
        "rectangle.split.2x1": "columns-2",
        "return": "corner-down-left",
        "safari": "compass",
        "server.rack": "server",
        "shippingbox": "package",
        "shippingbox.fill": "package",
        "sidebar.left": "panel-left",
        "slider.horizontal.3": "sliders-horizontal",
        "snowflake": "snowflake",
        "sparkles": "sparkles",
        "sparkles.rectangle.stack": "wand-sparkles",
        "speaker.wave.2": "volume-2",
        "square": "square",
        "square.and.arrow.down": "download",
        "square.and.arrow.up": "upload",
        "square.and.pencil": "square-pen",
        "square.grid.2x2": "layout-grid",
        "square.stack.3d.up": "layers",
        "square.stack.3d.up.fill": "layers",
        "star.fill": "star",
        "stop.circle": "circle-stop",
        "stop.fill": "square",
        "stopwatch": "timer",
        "sun.max": "sun",
        "sun.max.fill": "sun",
        "swift": "bird",
        "switch.2": "sliders-horizontal",
        "t.square": "type",
        "tag": "tag",
        "terminal": "terminal",
        "terminal.fill": "terminal",
        "text.alignleft": "align-left",
        "text.cursor": "text-cursor-input",
        "text.quote": "quote",
        "text.viewfinder": "scan-text",
        "textformat.abc": "arrow-down-az",
        "thermometer.medium": "thermometer",
        "timer": "timer",
        "translate": "languages",
        "trash": "trash-2",
        "tray": "inbox",
        "tray.and.arrow.down": "inbox",
        "tray.and.arrow.up": "upload",
        "video": "video",
        "viewfinder": "scan",
        "waveform": "audio-lines",
        "waveform.path.ecg": "globe",
        "wifi": "wifi",
        "wifi.slash": "wifi-off",
        "xmark": "x",
        "xmark.bin.fill": "trash-2",
        "xmark.circle": "circle-x",
        "xmark.circle.fill": "circle-x",
    ]

    /// 官方 Lucide v1.97.0 图标标准化矢量几何表（24×24 坐标空间）。
    package static let definitions: [String: String] = [
        "accessibility": "M 13.76 17.5 C 14.336 15.614 13.751 13.566 12.265 12.27 C 10.779 10.974 8.67 10.672 6.88 11.5 M 18 19 L 18 13.22 C 18 12.921 17.865 12.637 17.634 12.447 C 17.402 12.257 17.098 12.181 16.804 12.24 L 13 13 M 4.24 14.5 C 3.664 16.386 4.249 18.434 5.735 19.73 C 7.221 21.026 9.33 21.328 11.12 20.5 M 5 8 L 7.527 5.473 C 7.814 5.187 8.244 5.102 8.618 5.258 L 13.42 7.258 C 13.561 7.316 13.667 7.436 13.709 7.583 C 13.751 7.729 13.724 7.887 13.635 8.011 L 11.14 11.5 D 16 4 1",
        "activity": "M 22 12 L 19.52 12 C 18.622 11.998 17.833 12.595 17.59 13.46 L 15.24 21.82 C 15.209 21.927 15.111 22 15 22 C 14.889 22 14.791 21.927 14.76 21.82 L 9.24 2.18 C 9.209 2.073 9.111 2 9 2 C 8.889 2 8.791 2.073 8.76 2.18 L 6.41 10.54 C 6.168 11.401 5.384 11.997 4.49 12 L 2 12",
        "align-left": "M 21 5 L 3 5 M 15 12 L 3 12 M 17 19 L 3 19",
        "app-window": "R 2 4 20 16 2 M 14 4 L 14 8 M 18 4 L 18 8 M 2 8 L 22 8",
        "app-window-mac": "R 2 4 20 16 2 M 6 8 L 6.01 8 M 10 8 L 10.01 8 M 14 8 L 14.01 8",
        "arrow-down": "M 12 5 L 12 19 M 19 12 L 12 19 L 5 12",
        "arrow-down-az": "M 3 16 L 7 20 L 11 16 M 7 20 L 7 4 M 20 8 L 15 8 M 15 10 L 15 6.5 C 15 5.119 16.119 4 17.5 4 C 18.881 4 20 5.119 20 6.5 L 20 10 M 15 14 L 20 14 L 15 20 L 20 20",
        "arrow-down-wide-narrow": "M 3 16 L 7 20 L 11 16 M 7 20 L 7 4 M 11 4 L 21 4 M 11 8 L 18 8 M 11 12 L 15 12",
        "arrow-left": "M 12 19 L 5 12 L 12 5 M 19 12 L 5 12",
        "arrow-left-right": "M 8 3 L 4 7 L 8 11 M 4 7 L 20 7 M 16 21 L 20 17 L 16 13 M 20 17 L 4 17",
        "arrow-left-to-line": "M 3 19 L 3 5 M 13 6 L 7 12 L 13 18 M 7 12 L 21 12",
        "arrow-right": "M 5 12 L 19 12 M 12 5 L 19 12 L 12 19",
        "arrow-right-to-line": "M 17 12 L 3 12 M 11 18 L 17 12 L 11 6 M 21 5 L 21 19",
        "arrow-up": "M 5 12 L 12 5 L 19 12 M 12 19 L 12 5",
        "arrow-up-down": "M 21 16 L 17 20 L 13 16 M 17 20 L 17 4 M 3 8 L 7 4 L 11 8 M 7 4 L 7 20",
        "arrow-up-right": "M 7 7 L 17 7 L 17 17 M 7 17 L 17 7",
        "arrow-up-to-line": "M 5 3 L 19 3 M 18 13 L 12 7 L 6 13 M 12 7 L 12 21",
        "audio-lines": "M 2 10 L 2 13 M 6 6 L 6 17 M 10 3 L 10 21 M 14 8 L 14 15 M 18 5 L 18 18 M 22 10 L 22 13",
        "badge-check": "M 3.85 8.62 C 3.553 7.284 3.961 5.889 4.929 4.922 C 5.898 3.955 7.294 3.551 8.63 3.85 C 9.365 2.7 10.635 2.005 12 2.005 C 13.365 2.005 14.635 2.7 15.37 3.85 C 16.708 3.549 18.106 3.955 19.076 4.924 C 20.045 5.894 20.451 7.292 20.15 8.63 C 21.3 9.365 21.995 10.635 21.995 12 C 21.995 13.365 21.3 14.635 20.15 15.37 C 20.449 16.706 20.045 18.102 19.078 19.071 C 18.111 20.039 16.716 20.447 15.38 20.15 C 14.646 21.304 13.373 22.003 12.005 22.003 C 10.637 22.003 9.364 21.304 8.63 20.15 C 7.294 20.449 5.898 20.045 4.929 19.078 C 3.961 18.111 3.553 16.716 3.85 15.38 C 2.691 14.647 1.989 13.371 1.989 12 C 1.989 10.629 2.691 9.353 3.85 8.62 M 16 9 L 10.5 14.5 L 8 12",
        "ban": "O 12 12 10 10 M 4.929 4.929 L 19.07 19.071",
        "bird": "M 16 7 L 16.01 7 M 3.4 18 L 12 18 C 16.418 18 20 14.418 20 10 L 20 7 C 20.005 5.251 18.873 3.702 17.205 3.175 C 15.537 2.648 13.721 3.266 12.72 4.7 L 2 20 M 20 7 L 22 7.5 L 20 8 M 10 18 L 10 21 M 14 17.75 L 14 21 M 7 18 C 9.526 18 11.782 16.417 12.642 14.042 C 13.501 11.666 12.781 9.007 10.84 7.39",
        "bold": "M 6 12 L 15 12 C 17.209 12 19 13.791 19 16 C 19 18.209 17.209 20 15 20 L 7 20 C 6.448 20 6 19.552 6 19 L 6 5 C 6 4.448 6.448 4 7 4 L 14 4 C 16.209 4 18 5.791 18 8 C 18 10.209 16.209 12 14 12",
        "book-open": "M 12 5 L 12 21 M 20.001 19 C 21.105 18.999 22 18.104 22 17 L 22 5 C 22 3.896 21.105 3.001 20.001 3 L 16 3.002 C 14.427 3.002 12.945 3.742 12 5 C 11.056 3.741 9.574 3 8 3 L 4 3 C 2.895 3 2 3.895 2 5 L 2 17 C 2 18.104 2.895 18.999 3.999 19 L 8 19 C 9.574 19 11.056 19.741 12 21 C 12.944 19.741 14.426 19 16 19 Z",
        "book-open-text": "M 12 5 L 12 21 M 16 13 L 18 13 M 16 9 L 18 9 M 20.001 19 C 21.105 18.999 22 18.104 22 17 L 22 5 C 22 3.896 21.105 3.001 20.001 3 L 16 3.002 C 14.427 3.002 12.945 3.742 12 5 C 11.056 3.741 9.574 3 8 3 L 4 3 C 2.895 3 2 3.895 2 5 L 2 17 C 2 18.104 2.895 18.999 3.999 19 L 8 19 C 9.574 19 11.056 19.741 12 21 C 12.944 19.741 14.426 19 16 19 Z M 6 13 L 8 13 M 6 9 L 8 9",
        "bookmark": "M 17 3 C 18.105 3 19 3.895 19 5 L 19 20 C 19 20.356 18.81 20.686 18.502 20.865 C 18.194 21.043 17.813 21.045 17.504 20.868 L 12.992 18.29 C 12.377 17.939 11.623 17.939 11.008 18.29 L 6.496 20.868 C 6.187 21.045 5.806 21.043 5.498 20.865 C 5.19 20.686 5 20.356 5 20 L 5 5 C 5 3.895 5.895 3 7 3 Z",
        "bot": "M 12 8 L 12 4 L 8 4 R 4 8 16 12 2 M 2 14 L 4 14 M 20 14 L 22 14 M 15 13 L 15 15 M 9 13 L 9 15",
        "box": "M 21 8 C 20.999 7.286 20.618 6.627 20 6.27 L 13 2.27 C 12.381 1.913 11.619 1.913 11 2.27 L 4 6.27 C 3.382 6.627 3.001 7.286 3 8 L 3 16 C 3.001 16.714 3.382 17.373 4 17.73 L 11 21.73 C 11.619 22.087 12.381 22.087 13 21.73 L 20 17.73 C 20.618 17.373 20.999 16.714 21 16 Z M 3.3 7 L 12 12 L 20.7 7 M 12 22 L 12 12",
        "brush-cleaning": "M 16 22 L 15 18 M 19 14 C 19.552 14 20 13.552 20 13 L 20 12 C 20 10.895 19.105 10 18 10 L 15 10 C 14.448 10 14 9.552 14 9 L 14 4 C 14 2.895 13.105 2 12 2 C 10.895 2 10 2.895 10 4 L 10 9 C 10 9.552 9.552 10 9 10 L 6 10 C 4.895 10 4 10.895 4 12 L 4 13 C 4 13.552 4.448 14 5 14 M 19 14 L 5 14 L 3.027 20.767 C 2.956 21.065 3.025 21.379 3.214 21.619 C 3.404 21.86 3.694 22 4 22 L 20 22 C 20.306 22 20.596 21.86 20.786 21.619 C 20.975 21.379 21.044 21.065 20.973 20.767 Z M 8 22 L 9 18",
        "building-2": "M 10 12 L 14 12 M 10 8 L 14 8 M 14 21 L 14 18 C 14 16.895 13.105 16 12 16 C 10.895 16 10 16.895 10 18 L 10 21 M 6 10 L 4 10 C 2.895 10 2 10.895 2 12 L 2 19 C 2 20.105 2.895 21 4 21 L 20 21 C 21.105 21 22 20.105 22 19 L 22 9 C 22 7.895 21.105 7 20 7 L 18 7 M 6 21 L 6 5 C 6 3.895 6.895 3 8 3 L 16 3 C 17.105 3 18 3.895 18 5 L 18 21",
        "calendar": "M 8 2 L 8 5 M 16 2 L 16 5 R 3 3 18 18 2 M 3 9 L 21 9",
        "calendar-clock": "M 16 2 L 16 5 M 17 15.5 L 17 17.2 L 18 17.825 M 21 8.936 L 21 5 C 21 3.895 20.105 3 19 3 L 5 3 C 3.895 3 3 3.895 3 5 L 3 19 C 3 20.105 3.895 21 5 21 L 8.935 21 M 3 9 L 12.873 9 M 8 2 L 8 5 O 17 17 5 5",
        "chart-pie": "M 21 12 C 21.552 12 22.005 11.551 21.95 11.002 C 21.475 6.269 17.731 2.525 12.997 2.051 C 12.447 1.996 11.999 2.449 11.999 3.001 L 11.999 11.001 C 11.999 11.553 12.447 12.001 12.999 12.001 Z M 21.21 15.89 C 19.46 20.029 15.164 22.492 10.708 21.912 C 6.252 21.331 2.73 17.849 2.099 13.4 C 1.467 8.951 3.881 4.627 8 2.83",
        "check": "M 20 6 L 9 17 L 4 12",
        "check-check": "M 18 6 L 7 17 L 2 12 M 22 10 L 14.5 17.5 L 13 16",
        "chevron-down": "M 6 9 L 12 15 L 18 9",
        "chevron-left": "M 15 18 L 9 12 L 15 6",
        "chevron-right": "M 9 18 L 15 12 L 9 6",
        "chevron-up": "M 18 15 L 12 9 L 6 15",
        "chevrons-up-down": "M 7 15 L 12 20 L 17 15 M 7 9 L 12 4 L 17 9",
        "circle": "O 12 12 10 10",
        "circle-alert": "O 12 12 10 10 M 12 8 L 12 12 M 12 16 L 12.01 16",
        "circle-arrow-down": "O 12 12 10 10 M 12 8 L 12 16 M 8 12 L 12 16 L 16 12",
        "circle-arrow-up": "O 12 12 10 10 M 16 12 L 12 8 L 8 12 M 12 16 L 12 8",
        "circle-check": "O 12 12 10 10 M 16 9 L 10.5 14.5 L 8 12",
        "circle-check-big": "M 21.801 10 C 22.742 14.619 20.33 19.267 16.013 21.157 C 11.695 23.047 6.643 21.666 3.888 17.841 C 1.133 14.017 1.423 8.788 4.584 5.291 C 7.744 1.794 12.917 0.979 17 3.335 M 9 11 L 12 14 L 22 4",
        "circle-dot": "O 12 12 1 1 O 12 12 10 10",
        "circle-ellipsis": "O 12 12 10 10 M 17 12 L 17.01 12 M 12 12 L 12.01 12 M 7 12 L 7.01 12",
        "circle-help": "O 12 12 10 10 M 9 9.5 C 9 8.119 10.343 7 12 7 C 13.657 7 15 8.119 15 9.5 C 15 11.5 13 11.5 12 13 M 12 17 L 12.01 17",
        "circle-minus": "O 12 12 10 10 M 8 12 L 16 12",
        "circle-pause": "O 12 12 10 10 M 10 15 L 10 9 M 14 15 L 14 9",
        "circle-play": "M 9 9.003 C 8.999 8.642 9.193 8.308 9.507 8.13 C 9.822 7.952 10.208 7.957 10.517 8.144 L 15.514 11.141 C 15.817 11.321 16.002 11.648 16.002 12 C 16.002 12.352 15.817 12.679 15.514 12.859 L 10.517 15.856 C 10.208 16.043 9.821 16.048 9.507 15.87 C 9.192 15.692 8.999 15.358 9 14.996 Z O 12 12 10 10",
        "circle-plus": "O 12 12 10 10 M 8 12 L 16 12 M 12 8 L 12 16",
        "circle-stop": "O 12 12 10 10 R 9 9 6 6 1",
        "circle-x": "O 12 12 10 10 M 15 9 L 9 15 M 9 9 L 15 15",
        "clipboard": "R 8 2 8 4 1 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 20 C 20 21.105 19.105 22 18 22 L 6 22 C 4.895 22 4 21.105 4 20 L 4 6 C 4 4.895 4.895 4 6 4 L 8 4",
        "clipboard-check": "R 8 2 8 4 1 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 20 C 20 21.105 19.105 22 18 22 L 6 22 C 4.895 22 4 21.105 4 20 L 4 6 C 4 4.895 4.895 4 6 4 L 8 4 M 9 14 L 11 16 L 15 12",
        "clipboard-copy": "M 15 11 L 12 14 L 15 17 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 10 M 20 14 L 12 14 M 8 4 L 6 4 C 4.895 4 4 4.895 4 6 L 4 20 C 4 21.105 4.895 22 6 22 L 18 22 C 19.105 22 20 21.105 20 20 L 20 18 R 8 2 8 4 1",
        "clipboard-list": "R 8 2 8 4 1 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 20 C 20 21.105 19.105 22 18 22 L 6 22 C 4.895 22 4 21.105 4 20 L 4 6 C 4 4.895 4.895 4 6 4 L 8 4 M 12 11 L 16 11 M 12 16 L 16 16 M 8 11 L 8.01 11 M 8 16 L 8.01 16",
        "clipboard-paste": "M 12 14 L 20 14 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 8.37 M 17 17 L 20 14 L 17 11 M 8 4 L 6 4 C 4.895 4 4 4.895 4 6 L 4 20 C 4 21.105 4.895 22 6 22 L 18 22 C 19.105 22 20 21.105 20 20 L 20 19.63 R 8 2 8 4 1",
        "clipboard-plus": "R 8 2 8 4 1 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 20 C 20 21.105 19.105 22 18 22 L 6 22 C 4.895 22 4 21.105 4 20 L 4 6 C 4 4.895 4.895 4 6 4 L 8 4 M 9 14 L 15 14 M 12 17 L 12 11",
        "clipboard-type": "R 8 2 8 4 1 M 16 4 L 18 4 C 19.105 4 20 4.895 20 6 L 20 20 C 20 21.105 19.105 22 18 22 L 6 22 C 4.895 22 4 21.105 4 20 L 4 6 C 4 4.895 4.895 4 6 4 L 8 4 M 9 12 L 9 11 L 15 11 L 15 12 M 11 17 L 13 17 M 12 11 L 12 17",
        "clock": "O 12 12 10 10 M 12 6 L 12 12 L 16 14",
        "cloud-download": "M 12 21 L 12 13 M 5 16.748 C 2.482 14.992 1.402 11.801 2.335 8.877 C 3.269 5.953 5.999 3.978 9.068 4.006 C 12.137 4.034 14.83 6.059 15.71 9 L 17.5 9 C 19.691 9.001 21.563 10.58 21.933 12.739 C 22.304 14.898 21.065 17.011 19 17.742 M 9 18 L 12 21 L 15 18",
        "code": "M 16 18 L 22 12 L 16 6 M 8 6 L 2 12 L 8 18",
        "code-xml": "M 18 16 L 22 12 L 18 8 M 6 8 L 2 12 L 6 16 M 14.5 4 L 9.5 20",
        "coffee": "M 10 2 L 10 4 M 14 2 L 14 4 M 16 8 C 16.552 8 17 8.448 17 9 L 17 17 C 17 19.209 15.209 21 13 21 L 7 21 C 4.791 21 3 19.209 3 17 L 3 9 C 3 8.448 3.448 8 4 8 L 18 8 C 20.209 8 22 9.791 22 12 C 22 14.209 20.209 16 18 16 L 17 16 M 6 2 L 6 4",
        "cog": "M 11 10.27 L 7 3.34 M 11 13.73 L 7 20.66 M 12 22 L 12 20 M 12 2 L 12 4 M 14 12 L 22 12 M 17 20.66 L 16 18.93 M 17 3.34 L 16 5.07 M 2 12 L 4 12 M 20.66 17 L 18.93 16 M 20.66 7 L 18.93 8 M 3.34 17 L 5.07 16 M 3.34 7 L 5.07 8 O 12 12 2 2 O 12 12 8 8",
        "columns-2": "R 3 3 18 18 2 M 12 3 L 12 21",
        "columns-3": "R 3 3 18 18 2 M 9 3 L 9 21 M 15 3 L 15 21",
        "command": "M 15 6 L 15 18 C 15 19.657 16.343 21 18 21 C 19.657 21 21 19.657 21 18 C 21 16.343 19.657 15 18 15 L 6 15 C 4.343 15 3 16.343 3 18 C 3 19.657 4.343 21 6 21 C 7.657 21 9 19.657 9 18 L 9 6 C 9 4.343 7.657 3 6 3 C 4.343 3 3 4.343 3 6 C 3 7.657 4.343 9 6 9 L 18 9 C 19.657 9 21 7.657 21 6 C 21 4.343 19.657 3 18 3 C 16.343 3 15 4.343 15 6",
        "compass": "O 12 12 10 10 M 16.24 7.76 L 14.436 13.171 C 14.237 13.768 13.768 14.237 13.171 14.436 L 7.76 16.24 L 9.564 10.829 C 9.763 10.232 10.232 9.763 10.829 9.564 Z",
        "copy": "R 8 8 14 14 2 M 4 16 C 2.9 16 2 15.1 2 14 L 2 4 C 2 2.9 2.9 2 4 2 L 14 2 C 15.1 2 16 2.9 16 4",
        "corner-down-left": "M 20 4 L 20 11 C 20 13.209 18.209 15 16 15 L 4 15 M 9 10 L 4 15 L 9 20",
        "corner-up-left": "M 20 20 L 20 13 C 20 10.791 18.209 9 16 9 L 4 9 M 9 14 L 4 9 L 9 4",
        "cpu": "M 12 20 L 12 22 M 12 2 L 12 4 M 17 20 L 17 22 M 17 2 L 17 4 M 2 12 L 4 12 M 2 17 L 4 17 M 2 7 L 4 7 M 20 12 L 22 12 M 20 17 L 22 17 M 20 7 L 22 7 M 7 20 L 7 22 M 7 2 L 7 4 R 4 4 16 16 2 R 8 8 8 8 1",
        "crop": "M 6 2 L 6 16 C 6 17.105 6.895 18 8 18 L 22 18 M 18 22 L 18 8 C 18 6.895 17.105 6 16 6 L 2 6",
        "crosshair": "O 12 12 10 10 M 22 12 L 18 12 M 6 12 L 2 12 M 12 6 L 12 2 M 12 22 L 12 18",
        "database": "O 12 5 9 3 M 3 5 L 3 19 C 3 20.657 7.029 22 12 22 C 16.971 22 21 20.657 21 19 L 21 5 M 3 12 C 3 13.657 7.029 15 12 15 C 16.971 15 21 13.657 21 12",
        "dices": "R 2 10 12 12 2 M 17.92 14 L 21.42 10.5 C 22.189 9.648 22.189 8.352 21.42 7.5 L 16.42 2.58 C 15.568 1.811 14.272 1.811 13.42 2.58 L 10 6 M 6 18 L 6.01 18 M 10 14 L 10.01 14 M 15 6 L 15.01 6 M 18 9 L 18.01 9",
        "disc": "O 12 12 10 10 O 12 12 2 2",
        "dot-fill": "D 12 12 6",
        "download": "M 12 15 L 12 3 M 21 15 L 21 19 C 21 20.105 20.105 21 19 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 15 M 7 10 L 12 15 L 17 10",
        "earth": "M 21.54 15 L 17 15 C 15.895 15 15 15.895 15 17 L 15 21.54 M 7 3.34 L 7 5 C 7 6.657 8.343 8 10 8 C 11.105 8 12 8.895 12 10 C 12 11.1 12.9 12 14 12 C 15.105 12 16 11.105 16 10 C 16 8.9 16.9 8 18 8 L 21.17 8 M 11 21.95 L 11 18 C 11 16.895 10.105 16 9 16 C 7.895 16 7 15.105 7 14 L 7 13 C 7 11.895 6.105 11 5 11 L 2.05 11 O 12 12 10 10",
        "ellipsis": "O 12 12 1 1 O 19 12 1 1 O 5 12 1 1",
        "ellipsis-vertical": "O 12 12 1 1 O 12 5 1 1 O 12 19 1 1",
        "eraser": "M 21 21 L 8 21 C 7.467 21.001 6.956 20.79 6.58 20.413 L 2.586 16.414 C 1.805 15.633 1.805 14.367 2.586 13.586 L 12.586 3.586 C 12.961 3.211 13.47 3 14.001 3 C 14.531 3 15.04 3.211 15.415 3.586 L 21.414 9.586 C 22.195 10.367 22.195 11.633 21.414 12.414 L 12.834 21 M 5.082 11.09 L 13.91 19.918",
        "external-link": "M 15 3 L 21 3 L 21 9 M 10 14 L 21 3 M 18 13 L 18 19 C 18 20.105 17.105 21 16 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 8 C 3 6.895 3.895 6 5 6 L 11 6",
        "eye": "M 2.062 12.348 C 1.979 12.123 1.979 11.877 2.062 11.652 C 3.722 7.627 7.646 5.001 12 5.001 C 16.354 5.001 20.278 7.627 21.938 11.652 C 22.021 11.877 22.021 12.123 21.938 12.348 C 20.278 16.373 16.354 18.999 12 18.999 C 7.646 18.999 3.722 16.373 2.062 12.348 O 12 12 3 3",
        "eye-off": "M 10.733 5.076 C 15.52 4.506 20.101 7.194 21.938 11.651 C 22.021 11.876 22.021 12.122 21.938 12.347 C 21.57 13.238 21.084 14.075 20.494 14.837 M 14.084 14.158 C 12.907 15.295 11.036 15.279 9.879 14.121 C 8.721 12.964 8.705 11.093 9.842 9.916 M 17.479 17.499 C 14.795 19.089 11.553 19.434 8.594 18.446 C 5.635 17.457 3.251 15.232 2.062 12.348 C 1.979 12.123 1.979 11.877 2.062 11.652 C 2.949 9.502 4.509 7.697 6.508 6.509 M 2 2 L 22 22",
        "fan": "M 10.827 16.379 C 8.686 17.461 6.11 17.183 4.249 15.671 C 2.387 14.159 1.588 11.694 2.209 9.377 L 7.621 10.827 C 6.539 8.686 6.817 6.11 8.329 4.249 C 9.841 2.387 12.306 1.588 14.623 2.209 L 13.173 7.621 C 15.314 6.539 17.89 6.817 19.751 8.329 C 21.613 9.841 22.412 12.306 21.791 14.623 L 16.379 13.173 C 17.461 15.314 17.183 17.89 15.671 19.751 C 14.159 21.613 11.694 22.412 9.377 21.791 Z M 12 12 L 12 12.01",
        "file": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8",
        "file-archive": "M 13.659 22 L 18 22 C 19.105 22 20 21.105 20 20 L 20 8 C 20.002 7.36 19.747 6.746 19.294 6.294 L 15.706 2.706 C 15.254 2.253 14.64 1.998 14 2 L 6 2 C 4.895 2 4 2.895 4 4 L 4 15.5 M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 8 12 L 8 11 M 8 18 L 8 16 M 8 7 L 8 6 O 8 20 2 2",
        "file-audio": "M 4 6.835 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.64 1.998 15.254 2.253 15.706 2.706 L 19.294 6.294 C 19.747 6.746 20.002 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 L 17.657 22 M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 2 19 C 2 17.895 2.895 17 4 17 C 5.105 17 6 17.895 6 19 L 6 20 C 6 21.105 5.105 22 4 22 C 2.895 22 2 21.105 2 20 L 2 16 C 2 12.686 4.686 10 8 10 C 11.314 10 14 12.686 14 16 L 14 20 C 14 21.105 13.105 22 12 22 C 10.895 22 10 21.105 10 20 L 10 19 C 10 17.895 10.895 17 12 17 C 13.105 17 14 17.895 14 19",
        "file-check": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 9 15 L 11 17 L 15 13",
        "file-code": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 10 12.5 L 8 15 L 10 17.5 M 14 12.5 L 16 15 L 14 17.5",
        "file-plus": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 9 15 L 15 15 M 12 18 L 12 12",
        "file-search": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 O 11.5 14.5 2.5 2.5 M 13.3 16.3 L 15 18",
        "file-text": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 10 9 L 8 9 M 16 13 L 8 13 M 16 17 L 8 17",
        "file-up": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 12 12 L 12 18 M 15 15 L 12 12 L 9 15",
        "file-video": "M 6 22 C 4.895 22 4 21.105 4 20 L 4 4 C 4 2.895 4.895 2 6 2 L 14 2 C 14.639 1.999 15.253 2.253 15.704 2.706 L 19.292 6.294 C 19.746 6.745 20.001 7.36 20 8 L 20 20 C 20 21.105 19.105 22 18 22 Z M 14 2 L 14 7 C 14 7.552 14.448 8 15 8 L 20 8 M 15.033 13.44 C 15.233 13.556 15.356 13.769 15.356 14 C 15.356 14.231 15.233 14.444 15.033 14.56 L 10.968 16.912 C 10.768 17.028 10.522 17.028 10.322 16.912 C 10.122 16.796 9.999 16.583 10 16.352 L 10 11.648 C 10 11.417 10.122 11.204 10.322 11.089 C 10.521 10.973 10.767 10.973 10.967 11.088 Z",
        "files": "M 15 2 L 11 2 C 9.895 2 9 2.895 9 4 L 9 15 C 9 16.105 9.895 17 11 17 L 19 17 C 20.105 17 21 16.105 21 15 L 21 8 M 16.706 2.706 C 16.254 2.253 15.64 1.998 15 2 L 15 7 C 15 7.552 15.448 8 16 8 L 21 8 C 21.002 7.36 20.747 6.746 20.294 6.294 Z M 5 7 C 3.895 7 3 7.895 3 9 L 3 20 C 3 21.105 3.895 22 5 22 L 13 22 C 13.715 22 14.375 21.619 14.732 21",
        "film": "R 3 3 18 18 2 M 7 3 L 7 21 M 3 7.5 L 7 7.5 M 3 12 L 21 12 M 3 16.5 L 7 16.5 M 17 3 L 17 21 M 17 7.5 L 21 7.5 M 17 16.5 L 21 16.5",
        "flag": "M 4 22 L 4 4 C 4 3.685 4.148 3.389 4.4 3.2 C 5.439 2.421 6.702 2 8 2 C 11 2 13 4 15.333 4 Q 17.333 4 18.4 3.2 C 18.703 2.973 19.108 2.936 19.447 3.106 C 19.786 3.275 20 3.621 20 4 L 20 14 C 20 14.315 19.852 14.611 19.6 14.8 C 18.561 15.579 17.298 16 16 16 C 13 16 11 14 8 14 C 6.524 14 5.1 14.544 4 15.528",
        "flame": "M 12 3 Q 13 7 16 9.5 Q 19 12 19 15 C 19 18.866 15.866 22 12 22 C 8.134 22 5 18.866 5 15 C 5 13.918 5.351 12.865 6 12 C 6 13.381 7.119 14.5 8.5 14.5 C 9.881 14.5 11 13.381 11 12 C 11 10 9.5 9 9.5 7 Q 9.5 5 12 3",
        "focus": "O 12 12 3 3 M 3 7 L 3 5 C 3 3.895 3.895 3 5 3 L 7 3 M 17 3 L 19 3 C 20.105 3 21 3.895 21 5 L 21 7 M 21 17 L 21 19 C 21 20.105 20.105 21 19 21 L 17 21 M 7 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 17",
        "fold-vertical": "M 10 12 L 8 12 M 12 22 L 12 16 M 12 8 L 12 2 M 15 19 L 12 16 L 9 19 M 15 5 L 12 8 L 9 5 M 16 12 L 14 12 M 22 12 L 20 12 M 4 12 L 2 12",
        "folder": "M 20 20 C 21.105 20 22 19.105 22 18 L 22 8 C 22 6.895 21.105 6 20 6 L 12.1 6 C 11.42 6.007 10.784 5.668 10.41 5.1 L 9.6 3.9 C 9.23 3.338 8.603 3 7.93 3 L 4 3 C 2.895 3 2 3.895 2 5 L 2 18 C 2 19.105 2.895 20 4 20 Z",
        "folder-cog": "M 10.3 20 L 4 20 C 2.895 20 2 19.105 2 18 L 2 5 C 2 3.895 2.895 3 4 3 L 7.98 3 C 8.66 2.993 9.296 3.332 9.67 3.9 L 10.33 5.1 C 10.7 5.662 11.327 6 12 6 L 20 6 C 21.105 6 22 6.895 22 8 L 22 11.3 M 14.305 19.53 L 15.228 19.148 M 15.228 16.852 L 14.305 16.469 M 16.852 15.228 L 16.469 14.305 M 16.852 20.772 L 16.469 21.696 M 19.148 15.228 L 19.531 14.305 M 19.53 21.696 L 19.148 20.772 M 20.772 16.852 L 21.696 16.469 M 20.772 19.148 L 21.696 19.531 O 18 18 3 3",
        "folder-open": "M 6 14 L 7.5 11.1 C 7.832 10.44 8.501 10.017 9.24 10 L 20 10 C 20.619 9.999 21.204 10.285 21.584 10.774 C 21.963 11.263 22.095 11.9 21.94 12.5 L 20.4 18.5 C 20.171 19.388 19.367 20.006 18.45 20 L 4 20 C 2.895 20 2 19.105 2 18 L 2 5 C 2 3.895 2.895 3 4 3 L 7.9 3 C 8.58 2.993 9.216 3.332 9.59 3.9 L 10.4 5.1 C 10.77 5.662 11.397 6 12.07 6 L 18 6 C 19.105 6 20 6.895 20 8 L 20 10",
        "folder-plus": "M 12 10 L 12 16 M 9 13 L 15 13 M 20 20 C 21.105 20 22 19.105 22 18 L 22 8 C 22 6.895 21.105 6 20 6 L 12.1 6 C 11.42 6.007 10.784 5.668 10.41 5.1 L 9.6 3.9 C 9.23 3.338 8.603 3 7.93 3 L 4 3 C 2.895 3 2 3.895 2 5 L 2 18 C 2 19.105 2.895 20 4 20 Z",
        "folder-search": "M 10.7 20 L 4 20 C 2.895 20 2 19.105 2 18 L 2 5 C 2 3.895 2.895 3 4 3 L 7.9 3 C 8.58 2.993 9.216 3.332 9.59 3.9 L 10.4 5.1 C 10.77 5.662 11.397 6 12.07 6 L 20 6 C 21.105 6 22 6.895 22 8 L 22 12.1 M 21 21 L 19.1 19.1 O 17 17 3 3",
        "forward": "M 15 17 L 20 12 L 15 7 M 4 18 L 4 16 C 4 13.791 5.791 12 8 12 L 20 12",
        "gauge": "M 12 14 L 16 10 M 3.34 19 C 0.913 14.797 1.854 9.459 5.572 6.339 C 9.29 3.22 14.71 3.22 18.428 6.339 C 22.146 9.459 23.087 14.797 20.66 19",
        "git-branch": "M 15 6 C 10.029 6 6 10.029 6 15 L 6 3 O 18 6 3 3 O 6 18 3 3",
        "globe": "O 12 12 10 10 M 12 2 C 6.667 7.6 6.667 16.4 12 22 C 17.333 16.4 17.333 7.6 12 2 M 2 12 L 22 12",
        "grid-2x2": "M 12 3 L 12 21 M 3 12 L 21 12 R 3 3 18 18 2",
        "grip-horizontal": "O 12 9 1 1 O 19 9 1 1 O 5 9 1 1 O 12 15 1 1 O 19 15 1 1 O 5 15 1 1",
        "grip-vertical": "O 9 12 1 1 O 9 5 1 1 O 9 19 1 1 O 15 12 1 1 O 15 5 1 1 O 15 19 1 1",
        "hammer": "M 15 12 L 5.627 21.373 C 4.799 22.202 3.455 22.202 2.627 21.373 C 1.798 20.545 1.798 19.202 2.626 18.373 L 12 9 M 18 15 L 22 11 M 21.5 11.5 L 19.586 9.586 C 19.211 9.211 19 8.702 19 8.172 L 19 7.828 C 19 7.298 18.789 6.789 18.414 6.414 L 16.757 4.757 C 15.632 3.632 14.107 3 12.516 3 L 9 3 L 10.243 4.243 C 11.368 5.368 12 6.894 12 8.485 L 12 10 L 14 12 L 15.172 12 C 15.702 12 16.211 12.211 16.586 12.586 L 18.5 14.5",
        "hand": "M 18 11 L 18 6 C 18 4.895 17.105 4 16 4 C 14.895 4 14 4.895 14 6 M 14 10 L 14 4 C 14 2.895 13.105 2 12 2 C 10.895 2 10 2.895 10 4 L 10 6 M 10 10.5 L 10 6 C 10 4.895 9.105 4 8 4 C 6.895 4 6 4.895 6 6 L 6 14 M 18 8 C 18 6.895 18.895 6 20 6 C 21.105 6 22 6.895 22 8 L 22 14 C 22 18.418 18.418 22 14 22 L 12 22 C 9.2 22 7.5 21.14 6.01 19.66 L 2.41 16.06 C 1.695 15.269 1.727 14.056 2.483 13.303 C 3.238 12.55 4.451 12.523 5.24 13.24 L 7 15",
        "hard-drive": "M 10 16 L 10.01 16 M 2.212 11.577 C 2.073 11.855 2 12.162 2 12.473 L 2 18 C 2 19.105 2.895 20 4 20 L 20 20 C 21.105 20 22 19.105 22 18 L 22 12.473 C 22 12.162 21.927 11.855 21.788 11.577 L 18.55 5.11 C 18.212 4.43 17.519 4 16.76 4 L 7.24 4 C 6.481 4 5.788 4.43 5.45 5.11 Z M 21.946 12.013 L 2.054 12.013 M 6 16 L 6.01 16",
        "hash": "M 4 9 L 20 9 M 4 15 L 20 15 M 10 3 L 8 21 M 16 3 L 14 21",
        "heading": "M 18 20 L 18 4 M 6 12 L 18 12 M 6 20 L 6 4",
        "heading-2": "M 4 12 L 12 12 M 4 18 L 4 6 M 12 18 L 12 6 M 21 18 L 17 18 C 17 14 21 15 21 12 C 21 10.5 19 9.5 17 11",
        "highlighter": "M 9 11 L 3 17 L 3 20 L 12 20 L 15 17 M 22 12 L 17.4 16.6 C 16.622 17.362 15.378 17.362 14.6 16.6 L 9.4 11.4 C 8.638 10.622 8.638 9.378 9.4 8.6 L 14 4",
        "history": "M 3 12 C 3 16.971 7.029 21 12 21 C 16.971 21 21 16.971 21 12 C 21 7.029 16.971 3 12 3 C 9.484 3.009 7.069 3.991 5.26 5.74 L 3 8 M 3 3 L 3 8 L 8 8 M 12 7 L 12 12 L 16 14",
        "image": "R 3 3 18 18 2 O 9 9 2 2 M 21 15 L 17.914 11.914 C 17.133 11.133 15.867 11.133 15.086 11.914 L 6 21",
        "image-plus": "M 16 5 L 22 5 M 19 2 L 19 8 M 21 11.5 L 21 19 C 21 20.105 20.105 21 19 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 5 C 3 3.895 3.895 3 5 3 L 12.5 3 M 21 15 L 17.914 11.914 C 17.133 11.133 15.867 11.133 15.086 11.914 L 6 21 O 9 9 2 2",
        "images": "M 22 11 L 20.704 9.704 C 20.253 9.25 19.64 8.994 19 8.994 C 18.36 8.994 17.747 9.25 17.296 9.704 L 11 16 M 4 8 C 2.895 8 2 8.895 2 10 L 2 20 C 2 21.105 2.895 22 4 22 L 14 22 C 15.105 22 16 21.105 16 20 D 13 7 1 R 8 2 14 14 2",
        "inbox": "M 22 12 L 16 12 L 14 15 L 10 15 L 8 12 L 2 12 M 5.45 5.11 L 2 12 L 2 18 C 2 19.105 2.895 20 4 20 L 20 20 C 21.105 20 22 19.105 22 18 L 22 12 L 18.55 5.11 C 18.212 4.43 17.519 4 16.76 4 L 7.24 4 C 6.481 4 5.788 4.43 5.45 5.11",
        "info": "O 12 12 10 10 M 12 16 L 12 12 M 12 8 L 12.01 8",
        "italic": "M 19 4 L 10 4 M 14 20 L 5 20 M 15 4 L 9 20",
        "key-round": "M 2.586 17.414 C 2.211 17.789 2 18.298 2 18.828 L 2 21 C 2 21.552 2.448 22 3 22 L 6 22 C 6.552 22 7 21.552 7 21 L 7 20 C 7 19.448 7.448 19 8 19 L 9 19 C 9.552 19 10 18.552 10 18 L 10 17 C 10 16.448 10.448 16 11 16 L 11.172 16 C 11.702 16 12.211 15.789 12.586 15.414 L 13.4 14.6 C 16.262 15.597 19.434 14.484 21.044 11.916 C 22.655 9.349 22.278 6.009 20.134 3.866 C 17.991 1.722 14.651 1.345 12.084 2.956 C 9.516 4.566 8.403 7.738 9.4 10.6 Z D 16.5 7.5 0.5",
        "languages": "M 5 8 L 11 14 M 4 14 L 10 8 L 12 5 M 2 5 L 14 5 M 7 2 L 8 2 M 22 22 L 17 12 L 12 22 M 14 18 L 20 18",
        "laptop": "M 18 5 C 19.105 5 20 5.895 20 7 L 20 15.526 C 20 15.837 20.072 16.145 20.212 16.423 L 21.28 18.55 C 21.437 18.861 21.42 19.231 21.237 19.527 C 21.053 19.823 20.728 20.002 20.38 20 L 3.62 20 C 3.272 20.002 2.947 19.823 2.763 19.527 C 2.58 19.231 2.563 18.861 2.72 18.55 L 3.788 16.423 C 3.928 16.145 4 15.837 4 15.526 L 4 7 C 4 5.895 4.895 5 6 5 Z M 20.054 15.987 L 3.946 15.987",
        "layers": "M 12.83 2.18 C 12.303 1.94 11.697 1.94 11.17 2.18 L 2.6 6.08 C 2.237 6.24 2.003 6.599 2.003 6.995 C 2.003 7.391 2.237 7.75 2.6 7.91 L 11.18 11.82 C 11.707 12.06 12.313 12.06 12.84 11.82 L 21.42 7.92 C 21.783 7.76 22.017 7.401 22.017 7.005 C 22.017 6.609 21.783 6.25 21.42 6.09 Z M 2 12 C 1.999 12.391 2.226 12.746 2.58 12.91 L 11.18 16.82 C 11.704 17.057 12.306 17.057 12.83 16.82 L 21.41 12.92 C 21.772 12.757 22.003 12.397 22 12 M 2 17 C 1.999 17.391 2.226 17.746 2.58 17.91 L 11.18 21.82 C 11.704 22.057 12.306 22.057 12.83 21.82 L 21.41 17.92 C 21.772 17.757 22.003 17.397 22 17",
        "layout-grid": "R 3 3 7 7 1 R 14 3 7 7 1 R 14 14 7 7 1 R 3 14 7 7 1",
        "layout-panel-left": "R 3 3 7 18 1 R 14 3 7 7 1 R 14 14 7 7 1",
        "link": "M 11 6 L 12.5 4.5 C 13.936 3.156 16.027 2.778 17.842 3.536 C 19.657 4.293 20.86 6.044 20.915 8.01 C 20.916 9.313 20.408 10.566 19.5 11.5 L 18 13 M 13 18 L 11.5 19.5 C 10.064 20.844 7.973 21.222 6.158 20.464 C 4.343 19.707 3.14 17.956 3.085 15.99 C 3.084 14.687 3.592 13.434 4.5 12.5 L 6 11 M 9 15 L 15 9",
        "link-2": "M 9 17 L 7 17 C 4.239 17 2 14.761 2 12 C 2 9.239 4.239 7 7 7 L 9 7 M 15 7 L 17 7 C 19.761 7 22 9.239 22 12 C 22 14.761 19.761 17 17 17 L 15 17 M 8 12 L 16 12",
        "list": "M 3 5 L 3.01 5 M 3 12 L 3.01 12 M 3 19 L 3.01 19 M 8 5 L 21 5 M 8 12 L 21 12 M 8 19 L 21 19",
        "list-checks": "M 13 5 L 21 5 M 13 12 L 21 12 M 13 19 L 21 19 M 3 17 L 5 19 L 9 15 M 3 7 L 5 9 L 9 5",
        "list-filter": "M 2 5 L 22 5 M 6 12 L 18 12 M 9 19 L 15 19",
        "list-ordered": "M 11 5 L 21 5 M 11 12 L 21 12 M 11 19 L 21 19 M 4 4 L 5 4 L 5 9 M 4 9 L 6 9 M 6.5 20 L 3.4 20 C 3.4 19 6 18.075 6 16.5 C 6 15.883 5.622 15.329 5.048 15.103 C 4.473 14.878 3.82 15.027 3.4 15.48",
        "list-todo": "M 13 5 L 21 5 M 13 12 L 21 12 M 13 19 L 21 19 M 3 17 L 5 19 L 9 15 R 3 4 6 6 1",
        "lock": "R 3 11 18 11 2 M 7 11 L 7 7 C 7 4.239 9.239 2 12 2 C 14.761 2 17 4.239 17 7 L 17 11",
        "maximize-2": "M 15 3 L 21 3 L 21 9 M 21 3 L 14 10 M 3 21 L 10 14 M 9 21 L 3 21 L 3 15",
        "memory-stick": "M 12 12 L 12 10 M 12 18 L 12 16 M 16 12 L 16 10 M 16 18 L 16 16 M 2 11 L 3.5 11 M 20 18 L 20 16 M 20.5 11 L 22 11 M 4 18 L 4 16 M 8 12 L 8 10 M 8 18 L 8 16 R 2 6 20 10 2",
        "menu": "M 4 5 L 20 5 M 4 12 L 20 12 M 4 19 L 20 19",
        "message-square": "M 22 17 C 22 18.105 21.105 19 20 19 L 6.828 19 C 6.298 19 5.789 19.211 5.414 19.586 L 3.212 21.788 C 3.009 21.991 2.704 22.052 2.438 21.942 C 2.173 21.832 2 21.573 2 21.286 L 2 5 C 2 3.895 2.895 3 4 3 L 20 3 C 21.105 3 22 3.895 22 5 Z",
        "message-square-text": "M 22 17 C 22 18.105 21.105 19 20 19 L 6.828 19 C 6.298 19 5.789 19.211 5.414 19.586 L 3.212 21.788 C 3.009 21.991 2.704 22.052 2.438 21.942 C 2.173 21.832 2 21.573 2 21.286 L 2 5 C 2 3.895 2.895 3 4 3 L 20 3 C 21.105 3 22 3.895 22 5 Z M 7 11 L 17 11 M 7 15 L 13 15 M 7 7 L 15 7",
        "mic": "M 12 19 L 12 22 M 19 10 L 19 12 C 19 15.866 15.866 19 12 19 C 8.134 19 5 15.866 5 12 L 5 10 R 9 2 6 13 3",
        "mic-off": "M 12 19 L 12 22 M 15 9.34 L 15 5 C 14.992 3.613 14.034 2.413 12.684 2.097 C 11.334 1.781 9.943 2.431 9.32 3.67 M 16.95 16.95 C 14.948 18.952 11.937 19.551 9.321 18.468 C 6.705 17.384 5 14.831 5 12 L 5 10 M 18.89 13.23 C 18.963 12.824 19 12.412 19 12 L 19 10 M 2 2 L 22 22 M 9 9 L 9 12 C 9.001 13.213 9.732 14.305 10.852 14.769 C 11.973 15.233 13.262 14.977 14.12 14.12",
        "minimize-2": "M 14 10 L 21 3 M 20 10 L 14 10 L 14 4 M 3 21 L 10 14 M 4 14 L 10 14 L 10 20",
        "monitor": "R 2 3 20 14 2 M 8 21 L 16 21 M 12 17 L 12 21",
        "monitor-off": "M 12 17 L 12 21 M 17 17 L 4 17 C 2.895 17 2 16.105 2 15 L 2 5 C 2 4.211 2.464 3.496 3.184 3.174 M 2 2 L 22 22 M 8 21 L 16 21 M 8.656 3 L 20 3 C 21.105 3 22 3.895 22 5 L 22 15 C 22 15.368 21.899 15.728 21.707 16.042",
        "monitor-smartphone": "M 10 14 L 10 18 M 18 5 C 18 3.895 17.105 3 16 3 L 4 3 C 2.895 3 2 3.895 2 5 L 2 12 C 2 13.105 2.895 14 4 14 L 11 14 M 7 18 L 11 18 R 15 9 7 12 2",
        "mouse": "R 5 2 14 20 7 M 12 6 L 12 10",
        "mouse-pointer": "M 12.79 14.52 C 13.095 13.724 13.724 13.095 14.52 12.79 L 19.5 10.87 C 19.835 10.679 20.03 10.313 20.003 9.929 C 19.975 9.545 19.729 9.211 19.37 9.07 L 4.37 3.07 C 3.999 2.921 3.574 3.008 3.291 3.291 C 3.008 3.574 2.921 3.999 3.07 4.37 L 9.07 19.37 C 9.223 19.751 9.593 20 10.003 19.997 C 10.414 19.995 10.781 19.743 10.93 19.36 Z M 13.47 13.47 L 21 21",
        "mouse-pointer-click": "M 14 4.1 L 12 6 M 5.1 8 L 2.2 7.2 M 6 12 L 4.1 14 M 7.2 2.2 L 8 5.1 M 9.037 9.69 C 8.958 9.503 9 9.287 9.143 9.143 C 9.287 9 9.503 8.958 9.69 9.037 L 20.69 13.537 C 20.891 13.619 21.016 13.822 20.999 14.038 C 20.982 14.255 20.827 14.436 20.616 14.486 L 16.267 15.527 C 15.901 15.614 15.615 15.9 15.527 16.266 L 14.487 20.616 C 14.437 20.828 14.256 20.983 14.039 21 C 13.822 21.017 13.619 20.892 13.537 20.69 Z",
        "move-up-right": "M 13 5 L 19 5 L 19 11 M 19 5 L 5 19",
        "network": "R 16 16 6 6 1 R 2 16 6 6 1 R 9 2 6 6 1 M 5 16 L 5 13 C 5 12.448 5.448 12 6 12 L 18 12 C 18.552 12 19 12.448 19 13 L 19 16 M 12 12 L 12 8",
        "notebook-pen": "M 13.4 2 L 6 2 C 4.895 2 4 2.895 4 4 L 4 20 C 4 21.105 4.895 22 6 22 L 18 22 C 19.105 22 20 21.105 20 20 L 20 12.6 M 2 6 L 6 6 M 2 10 L 6 10 M 2 14 L 6 14 M 2 18 L 6 18 M 21.378 5.626 C 21.915 5.089 22.124 4.307 21.928 3.574 C 21.731 2.841 21.159 2.269 20.426 2.072 C 19.693 1.876 18.911 2.085 18.374 2.622 L 13.364 7.634 C 13.126 7.872 12.952 8.165 12.858 8.488 L 12.021 11.358 C 11.97 11.533 12.018 11.722 12.147 11.852 C 12.277 11.981 12.466 12.029 12.641 11.978 L 15.511 11.141 C 15.834 11.047 16.127 10.873 16.365 10.635 Z",
        "notebook-text": "M 2 6 L 6 6 M 2 10 L 6 10 M 2 14 L 6 14 M 2 18 L 6 18 R 4 2 16 20 2 M 9.5 8 L 14.5 8 M 9.5 12 L 16 12 M 9.5 16 L 14 16",
        "octagon-alert": "M 12 16 L 12.01 16 M 12 8 L 12 12 M 15.312 2 C 15.842 2 16.351 2.211 16.726 2.586 L 21.414 7.274 C 21.789 7.649 22 8.158 22 8.688 L 22 15.312 C 22 15.842 21.789 16.351 21.414 16.726 L 16.726 21.414 C 16.351 21.789 15.842 22 15.312 22 L 8.688 22 C 8.158 22 7.649 21.789 7.274 21.414 L 2.586 16.726 C 2.211 16.351 2 15.842 2 15.312 L 2 8.688 C 2 8.158 2.211 7.649 2.586 7.274 L 7.274 2.586 C 7.649 2.211 8.158 2 8.688 2 Z",
        "package": "M 11 21.73 C 11.619 22.087 12.381 22.087 13 21.73 L 20 17.73 C 20.618 17.373 20.999 16.714 21 16 L 21 8 C 20.999 7.286 20.618 6.627 20 6.27 L 13 2.27 C 12.381 1.913 11.619 1.913 11 2.27 L 4 6.27 C 3.382 6.627 3.001 7.286 3 8 L 3 16 C 3.001 16.714 3.382 17.373 4 17.73 Z M 12 22 L 12 12 M 3.29 7 L 12 12 L 20.71 7 M 7.5 4.27 L 16.5 9.42",
        "palette": "M 12 22 C 6.477 22 2 17.523 2 12 C 2 6.477 6.477 2 12 2 C 17.523 2 22 6.029 22 11 C 22 13.761 19.761 16 17 16 L 14.75 16 C 14.087 16 13.481 16.375 13.185 16.967 C 12.888 17.56 12.952 18.27 13.35 18.8 L 13.65 19.2 C 14.048 19.73 14.112 20.44 13.815 21.033 C 13.519 21.625 12.913 22 12.25 22 Z D 13.5 6.5 0.5 D 17.5 10.5 0.5 D 6.5 12.5 0.5 D 8.5 7.5 0.5",
        "panel-bottom": "R 3 3 18 18 2 M 3 15 L 21 15",
        "panel-left": "R 3 3 18 18 2 M 9 3 L 9 21",
        "panel-right": "R 3 3 18 18 2 M 15 3 L 15 21",
        "panel-top": "R 3 3 18 18 2 M 3 9 L 21 9",
        "pause": "R 14 3 5 18 1 R 5 3 5 18 1",
        "pen-line": "M 13 21 L 21 21 M 21.174 6.812 C 22.275 5.711 22.275 3.926 21.174 2.826 C 20.074 1.725 18.289 1.724 17.188 2.825 L 3.842 16.174 C 3.61 16.406 3.438 16.691 3.342 17.004 L 2.021 21.356 C 1.968 21.532 2.017 21.723 2.147 21.853 C 2.277 21.983 2.468 22.031 2.644 21.978 L 6.997 20.658 C 7.31 20.563 7.595 20.392 7.827 20.161 Z",
        "pen-tool": "M 18 13 L 17.346 8.264 C 17.135 6.735 16.062 5.464 14.59 4.998 L 5.427 2.098 C 4.715 1.873 3.938 2.063 3.41 2.591 L 2.59 3.41 C 2.063 3.938 1.873 4.716 2.098 5.427 L 4.998 14.59 C 5.464 16.062 6.735 17.135 8.264 17.346 L 13 18 M 18.648 12.352 C 19.119 11.882 19.881 11.882 20.352 12.352 L 21.648 13.648 C 22.118 14.119 22.118 14.881 21.648 15.352 L 15.352 21.648 C 14.881 22.118 14.119 22.118 13.648 21.648 L 12.352 20.352 C 11.882 19.881 11.882 19.119 12.352 18.648 Z M 3 3 L 9.586 9.586 O 11 11 2 2",
        "pencil": "M 21.174 6.812 C 22.275 5.711 22.275 3.926 21.174 2.826 C 20.074 1.725 18.289 1.724 17.188 2.825 L 3.842 16.174 C 3.61 16.406 3.438 16.691 3.342 17.004 L 2.021 21.356 C 1.968 21.532 2.017 21.723 2.147 21.853 C 2.277 21.983 2.468 22.031 2.644 21.978 L 6.997 20.658 C 7.31 20.563 7.595 20.392 7.827 20.161 Z M 15 5 L 19 9",
        "pin": "M 12 17 L 12 22 M 9 10.76 C 9 11.519 8.57 12.212 7.89 12.55 L 6.11 13.45 C 5.43 13.788 5 14.481 5 15.24 L 5 16 C 5 16.552 5.448 17 6 17 L 18 17 C 18.552 17 19 16.552 19 16 L 19 15.24 C 19 14.481 18.57 13.788 17.89 13.45 L 16.11 12.55 C 15.43 12.212 15 11.519 15 10.76 L 15 7 C 15 6.448 15.448 6 16 6 C 17.105 6 18 5.105 18 4 C 18 2.895 17.105 2 16 2 L 8 2 C 6.895 2 6 2.895 6 4 C 6 5.105 6.895 6 8 6 C 8.552 6 9 6.448 9 7 Z",
        "pin-off": "M 12 17 L 12 22 M 15 9.34 L 15 7 C 15 6.448 15.448 6 16 6 C 17.105 6 18 5.105 18 4 C 18 2.895 17.105 2 16 2 L 7.89 2 M 2 2 L 22 22 M 9 9 L 9 10.76 C 9 11.519 8.57 12.212 7.89 12.55 L 6.11 13.45 C 5.43 13.788 5 14.481 5 15.24 L 5 16 C 5 16.552 5.448 17 6 17 L 17 17",
        "pipette": "M 12 9 L 3.586 17.414 C 3.211 17.789 3 18.298 3 18.828 L 3 20.172 C 3 20.702 2.789 21.211 2.414 21.586 C 2.789 21.211 3.298 21 3.828 21 L 5.172 21 C 5.702 21 6.211 20.789 6.586 20.414 L 15 12 M 18 9 L 18.4 9.4 C 19.228 10.228 19.228 11.572 18.4 12.4 C 17.572 13.228 16.228 13.228 15.4 12.4 L 11.6 8.6 C 10.772 7.772 10.772 6.428 11.6 5.6 C 12.428 4.772 13.772 4.772 14.6 5.6 L 15 6 L 18.4 2.6 C 19.228 1.772 20.572 1.772 21.4 2.6 C 22.228 3.428 22.228 4.772 21.4 5.6 Z M 2 22 L 2.414 21.586",
        "play": "M 5 5 C 5 4.284 5.383 3.622 6.004 3.265 C 6.625 2.908 7.389 2.911 8.008 3.272 L 20.005 10.27 C 20.621 10.628 21.001 11.286 21.001 11.998 C 21.002 12.71 20.624 13.369 20.008 13.728 L 8.008 20.728 C 7.389 21.089 6.625 21.092 6.004 20.735 C 5.383 20.378 5 19.716 5 19 Z",
        "plus": "M 5 12 L 19 12 M 12 5 L 12 19",
        "power": "M 12 2 L 12 12 M 18.4 6.6 C 21.909 10.11 21.914 15.798 18.412 19.314 C 14.91 22.83 9.222 22.848 5.698 19.354 C 2.174 15.859 2.143 10.172 5.63 6.64",
        "qr-code": "R 3 3 5 5 1 R 16 3 5 5 1 R 3 16 5 5 1 M 21 16 L 18 16 C 16.895 16 16 16.895 16 18 L 16 21 M 21 21 L 21 21.01 M 12 7 L 12 10 C 12 11.105 11.105 12 10 12 L 7 12 M 3 12 L 3.01 12 M 12 3 L 12.01 3 M 12 16 L 12 16.01 M 16 12 L 17 12 M 21 12 L 21 12.01 M 12 21 L 12 20",
        "quote": "M 16 3 C 14.895 3 14 3.895 14 5 L 14 11 C 14 12.105 14.895 13 16 13 C 16.552 13 17 13.448 17 14 L 17 15 C 17 16.105 16.105 17 15 17 C 14.448 17 14 17.448 14 18 L 14 20 C 14 20.552 14.448 21 15 21 C 18.314 21 21 18.314 21 15 L 21 5 C 21 3.895 20.105 3 19 3 Z M 5 3 C 3.895 3 3 3.895 3 5 L 3 11 C 3 12.105 3.895 13 5 13 C 5.552 13 6 13.448 6 14 L 6 15 C 6 16.105 5.105 17 4 17 C 3.448 17 3 17.448 3 18 L 3 20 C 3 20.552 3.448 21 4 21 C 7.314 21 10 18.314 10 15 L 10 5 C 10 3.895 9.105 3 8 3 Z",
        "radar": "M 19.07 4.93 C 15.868 1.725 10.912 1.073 6.99 3.34 M 4 6 L 4.01 6 M 2.29 9.62 C 1.261 13.811 3.037 18.19 6.695 20.48 C 10.353 22.77 15.067 22.455 18.388 19.699 C 21.709 16.943 22.887 12.367 21.31 8.35 M 16.24 7.76 C 14.672 6.183 12.36 5.602 10.233 6.252 C 8.106 6.901 6.513 8.673 6.093 10.857 C 5.673 13.041 6.495 15.278 8.23 16.67 M 12 18 L 12.01 18 M 17.99 11.66 C 18.1 13.59 17.274 15.455 15.77 16.67 O 12 12 2 2 M 13.41 10.59 L 19.07 4.93",
        "radio": "M 16.247 7.761 C 18.585 10.103 18.585 13.897 16.247 16.239 M 19.075 4.933 C 22.975 8.837 22.975 15.163 19.075 19.067 M 4.925 19.067 C 1.025 15.163 1.025 8.837 4.925 4.933 M 7.753 16.239 C 5.415 13.897 5.415 10.103 7.753 7.761 O 12 12 2 2",
        "redo-2": "M 15 14 L 20 9 L 15 4 M 20 9 L 9.5 9 C 6.462 9 4 11.462 4 14.5 C 4 17.538 6.462 20 9.5 20 L 13 20",
        "refresh-ccw": "M 21 12 C 21 7.029 16.971 3 12 3 C 9.484 3.009 7.069 3.991 5.26 5.74 L 3 8 M 3 3 L 3 8 L 8 8 M 3 12 C 3 16.971 7.029 21 12 21 C 14.516 20.991 16.931 20.009 18.74 18.26 L 21 16 M 16 16 L 21 16 L 21 21",
        "refresh-cw": "M 3 12 C 3 7.029 7.029 3 12 3 C 14.516 3.009 16.931 3.991 18.74 5.74 L 21 8 M 21 3 L 21 8 L 16 8 M 21 12 C 21 16.971 16.971 21 12 21 C 9.484 20.991 7.069 20.009 5.26 18.26 L 3 16 M 8 16 L 3 16 L 3 21",
        "rotate-ccw": "M 3 12 C 3 16.971 7.029 21 12 21 C 16.971 21 21 16.971 21 12 C 21 7.029 16.971 3 12 3 C 9.484 3.009 7.069 3.991 5.26 5.74 L 3 8 M 3 3 L 3 8 L 8 8",
        "route": "M 9 5 L 17.5 5 C 19.433 5 21 6.567 21 8.5 C 21 10.433 19.433 12 17.5 12 L 6.5 12 C 4.567 12 3 13.567 3 15.5 C 3 17.433 4.567 19 6.5 19 L 15 19 O 18 19 3 3 O 6 5 3 3",
        "rss": "M 4 11 C 8.971 11 13 15.029 13 20 M 4 4 C 12.837 4 20 11.163 20 20 O 5 19 1 1",
        "scan": "M 3 7 L 3 5 C 3 3.895 3.895 3 5 3 L 7 3 M 17 3 L 19 3 C 20.105 3 21 3.895 21 5 L 21 7 M 21 17 L 21 19 C 21 20.105 20.105 21 19 21 L 17 21 M 7 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 17",
        "scan-qr-code": "M 17 12 L 17 16 C 17 16.552 16.552 17 16 17 L 12 17 M 17 3 L 19 3 C 20.105 3 21 3.895 21 5 L 21 7 M 17 8 L 17 7 M 21 17 L 21 19 C 21 20.105 20.105 21 19 21 L 17 21 M 3 7 L 3 5 C 3 3.895 3.895 3 5 3 L 7 3 M 7 17 L 7.01 17 M 7 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 17 R 7 7 5 5 1",
        "scan-text": "M 3 7 L 3 5 C 3 3.895 3.895 3 5 3 L 7 3 M 17 3 L 19 3 C 20.105 3 21 3.895 21 5 L 21 7 M 21 17 L 21 19 C 21 20.105 20.105 21 19 21 L 17 21 M 7 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 17 M 7 8 L 15 8 M 7 12 L 17 12 M 7 16 L 13 16",
        "search": "M 21 21 L 16.66 16.66 O 11 11 8 8",
        "send": "M 10.03 15.76 C 9.727 14.923 9.067 14.263 8.23 13.96 L 2.52 11.88 C 2.183 11.695 1.983 11.332 2.004 10.949 C 2.025 10.565 2.265 10.227 2.62 10.08 L 19.62 3.08 C 19.991 2.931 20.416 3.018 20.699 3.301 C 20.982 3.584 21.069 4.009 20.92 4.38 L 13.92 21.38 C 13.761 21.759 13.387 22.002 12.976 21.993 C 12.566 21.984 12.202 21.725 12.06 21.34 Z M 20.7 3.3 L 9.34 14.66",
        "server": "R 2 2 20 8 2 R 2 14 20 8 2 M 6 6 L 6.01 6 M 6 18 L 6.01 18",
        "settings": "M 9.671 4.136 C 9.785 2.935 10.794 2.017 12 2.017 C 13.207 2.017 14.216 2.935 14.33 4.136 C 14.397 4.896 14.831 5.575 15.491 5.957 C 16.152 6.338 16.957 6.373 17.649 6.051 C 18.745 5.553 20.04 5.969 20.643 7.011 C 21.245 8.054 20.958 9.383 19.979 10.084 C 19.355 10.522 18.983 11.237 18.983 12 C 18.983 12.762 19.355 13.477 19.979 13.915 C 20.958 14.616 21.245 15.945 20.643 16.988 C 20.04 18.03 18.745 18.446 17.649 17.948 C 16.957 17.626 16.152 17.661 15.491 18.042 C 14.831 18.424 14.397 19.103 14.33 19.863 C 14.216 21.064 13.207 21.982 12.001 21.982 C 10.794 21.982 9.785 21.064 9.671 19.863 C 9.604 19.103 9.17 18.423 8.509 18.042 C 7.848 17.66 7.043 17.625 6.351 17.948 C 5.255 18.446 3.96 18.03 3.357 16.988 C 2.755 15.945 3.042 14.616 4.021 13.915 C 4.645 13.477 5.017 12.762 5.017 12 C 5.017 11.237 4.645 10.522 4.021 10.084 C 3.044 9.383 2.757 8.054 3.359 7.013 C 3.961 5.971 5.254 5.555 6.35 6.051 C 7.042 6.373 7.847 6.338 8.508 5.957 C 9.168 5.575 9.602 4.896 9.669 4.136 O 12 12 3 3",
        "settings-2": "M 14 17 L 5 17 M 19 7 L 10 7 O 17 17 3 3 O 7 7 3 3",
        "share": "M 12 2 L 12 15 M 16 6 L 12 2 L 8 6 M 4 12 L 4 20 C 4 21.105 4.895 22 6 22 L 18 22 C 19.105 22 20 21.105 20 20 L 20 12",
        "share-2": "O 18 5 3 3 O 6 12 3 3 O 18 19 3 3 M 8.59 13.51 L 15.42 17.49 M 15.41 6.51 L 8.59 10.49",
        "shield": "M 20 13 C 20 18 16.5 20.5 12.34 21.95 C 12.122 22.024 11.886 22.02 11.67 21.94 C 7.5 20.5 4 18 4 13 L 4 6 C 4 5.448 4.448 5 5 5 C 7 5 9.5 3.8 11.24 2.28 C 11.678 1.906 12.322 1.906 12.76 2.28 C 14.51 3.81 17 5 19 5 C 19.552 5 20 5.448 20 6 Z",
        "shield-alert": "M 20 13 C 20 18 16.5 20.5 12.34 21.95 C 12.122 22.024 11.886 22.02 11.67 21.94 C 7.5 20.5 4 18 4 13 L 4 6 C 4 5.448 4.448 5 5 5 C 7 5 9.5 3.8 11.24 2.28 C 11.678 1.906 12.322 1.906 12.76 2.28 C 14.51 3.81 17 5 19 5 C 19.552 5 20 5.448 20 6 Z M 12 8 L 12 12 M 12 16 L 12.01 16",
        "shield-check": "M 20 13 C 20 18 16.5 20.5 12.34 21.95 C 12.122 22.024 11.886 22.02 11.67 21.94 C 7.5 20.5 4 18 4 13 L 4 6 C 4 5.448 4.448 5 5 5 C 7 5 9.5 3.8 11.24 2.28 C 11.678 1.906 12.322 1.906 12.76 2.28 C 14.51 3.81 17 5 19 5 C 19.552 5 20 5.448 20 6 Z M 9 12 L 11 14 L 15 10",
        "sliders-horizontal": "M 10 5 L 3 5 M 12 19 L 3 19 M 14 3 L 14 7 M 16 17 L 16 21 M 21 12 L 12 12 M 21 19 L 16 19 M 21 5 L 14 5 M 8 10 L 8 14 M 8 12 L 3 12",
        "smartphone": "R 6 2 12 20 2 M 12 18 L 12.01 18",
        "smartphone-nfc": "R 2 6 7 12 2 M 13 8.32 C 14.3 10.601 14.3 13.399 13 15.68 M 16.46 6.21 C 18.492 9.803 18.492 14.197 16.46 17.79 M 19.91 4.1 C 22.713 8.993 22.717 15.004 19.92 19.9",
        "smile": "M 15 10 L 15 9 M 16.472 15 C 15.334 16.272 13.708 16.999 12.001 16.999 C 10.293 16.999 8.667 16.272 7.529 15 M 9 10 L 9 9 O 12 12 10 10",
        "snowflake": "M 10 20 L 8.75 17.5 L 6 18 M 10 4 L 8.75 6.5 L 6 6 M 14 20 L 15.25 17.5 L 18 18 M 14 4 L 15.25 6.5 L 18 6 M 17 21 L 14 15 L 10 15 M 17 3 L 14 9 L 15.5 12 M 2 12 L 8.5 12 L 10 9 M 20 10 L 18.5 12 L 20 14 M 22 12 L 15.5 12 L 14 15 M 4 10 L 5.5 12 L 4 14 M 7 21 L 10 15 L 8.5 12 M 7 3 L 10 9 L 14 9",
        "sparkles": "M 11.017 2.814 C 11.105 2.341 11.519 1.998 12 1.998 C 12.481 1.998 12.895 2.341 12.983 2.814 L 14.034 8.372 C 14.187 9.181 14.819 9.813 15.628 9.966 L 21.186 11.017 C 21.659 11.105 22.002 11.519 22.002 12 C 22.002 12.481 21.659 12.895 21.186 12.983 L 15.628 14.034 C 14.819 14.187 14.187 14.819 14.034 15.628 L 12.983 21.186 C 12.895 21.659 12.481 22.002 12 22.002 C 11.519 22.002 11.105 21.659 11.017 21.186 L 9.966 15.628 C 9.813 14.819 9.181 14.187 8.372 14.034 L 2.814 12.983 C 2.341 12.895 1.998 12.481 1.998 12 C 1.998 11.519 2.341 11.105 2.814 11.017 L 8.372 9.966 C 9.181 9.813 9.813 9.181 9.966 8.372 Z M 20 2 L 20 6 M 22 4 L 18 4 O 4 20 2 2",
        "square": "R 3 3 18 18 2",
        "square-arrow-down-left": "M 15 15 L 9 15 L 15 9 M 9 15 L 9 9 R 3 3 18 18 2",
        "square-arrow-down-right": "M 15 15 L 9 9 M 9 15 L 15 15 L 15 9 R 3 3 18 18 2",
        "square-arrow-out-up-right": "M 21 13 L 21 19 C 21 20.105 20.105 21 19 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 5 C 3 3.895 3.895 3 5 3 L 11 3 M 21 3 L 12 12 M 15 3 L 21 3 L 21 9",
        "square-arrow-up-left": "M 15 15 L 9 9 M 9 15 L 9 9 L 15 9 R 3 3 18 18 2",
        "square-arrow-up-right": "M 15 15 L 15 9 L 9 9 M 9 15 L 15 9 R 3 3 18 18 2",
        "square-check": "R 3 3 18 18 2 M 16 9 L 10.5 14.5 L 8 12",
        "square-check-big": "M 21 10.656 L 21 19 C 21 20.105 20.105 21 19 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 5 C 3 3.895 3.895 3 5 3 L 17.344 3 M 9 11 L 12 14 L 22 4",
        "square-code": "M 10 9 L 7 12 L 10 15 M 14 15 L 17 12 L 14 9 R 3 3 18 18 2",
        "square-dashed": "M 5 3 C 3.895 3 3 3.895 3 5 M 19 3 C 20.105 3 21 3.895 21 5 M 21 19 C 21 20.105 20.105 21 19 21 M 5 21 C 3.895 21 3 20.105 3 19 M 9 3 L 10 3 M 9 21 L 10 21 M 14 3 L 15 3 M 14 21 L 15 21 M 3 9 L 3 10 M 21 9 L 21 10 M 3 14 L 3 15 M 21 14 L 21 15",
        "square-pen": "M 12 3 L 5 3 C 3.895 3 3 3.895 3 5 L 3 19 C 3 20.105 3.895 21 5 21 L 19 21 C 20.105 21 21 20.105 21 19 L 21 12 M 18.375 2.625 C 19.203 1.797 20.547 1.797 21.375 2.625 C 22.203 3.453 22.203 4.797 21.375 5.625 L 12.362 14.639 C 12.125 14.876 11.831 15.05 11.509 15.144 L 8.636 15.984 C 8.461 16.035 8.272 15.987 8.142 15.858 C 8.013 15.728 7.965 15.539 8.016 15.364 L 8.856 12.491 C 8.951 12.169 9.125 11.876 9.362 11.639 Z",
        "square-plus": "R 3 3 18 18 2 M 8 12 L 16 12 M 12 8 L 12 16",
        "square-terminal": "M 7 11 L 9 9 L 7 7 M 11 13 L 15 13 R 3 3 18 18 2",
        "star": "M 11.525 2.295 C 11.614 2.114 11.798 2 12 2 C 12.202 2 12.386 2.114 12.475 2.295 L 14.785 6.974 C 15.093 7.599 15.69 8.033 16.38 8.134 L 21.546 8.89 C 21.746 8.919 21.912 9.059 21.974 9.251 C 22.036 9.442 21.984 9.653 21.84 9.794 L 18.104 13.432 C 17.603 13.919 17.375 14.622 17.493 15.31 L 18.375 20.45 C 18.41 20.65 18.329 20.852 18.165 20.971 C 18.001 21.09 17.783 21.105 17.604 21.01 L 12.986 18.582 C 12.368 18.257 11.631 18.257 11.013 18.582 L 6.396 21.01 C 6.217 21.105 6 21.089 5.836 20.97 C 5.673 20.851 5.591 20.649 5.626 20.45 L 6.507 15.311 C 6.625 14.622 6.397 13.919 5.896 13.432 L 2.16 9.795 C 2.014 9.654 1.962 9.443 2.024 9.25 C 2.087 9.058 2.253 8.917 2.454 8.889 L 7.619 8.134 C 8.31 8.034 8.907 7.6 9.216 6.974 Z",
        "sun": "O 12 12 4 4 M 12 2 L 12 4 M 12 20 L 12 22 M 4.93 4.93 L 6.34 6.34 M 17.66 17.66 L 19.07 19.07 M 2 12 L 4 12 M 20 12 L 22 12 M 6.34 17.66 L 4.93 19.07 M 19.07 4.93 L 17.66 6.34",
        "tag": "M 12.586 2.586 C 12.211 2.211 11.702 2 11.172 2 L 4 2 C 2.895 2 2 2.895 2 4 L 2 11.172 C 2 11.702 2.211 12.211 2.586 12.586 L 11.29 21.29 C 12.236 22.23 13.764 22.23 14.71 21.29 L 21.29 14.71 C 22.23 13.764 22.23 12.236 21.29 11.29 Z D 7.5 7.5 0.5",
        "terminal": "M 12 19 L 20 19 M 4 17 L 10 11 L 4 5",
        "text-cursor": "M 17 22 L 16 22 C 13.791 22 12 20.209 12 18 L 12 6 C 12 3.791 13.791 2 16 2 L 17 2 M 7 22 L 8 22 C 10.209 22 12 20.209 12 18 M 7 2 L 8 2 C 10.209 2 12 3.791 12 6",
        "text-cursor-input": "M 12 20 L 11 20 C 9.895 20 9 19.105 9 18 C 9 19.105 8.105 20 7 20 L 6 20 M 13 8 L 20 8 C 21.105 8 22 8.895 22 10 L 22 14 C 22 15.105 21.105 16 20 16 L 13 16 M 5 16 L 4 16 C 2.895 16 2 15.105 2 14 L 2 10 C 2 8.895 2.895 8 4 8 L 5 8 M 6 4 L 7 4 C 8.105 4 9 4.895 9 6 C 9 4.895 9.895 4 11 4 L 12 4 M 9 6 L 9 18",
        "text-select": "M 14 21 L 15 21 M 14 3 L 15 3 M 19 3 C 20.105 3 21 3.895 21 5 M 21 14 L 21 15 M 21 19 C 21 20.105 20.105 21 19 21 M 21 9 L 21 10 M 3 14 L 3 15 M 3 9 L 3 10 M 5 21 C 3.895 21 3 20.105 3 19 M 5 3 C 3.895 3 3 3.895 3 5 M 7 12 L 17 12 M 7 16 L 13 16 M 7 8 L 15 8 M 9 21 L 10 21 M 9 3 L 10 3",
        "thermometer": "M 14 4 L 14 14.54 C 15.568 15.445 16.332 17.291 15.864 19.039 C 15.395 20.788 13.81 22.004 12 22.004 C 10.19 22.004 8.605 20.788 8.136 19.039 C 7.668 17.291 8.432 15.445 10 14.54 L 10 4 C 10 2.895 10.895 2 12 2 C 13.105 2 14 2.895 14 4",
        "timer": "M 10 2 L 14 2 M 12 14 L 15 11 O 12 14 8 8",
        "toggle-left": "O 9 12 3 3 R 2 5 20 14 7",
        "trash": "M 10 11 L 10 17 M 14 11 L 14 17 M 19 6 L 19 20 C 19 21.105 18.105 22 17 22 L 7 22 C 5.895 22 5 21.105 5 20 L 5 6 M 3 6 L 21 6 M 8 6 L 8 4 C 8 2.895 8.895 2 10 2 L 14 2 C 15.105 2 16 2.895 16 4 L 16 6",
        "trash-2": "M 10 11 L 10 17 M 14 11 L 14 17 M 19 6 L 19 20 C 19 21.105 18.105 22 17 22 L 7 22 C 5.895 22 5 21.105 5 20 L 5 6 M 3 6 L 21 6 M 8 6 L 8 4 C 8 2.895 8.895 2 10 2 L 14 2 C 15.105 2 16 2.895 16 4 L 16 6",
        "triangle-alert": "M 21.73 18 L 13.73 4 C 13.375 3.373 12.71 2.986 11.99 2.986 C 11.27 2.986 10.605 3.373 10.25 4 L 2.25 18 C 1.891 18.622 1.893 19.388 2.254 20.008 C 2.616 20.628 3.282 21.006 4 21 L 20 21 C 20.714 20.999 21.374 20.618 21.731 19.999 C 22.087 19.38 22.087 18.618 21.73 18 M 12 9 L 12 13 M 12 17 L 12.01 17",
        "type": "M 12 4 L 12 20 M 4 7 L 4 5 C 4 4.448 4.448 4 5 4 L 19 4 C 19.552 4 20 4.448 20 5 L 20 7 M 9 20 L 15 20",
        "undo-2": "M 9 14 L 4 9 L 9 4 M 4 9 L 14.5 9 C 17.538 9 20 11.462 20 14.5 C 20 17.538 17.538 20 14.5 20 L 11 20",
        "unfold-vertical": "M 10 12 L 8 12 M 12 16 L 12 22 M 12 2 L 12 8 M 16 12 L 14 12 M 22 12 L 20 12 M 4 12 L 2 12 M 9 19 L 12 22 L 15 19 M 9 5 L 12 2 L 15 5",
        "upload": "M 12 3 L 12 15 M 17 8 L 12 3 L 7 8 M 21 15 L 21 19 C 21 20.105 20.105 21 19 21 L 5 21 C 3.895 21 3 20.105 3 19 L 3 15",
        "user": "M 19 21 L 19 19 C 19 16.791 17.209 15 15 15 L 9 15 C 6.791 15 5 16.791 5 19 L 5 21 O 12 7 4 4",
        "video": "M 16 13 L 21.223 16.482 C 21.376 16.584 21.574 16.594 21.736 16.507 C 21.898 16.42 22 16.25 22 16.066 L 22 7.87 C 22 7.691 21.904 7.525 21.749 7.436 C 21.594 7.347 21.403 7.348 21.248 7.438 L 16 10.5 R 2 6 14 12 2",
        "volume-2": "M 11 4.702 C 11 4.417 10.828 4.161 10.565 4.052 C 10.301 3.943 9.999 4.003 9.797 4.204 L 6.413 7.587 C 6.149 7.852 5.79 8.001 5.416 8 L 3 8 C 2.448 8 2 8.448 2 9 L 2 15 C 2 15.552 2.448 16 3 16 L 5.416 16 C 5.79 15.999 6.149 16.148 6.413 16.413 L 9.796 19.797 C 9.998 19.999 10.301 20.06 10.565 19.95 C 10.829 19.841 11 19.583 11 19.298 Z M 16 9 C 17.333 10.778 17.333 13.222 16 15 M 19.364 18.364 C 21.052 16.676 22 14.387 22 12 C 22 9.613 21.052 7.324 19.364 5.636",
        "wand-sparkles": "M 21.64 3.64 L 20.36 2.36 C 20.133 2.13 19.823 2.001 19.5 2.001 C 19.177 2.001 18.867 2.13 18.64 2.36 L 2.36 18.64 C 2.13 18.867 2.001 19.177 2.001 19.5 C 2.001 19.823 2.13 20.133 2.36 20.36 L 3.64 21.64 C 3.866 21.872 4.176 22.003 4.5 22.003 C 4.824 22.003 5.134 21.872 5.36 21.64 L 21.64 5.36 C 21.872 5.134 22.003 4.824 22.003 4.5 C 22.003 4.176 21.872 3.866 21.64 3.64 M 14 7 L 17 10 M 5 6 L 5 10 M 19 14 L 19 18 M 10 2 L 10 4 M 7 8 L 3 8 M 21 16 L 17 16 M 11 3 L 9 3",
        "waypoints": "M 10.586 5.414 L 5.414 10.586 M 18.586 13.414 L 13.414 18.586 M 6 12 L 18 12 O 12 20 2 2 O 12 4 2 2 O 20 12 2 2 O 4 12 2 2",
        "wifi": "M 12 20 L 12.01 20 M 2 8.82 C 7.694 3.727 16.306 3.727 22 8.82 M 5 12.859 C 8.888 9.048 15.112 9.048 19 12.859 M 8.5 16.429 C 10.444 14.523 13.556 14.523 15.5 16.429",
        "wifi-off": "M 12 20 L 12.01 20 M 8.5 16.429 C 10.444 14.523 13.556 14.523 15.5 16.429 M 5 12.859 C 6.418 11.469 8.218 10.532 10.17 10.169 M 19 12.859 C 18.398 12.269 17.724 11.757 16.993 11.336 M 2 8.82 C 3.237 7.714 4.648 6.821 6.177 6.177 M 22 8.82 C 18.917 6.063 14.833 4.701 10.712 5.056 M 2 2 L 22 22",
        "wrench": "M 14.7 6.3 C 14.319 6.689 14.319 7.311 14.7 7.7 L 16.3 9.3 C 16.689 9.681 17.311 9.681 17.7 9.3 L 20.806 6.195 C 21.126 5.873 21.669 5.975 21.789 6.413 C 22.406 8.656 21.67 11.054 19.901 12.565 C 18.133 14.077 15.65 14.429 13.53 13.47 L 5.62 21.38 C 4.792 22.208 3.449 22.208 2.62 21.38 C 1.792 20.551 1.793 19.208 2.621 18.38 L 10.531 10.47 C 9.572 8.35 9.924 5.867 11.436 4.099 C 12.947 2.33 15.345 1.594 17.588 2.211 C 18.026 2.331 18.128 2.873 17.807 3.195 Z",
        "x": "M 18 6 L 6 18 M 6 6 L 18 18",
        "zap": "M 15.914 4 C 16.147 3.34 15.892 2.606 15.3 2.232 C 14.708 1.859 13.936 1.944 13.44 2.439 L 4.44 11.439 C 4.011 11.868 3.882 12.513 4.114 13.074 C 4.346 13.634 4.893 14 5.5 14 L 9.502 14 C 9.664 14 9.816 14.079 9.91 14.211 C 10.003 14.344 10.027 14.513 9.973 14.666 L 8.086 20 C 7.853 20.661 8.108 21.395 8.701 21.768 C 9.293 22.142 10.066 22.055 10.561 21.56 L 19.561 12.56 C 19.99 12.131 20.118 11.486 19.885 10.926 C 19.653 10.365 19.106 10 18.5 10 L 14.503 10 C 14.34 10 14.188 9.921 14.094 9.789 C 14 9.656 13.977 9.486 14.031 9.333 Z",
    ]
}
