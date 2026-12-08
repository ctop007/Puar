import AppKit
import SwiftUI

enum HandworkStyle {
    private static func native(_ name: String, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: NSColor.Name("Handwork" + name)) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    static var nsAccent: NSColor { HandworkTheme.shared.palette.fill }
    static var nsAccentHover: NSColor { HandworkTheme.shared.palette.hover }
    static var nsInkAccent: NSColor { HandworkTheme.shared.palette.ink }
    static var nsSoftAccent: NSColor { HandworkTheme.shared.palette.soft }
    static let nsCanvas = native("Canvas", light: 0xF4F5F3, dark: 0x161918)
    static let nsSurface = native("Surface", light: 0xFFFFFF, dark: 0x1F2422)
    static let nsSurfaceElevated = native("SurfaceElevated", light: 0xFAFBFA, dark: 0x262C29)
    static let nsStroke = native("Stroke", light: 0xE1E6E2, dark: 0x333B37)
    static let nsStrokeStrong = native("StrokeStrong", light: 0xCDD5CF, dark: 0x45504A)
    static let nsTextPrimary = native("TextPrimary", light: 0x181C1A, dark: 0xEEF2F0)
    static let nsTextSecondary = native("TextSecondary", light: 0x5E6862, dark: 0x9CA8A2)
    static let nsTextTertiary = native("TextTertiary", light: 0x8C9690, dark: 0x6E7A74)
    static let nsDanger = native("Danger", light: 0xD93D45, dark: 0xF0646A)
    static let nsDangerSoft = native("DangerSoft", light: 0xFDECEC, dark: 0x3A2123)
    static let nsWarning = native("Warning", light: 0xC97A18, dark: 0xEBA447)
    static let nsWarningSoft = native("WarningSoft", light: 0xFDF3E3, dark: 0x382B19)
    static let nsInfo = native("Info", light: 0x4663D9, dark: 0x7C96FF)
    static let nsInfoSoft = native("InfoSoft", light: 0xECEFFE, dark: 0x222940)

    static var accent: Color { Color(nsColor: nsAccent) }
    static var accentHover: Color { Color(nsColor: nsAccentHover) }
    static var inkAccent: Color { Color(nsColor: nsInkAccent) }
    static var softAccent: Color { Color(nsColor: nsSoftAccent) }
    static let canvas = Color(nsColor: nsCanvas)
    static let surface = Color(nsColor: nsSurface)
    static let surfaceElevated = Color(nsColor: nsSurfaceElevated)
    static let stroke = Color(nsColor: nsStroke)
    static let strokeStrong = Color(nsColor: nsStrokeStrong)
    static let textPrimary = Color(nsColor: nsTextPrimary)
    static let textSecondary = Color(nsColor: nsTextSecondary)
    static let textTertiary = Color(nsColor: nsTextTertiary)
    static let danger = Color(nsColor: nsDanger)
    static let dangerSoft = Color(nsColor: nsDangerSoft)
    static let warning = Color(nsColor: nsWarning)
    static let warningSoft = Color(nsColor: nsWarningSoft)
    static let info = Color(nsColor: nsInfo)
    static let infoSoft = Color(nsColor: nsInfoSoft)

    static var onAccent: Color { Color(nsColor: HandworkTheme.shared.palette.onFill) }
    static let warningInk = Color(nsColor: native("WarningInk", light: 0x8A5310, dark: 0xF1B866))
    static let dangerInk = Color(nsColor: native("DangerInk", light: 0xB42B34, dark: 0xFF9396))

    enum Radius {
        static let panel: CGFloat = 16
        static let card: CGFloat = 14
        static let field: CGFloat = 10
        static let button: CGFloat = 8
        static let small: CGFloat = 6
    }

    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    static func hairline(_ displayScale: CGFloat) -> CGFloat { 1 / max(1, displayScale) }

    static func shadowColor(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .clear : .black.opacity(0.035)
    }

    static let pageTitle = Font.system(size: 26, weight: .bold)
    static let sectionTitle = Font.system(size: 17, weight: .semibold)
    static let cardTitle = Font.system(size: 14, weight: .semibold)
    static let rowTitle = Font.system(size: 13.5, weight: .medium)
    static let bodyFont = Font.system(size: 13)
    static let caption = Font.system(size: 11.5)
    static let micro = Font.system(size: 10.5, weight: .medium).monospacedDigit()
}

struct HandworkBrandMark: View {
    var size: CGFloat

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
