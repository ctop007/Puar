import AppKit
import FinderMenuKit
import SwiftUI

/// 主应用统一的 Lucide 矢量图标桥接与光学排版工具。
enum Lucide {
    /// 将 SwiftUI 字重映射为 Lucide 矢量描边字重档位。
    static func strokeWeight(for weight: Font.Weight) -> LucideIconCatalog.StrokeWeight {
        switch weight {
        case .ultraLight, .thin, .light:
            return .light
        case .regular:
            return .regular
        case .medium:
            return .medium
        case .semibold:
            return .semibold
        case .bold, .heavy, .black:
            return .bold
        default:
            return .regular
        }
    }

    /// 将名义字号换算为与中文苹方字框视觉重心对齐的 24×24 画布尺寸。
    static func opticalCanvasSize(for pointSize: CGFloat, exact: Bool = false) -> CGFloat {
        if exact { return max(6, pointSize) }
        return max(8, (pointSize * 1.14 * 2).rounded() / 2)
    }

    /// 判断图标标识是否存在于统一 Lucide 矢量库中。
    static func contains(_ name: String) -> Bool {
        LucideIconCatalog.contains(name)
    }

    /// 生成指定尺寸与字重的 AppKit 模板矢量图像。
    static func nsImage(
        _ name: String,
        size: CGFloat = 13.5,
        weight: LucideIconCatalog.StrokeWeight = .regular,
        exactCanvas: Bool = false,
        accessibilityDescription: String? = nil
    ) -> NSImage {
        let canvas = opticalCanvasSize(for: size, exact: exactCanvas)
        if let image = LucideIconCatalog.templateImage(
            name,
            size: canvas,
            weight: weight,
            accessibilityDescription: accessibilityDescription
        ) {
            return image
        }
        let fallback = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription) ?? NSImage(size: NSSize(width: canvas, height: canvas))
        fallback.isTemplate = true
        return fallback
    }

    /// 生成可直接放入 SwiftUI 视图、原生菜单与画布的模板矢量 Image。
    static func image(
        _ name: String,
        size: CGFloat = 13,
        weight: Font.Weight = .regular,
        exactCanvas: Bool = false
    ) -> Image {
        Image(
            nsImage: nsImage(
                name,
                size: size,
                weight: strokeWeight(for: weight),
                exactCanvas: exactCanvas
            )
        )
        .renderingMode(.template)
    }
}

/// 统一的 Lucide 矢量图标视图组件，自动响应前景色、字号与无障碍层级。
struct HandworkIcon: View {
    let name: String
    var size: CGFloat = 13
    var weight: Font.Weight = .regular
    var exactCanvas = false

    init(_ name: String, size: CGFloat = 13, weight: Font.Weight = .regular, exactCanvas: Bool = false) {
        self.name = name
        self.size = size
        self.weight = weight
        self.exactCanvas = exactCanvas
    }

    var body: some View {
        Lucide.image(name, size: size, weight: weight, exactCanvas: exactCanvas)
    }
}

/// 统一的图文标签组件，兼容按钮、返回栏、上下文菜单及仅图标样式。
struct HandworkLabel: View {
    let title: String
    let icon: String
    var size: CGFloat = 13
    var weight: Font.Weight = .medium

    init(_ title: String, icon: String, size: CGFloat = 13, weight: Font.Weight = .medium) {
        self.title = title
        self.icon = icon
        self.size = size
        self.weight = weight
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Lucide.image(icon, size: size, weight: weight)
        }
    }
}
