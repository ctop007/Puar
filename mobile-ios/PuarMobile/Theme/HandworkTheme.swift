import SwiftUI
import UIKit
import PuarShared

/// Puar Handwork 松青手作品牌视觉规范（自适应 iOS 深色与浅色外观）。
enum HandworkTheme {
    static let canvasBackground = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.086, green: 0.098, blue: 0.094, alpha: 1.0) // 玄墨松灰深色背景
            : UIColor(red: 0.957, green: 0.961, blue: 0.953, alpha: 1.0) // 温润宣纸浅色背景
    })

    static let cardSurface = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.122, green: 0.141, blue: 0.133, alpha: 1.0) // 深色卡片表面
            : UIColor.white
    })

    static let cardBorder = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.200, green: 0.231, blue: 0.216, alpha: 1.0) // 深色卡片描边
            : UIColor(red: 0.882, green: 0.902, blue: 0.886, alpha: 1.0) // 浅色卡片细描边
    })

    static let subtleSurface = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.157, green: 0.184, blue: 0.173, alpha: 1.0)
            : UIColor(red: 0.922, green: 0.933, blue: 0.925, alpha: 1.0)
    })

    static let pineAccent = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.298, green: 0.686, blue: 0.510, alpha: 1.0) // 深色松青主色
            : UIColor(red: 0.180, green: 0.490, blue: 0.357, alpha: 1.0) // 浅色松青主色
    })

    static let pineSoft = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.114, green: 0.220, blue: 0.169, alpha: 1.0)
            : UIColor(red: 0.890, green: 0.945, blue: 0.918, alpha: 1.0)
    })

    static let inkPrimary = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.933, green: 0.949, blue: 0.941, alpha: 1.0)
            : UIColor(red: 0.094, green: 0.110, blue: 0.102, alpha: 1.0)
    })

    static let inkSecondary = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.612, green: 0.659, blue: 0.631, alpha: 1.0)
            : UIColor(red: 0.361, green: 0.404, blue: 0.380, alpha: 1.0)
    })

    static let warningAmber = Color(red: 0.851, green: 0.478, blue: 0.094)
    static let dangerRed = Color(red: 0.851, green: 0.239, blue: 0.271)

    /// 待办 1-3 档优先级配色梯度（1档朱砂红、2档琥珀橙、3档霁青蓝）。
    struct PriorityColors {
        let badgeFill: Color
        let badgeInk: Color
        let rowTint: Color
        let borderColor: Color
    }

    static func priorityColors(for priority: TodoPriority) -> PriorityColors {
        switch priority {
        case .high:
            return PriorityColors(
                badgeFill: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.29, green: 0.13, blue: 0.14, alpha: 1) : UIColor(red: 0.99, green: 0.91, blue: 0.92, alpha: 1) }),
                badgeInk: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1.0, green: 0.60, blue: 0.63, alpha: 1) : UIColor(red: 0.78, green: 0.18, blue: 0.22, alpha: 1) }),
                rowTint: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.94, green: 0.42, blue: 0.44, alpha: 0.18) : UIColor(red: 0.85, green: 0.24, blue: 0.27, alpha: 0.09) }),
                borderColor: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.94, green: 0.42, blue: 0.44, alpha: 0.40) : UIColor(red: 0.85, green: 0.24, blue: 0.27, alpha: 0.30) })
            )
        case .medium:
            return PriorityColors(
                badgeFill: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.28, green: 0.19, blue: 0.09, alpha: 1) : UIColor(red: 1.0, green: 0.95, blue: 0.88, alpha: 1) }),
                badgeInk: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1.0, green: 0.75, blue: 0.47, alpha: 1) : UIColor(red: 0.72, green: 0.38, blue: 0.04, alpha: 1) }),
                rowTint: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.94, green: 0.60, blue: 0.24, alpha: 0.15) : UIColor(red: 0.85, green: 0.48, blue: 0.09, alpha: 0.08) }),
                borderColor: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.94, green: 0.60, blue: 0.24, alpha: 0.35) : UIColor(red: 0.85, green: 0.48, blue: 0.09, alpha: 0.26) })
            )
        case .low:
            return PriorityColors(
                badgeFill: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.11, green: 0.20, blue: 0.32, alpha: 1) : UIColor(red: 0.91, green: 0.95, blue: 0.99, alpha: 1) }),
                badgeInk: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.60, green: 0.76, blue: 1.0, alpha: 1) : UIColor(red: 0.12, green: 0.37, blue: 0.73, alpha: 1) }),
                rowTint: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.36, green: 0.61, blue: 1.0, alpha: 0.12) : UIColor(red: 0.17, green: 0.45, blue: 0.85, alpha: 0.06) }),
                borderColor: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.36, green: 0.61, blue: 1.0, alpha: 0.30) : UIColor(red: 0.17, green: 0.45, blue: 0.85, alpha: 0.24) })
            )
        case .none:
            return PriorityColors(
                badgeFill: subtleSurface,
                badgeInk: inkSecondary,
                rowTint: cardSurface,
                borderColor: cardBorder
            )
        }
    }
}

/// Handwork 16pt 精致圆角细描边卡片容器。
struct HandworkCard<Content: View>: View {
    var background: Color = HandworkTheme.cardSurface
    var border: Color = HandworkTheme.cardBorder
    var padding: CGFloat = 15
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(border, lineWidth: 1)
        )
    }
}

/// Handwork 精致状态徽章胶囊。
struct HandworkBadge: View {
    let text: String
    var background: Color = HandworkTheme.pineSoft
    var foreground: Color = HandworkTheme.pineAccent

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
