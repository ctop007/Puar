import AppKit
import Observation
import SwiftUI

struct AccentPalette {
    static let defaultRGB: UInt32 = 0x0B8762
    static let presets: [(name: String, rgb: UInt32)] = [
        ("松绿", defaultRGB), ("海蓝", 0x2563B8), ("靛紫", 0x7351B1),
        ("玫红", 0xB83E72), ("陶橙", 0xB65323), ("石墨", 0x586472)
    ]

    let rgb: UInt32
    let fill: NSColor
    let hover: NSColor
    let ink: NSColor
    let soft: NSColor
    let onFill: NSColor

    static func color(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    static func value(of color: NSColor) -> UInt32? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }

    init(rgb: UInt32) {
        self.rgb = rgb
        let base = Self.color(rgb)
        func tone(_ light: NSColor, _ dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }
        func mix(_ first: NSColor, _ other: NSColor, _ fraction: CGFloat) -> NSColor {
            let a = first.usingColorSpace(.sRGB) ?? first
            let b = other.usingColorSpace(.sRGB) ?? other
            func channel(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * fraction }
            return NSColor(srgbRed: channel(a.redComponent, b.redComponent), green: channel(a.greenComponent, b.greenComponent),
                           blue: channel(a.blueComponent, b.blueComponent), alpha: 1)
        }
        if rgb == Self.defaultRGB {
            fill = tone(base, Self.color(0x22B588))
            hover = tone(Self.color(0x087454), Self.color(0x2BC495))
            ink = tone(Self.color(0x087050), Self.color(0x6FE3BA))
            soft = tone(Self.color(0xE6F5EE), Self.color(0x1C362D))
            onFill = tone(.white, Self.color(0x09281E))
        } else {
            // 极浅色和极深色也应保留可读的按钮文字。
            func luminance(_ value: NSColor) -> CGFloat {
                let srgb = value.usingColorSpace(.sRGB) ?? value
                func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
                return 0.2126 * linear(srgb.redComponent) + 0.7152 * linear(srgb.greenComponent) + 0.0722 * linear(srgb.blueComponent)
            }
            var light = base
            var dark = base
            while luminance(light) > 0.18 { light = mix(light, .black, 0.12) }
            while luminance(dark) < 0.36 { dark = mix(dark, .white, 0.12) }
            fill = tone(light, dark)
            hover = tone(mix(light, .black, 0.12), mix(dark, .white, 0.12))
            ink = tone(mix(light, .black, 0.20), mix(dark, .white, 0.34))
            soft = tone(mix(light, .white, 0.91), mix(dark, Self.color(0x161918), 0.83))
            onFill = tone(.white, Self.color(0x101413))
        }
    }
}

@Observable final class HandworkTheme {
    static let shared = HandworkTheme()
    private let defaults: UserDefaults
    private(set) var palette: AccentPalette

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.object(forKey: "appearance.accentRGB") as? NSNumber
        let value = saved?.int64Value ?? Int64(AccentPalette.defaultRGB)
        palette = AccentPalette(rgb: (0...0xFFFFFF).contains(value) ? UInt32(value) : AccentPalette.defaultRGB)
    }

    func select(_ rgb: UInt32) {
        guard rgb <= 0xFFFFFF, rgb != palette.rgb else { return }
        palette = AccentPalette(rgb: rgb)
        defaults.set(Int(rgb), forKey: "appearance.accentRGB")
    }
}

struct AccentChooser: View {
    private let theme = HandworkTheme.shared

    var body: some View {
        HStack(spacing: 7) {
            ForEach(AccentPalette.presets, id: \.rgb) { preset in
                let selected = preset.rgb == theme.palette.rgb
                Button {
                    theme.select(preset.rgb)
                } label: {
                    Circle().fill(Color(nsColor: AccentPalette.color(preset.rgb)))
                        .frame(width: 18, height: 18)
                        .overlay { if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                        .padding(2)
                        .overlay { Circle().strokeBorder(selected ? HandworkStyle.inkAccent : .clear, lineWidth: 1) }
                }
                .buttonStyle(.plain).help(preset.name).accessibilityLabel(preset.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Divider().frame(height: 16)
            ColorPicker("自定义主题色", selection: Binding(
                get: { Color(nsColor: AccentPalette.color(theme.palette.rgb)) },
                set: { if let rgb = AccentPalette.value(of: NSColor($0)) { theme.select(rgb) } }
            ), supportsOpacity: false)
            .labelsHidden()
            .accessibilityLabel("自定义主题色").help("选择自定义颜色")
        }
    }
}
