import AppKit

enum PuarBrand {
    static let name = "Puar"
}

// 按显示精度保存读数，采样的小幅波动不会触发重复绘制。
struct MenuBarRates: Equatable {
    let upload: String
    let download: String

    init(upload: Double, download: Double) {
        self.upload = Self.format(upload)
        self.download = Self.format(download)
    }

    private static func format(_ rate: Double) -> String {
        guard rate.isFinite, rate > 0 else { return "0 B/s" }
        var amount = rate
        for unit in ["B/s", "K/s", "M/s", "G/s"] {
            if amount < 999.5 {
                let decimals = unit != "B/s" && amount < 99.95 ? 1 : 0
                return String(format: "%.*f", decimals, amount) + " " + unit
            }
            amount /= 1000
        }
        return ">999 G/s"
    }
}

enum MenuBarIcon {
    // 以菜单栏的实际字号绘制轮廓；透明折面由系统随壁纸和选中状态着色。
    static let paper: NSImage = {
        let image = NSImage(size: NSSize(width: 19, height: 16), flipped: true) { _ in
            let front = NSBezierPath()
            front.move(to: NSPoint(x: 0.8, y: 8.7))
            front.curve(to: NSPoint(x: 8.9, y: 2.6), controlPoint1: NSPoint(x: 0.2, y: 8.0), controlPoint2: NSPoint(x: 7.6, y: 2.5))
            front.curve(to: NSPoint(x: 18.0, y: 4.0), controlPoint1: NSPoint(x: 12.4, y: 2.2), controlPoint2: NSPoint(x: 15.2, y: 7.3))
            front.curve(to: NSPoint(x: 8.5, y: 13.3), controlPoint1: NSPoint(x: 16.3, y: 6.1), controlPoint2: NSPoint(x: 10.4, y: 13.4))
            front.curve(to: NSPoint(x: 0.8, y: 8.7), controlPoint1: NSPoint(x: 6.9, y: 13.6), controlPoint2: NSPoint(x: 2.6, y: 9.9))
            front.close()
            NSColor.black.setFill()
            front.fill()

            let fold = NSBezierPath()
            fold.move(to: NSPoint(x: 18.0, y: 4.0))
            fold.curve(to: NSPoint(x: 8.5, y: 13.3), controlPoint1: NSPoint(x: 16.3, y: 6.1), controlPoint2: NSPoint(x: 10.4, y: 13.4))
            fold.curve(to: NSPoint(x: 18.0, y: 4.0), controlPoint1: NSPoint(x: 12.1, y: 11.6), controlPoint2: NSPoint(x: 19.1, y: 11.1))
            fold.close()
            NSColor.black.withAlphaComponent(0.65).setFill()
            fold.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = PuarBrand.name
        return image
    }()

    private static let running = template("record.circle")
    private static let paused = template("pause.circle.fill")

    private static func template(_ symbol: String) -> NSImage? {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        return image
    }

    private static let brandTitle = NSAttributedString(string: PuarBrand.name, attributes: SafeDrawingFont.attributes(
        font: SafeDrawingFont.menuBar(ofSize: 0),
        foregroundColor: NSColor.black
    ))
    private static let rateAttributes: [NSAttributedString.Key: Any] = SafeDrawingFont.attributes(
        font: SafeDrawingFont.monospacedDigitSystem(ofSize: 9, weight: .medium),
        foregroundColor: NSColor.black
    )
    private static let ratesWidth: CGFloat = {
        // 为小数、最宽单位和超出量程的读数预留同一列。
        let valueWidth = max("99.9 M/s".size(withAttributes: rateAttributes).width,
                             ">999 G/s".size(withAttributes: rateAttributes).width)
        return ceil("↑".size(withAttributes: rateAttributes).width) + 2 + ceil(valueWidth)
    }()

    private static func image(for rates: MenuBarRates, showsName: Bool) -> NSImage {
        let nameX = paper.size.width + 3
        let arrowX = nameX + (showsName ? ceil(brandTitle.size().width) + 3 : 0)
        let image = NSImage(size: NSSize(width: arrowX + ratesWidth, height: 18), flipped: false) { rect in
            paper.draw(in: NSRect(origin: NSPoint(x: 0, y: 1), size: paper.size))
            if showsName {
                brandTitle.draw(at: NSPoint(x: nameX, y: floor((rect.height - brandTitle.size().height) / 2)))
            }
            func drawRow(_ arrow: String, _ value: String, y: CGFloat) {
                arrow.draw(at: NSPoint(x: arrowX, y: y), withAttributes: rateAttributes)
                let x = rect.maxX - value.size(withAttributes: rateAttributes).width
                value.draw(at: NSPoint(x: x, y: y), withAttributes: rateAttributes)
            }
            drawRow("↑", rates.upload, y: 9)
            drawRow("↓", rates.download, y: 0)
            return true
        }
        image.isTemplate = true
        return image
    }

    @MainActor
    static func update(_ button: NSStatusBarButton, recording: Bool, paused: Bool, label: String, showsName: Bool,
                       relayRates: MenuBarRates? = nil, metricsSnapshot: StatusBarRenderSnapshot? = nil) {
        let value: String?
        if recording {
            button.image = paused ? Self.paused : running
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            let time = label.split(separator: " ").last.flatMap { $0.contains(":") ? String($0) : nil }
            let title = time ?? label
            button.title = " " + title
            button.imagePosition = .imageLeading
            value = label
        } else if let metricsSnapshot, !metricsSnapshot.items.isEmpty, !metricsSnapshot.isLogoOnly {
            button.image = metricsSnapshot.renderStatusBarImage()
            button.title = showsName && metricsSnapshot.showsLogo ? " " + PuarBrand.name : ""
            button.font = .menuBarFont(ofSize: 0)
            button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
            value = metricsSnapshot.accessibilitySummary
        } else if let relayRates {
            button.image = image(for: relayRates, showsName: showsName)
            button.title = ""
            button.imagePosition = .imageOnly
            value = "↑ \(relayRates.upload)  ↓ \(relayRates.download)"
        } else {
            button.image = paper
            button.font = .menuBarFont(ofSize: 0)
            button.title = showsName ? " " + PuarBrand.name : ""
            button.imagePosition = showsName ? .imageLeading : .imageOnly
            value = nil
        }
        button.toolTip = value.map { "\(PuarBrand.name) · \($0)" } ?? PuarBrand.name
        button.setAccessibilityLabel(PuarBrand.name)
        button.setAccessibilityValue(value)
    }
}
