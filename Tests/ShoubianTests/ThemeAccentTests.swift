import AppKit
import XCTest
@testable import Shoubian

final class ThemeAccentTests: XCTestCase {
    func testThemePersistsAcrossLaunchAndInvalidStorageReturnsToDefault() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let theme = HandworkTheme(defaults: defaults)
        XCTAssertEqual(theme.palette.rgb, AccentPalette.defaultRGB)
        theme.select(0x1234AB)
        XCTAssertEqual(HandworkTheme(defaults: defaults).palette.rgb, 0x1234AB)
        defaults.set(-5, forKey: "appearance.accentRGB")
        XCTAssertEqual(HandworkTheme(defaults: defaults).palette.rgb, AccentPalette.defaultRGB)
    }

    @MainActor func testPresetAndExtremeCustomColorsKeepLabelsReadable() throws {
        for rgb in AccentPalette.presets.map(\.rgb) + [0xFFFFFF, 0x000000, 0xFFFF00] {
            let palette = AccentPalette(rgb: rgb)
            for style in [NSAppearance.Name.aqua, .darkAqua] {
                let appearance = try XCTUnwrap(NSAppearance(named: style))
                func luminance(_ c: NSColor) throws -> CGFloat {
                    var resolved: NSColor?
                    appearance.performAsCurrentDrawingAppearance { resolved = c.usingColorSpace(.sRGB) }
                    let value = try XCTUnwrap(resolved)
                    func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                    return 0.2126 * linear(value.redComponent) + 0.7152 * linear(value.greenComponent) + 0.0722 * linear(value.blueComponent)
                }
                for (text, background) in [(palette.ink, palette.soft), (palette.onFill, palette.fill)] {
                    let a = try luminance(text), b = try luminance(background)
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5)
                }
            }
        }
    }
}
