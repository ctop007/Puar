import AppKit
import Vision

/// 归一化矩形统一以左上角为原点，主屏左侧的显示器也遵循此约定。
struct OCRBlock: Equatable {
    var text: String
    var rect: CGRect
    var lineHeight: CGFloat? = nil
}

enum CaptureOCR {
    /// 纯色小选区不必等待系统首次准备识别模型。只比较完整的原始像素，不抽样或设置灰度阈值。
    static func isSolidBitmap(_ image: CGImage) -> Bool {
        let stride = image.bytesPerRow
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              image.width > 0, image.height > 0, stride > 0, image.width <= stride / 4,
              image.height <= (16 * 1024 * 1024) / stride,
              let data = image.dataProvider?.data, CFDataGetLength(data) == stride * image.height,
              let pixels = CFDataGetBytePtr(data) else { return false }
        return withExtendedLifetime(data) {
            let row = image.width * 4
            if row > 4 && memcmp(pixels, pixels + 4, row - 4) != 0 { return false }
            for index in 1..<image.height {
                if memcmp(pixels, pixels + index * stride, row) != 0 { return false }
            }
            return true
        }
    }

    static func recognize(_ image: CGImage) async throws -> [OCRBlock] {
        paragraphs(try await lines(image))
    }

    static func lines(_ image: CGImage) async throws -> [OCRBlock] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US", "zh-Hans", "zh-Hant", "ja-JP"]
        request.automaticallyDetectsLanguage = true
        let work = Task.detached(priority: .userInitiated) { () throws -> [OCRBlock] in
            try Task.checkCancellation()
            if isSolidBitmap(image) { return [] }
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image).perform([request])
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { observation in
                guard let candidate = observation.topCandidates(1).first,
                      !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let b = observation.boundingBox
                return OCRBlock(text: candidate.string, rect: CGRect(x: b.minX, y: 1-b.maxY,
                                                                      width: b.width, height: b.height), lineHeight: b.height)
            }
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            request.cancel()
            work.cancel()
        }
    }

    static func sensitiveRegions(in lines: [OCRBlock], size: CGSize) -> [CGRect] {
        let pattern = #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}|(?<![0-9])(?:\+?[0-9][ ()-]*){7,19}[0-9X](?![0-9])"#
        return lines.compactMap { line in
            guard line.text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
            return CGRect(x: line.rect.minX * size.width, y: (1 - line.rect.maxY) * size.height,
                          width: line.rect.width * size.width, height: line.rect.height * size.height)
                .insetBy(dx: -3, dy: -2).intersection(CGRect(origin: .zero, size: size))
        }
    }

    /// 在同一栏内合并相邻文本行，跨栏宽标题独立于下方的窄正文栏。
    static func paragraphs(_ lines: [OCRBlock]) -> [OCRBlock] {
        var result = [OCRBlock]()
        var lastLine = [CGRect]()
        for line in lines.sorted(by: { $0.rect.minY < $1.rect.minY }) {
            let b = line.rect
            let candidates = lastLine.indices.filter { index in
                let a = lastLine[index]
                let h = max(a.height,b.height)
                let gap = b.minY-a.maxY
                let overlap = min(a.maxX,b.maxX)-max(a.minX,b.minX)
                guard min(a.height,b.height) >= h * 0.72,
                    gap >= -min(a.height,b.height)*0.28 && gap < h*0.95 &&
                    abs(a.minX-b.minX) < max(0.025,h) &&
                    overlap >= 0.72 * min(a.width,b.width) else { return false }
                if max(a.width,b.width) < min(a.width,b.width)*2.1 { return true }
                // 自动换行后的末行可能只有几个词，仍属于同一句。
                // 宽标题下方出现第二栏时应另起一段。
                return a.width > b.width && !lines.contains {
                    $0.rect.minX >= b.maxX && $0.rect.minX < a.maxX && abs($0.rect.midY-b.midY) < h/2
                }
            }
            if let i = candidates.min(by: { abs(lastLine[$0].maxY-b.minY) < abs(lastLine[$1].maxY-b.minY) }) {
                let joiner = result[i].text.last?.isASCII == true && line.text.first?.isASCII == true ? " " : ""
                result[i].text += joiner + line.text
                result[i].rect = result[i].rect.union(b)
                lastLine[i] = b
            } else { result.append(line); lastLine.append(b) }
        }
        return result
    }
}

struct TranslatedPlacement {
    let text: String
    let sourceFrame: CGRect
    let frame: CGRect
    let font: NSFont
    let textHeight: CGFloat

    var textFrame: CGRect {
        CGRect(x: frame.minX + 2, y: frame.midY - textHeight/2, width: max(1, frame.width - 4), height: textHeight)
    }
}

enum OverlayLayout {
    static let fontSize: CGFloat = 16
    static func place(_ blocks: [OCRBlock], in size: CGSize) -> [TranslatedPlacement] {
        guard size.width > 0, size.height > 0 else { return [] }
        var placed = [TranslatedPlacement]()
        let ordered = blocks.sorted { $0.rect.minY < $1.rect.minY }
        for block in ordered {
            let x = max(0, min(size.width-1, block.rect.minX*size.width))
            let font = NSFont.systemFont(ofSize: block.lineHeight.map { min(32, max(10, $0 * size.height)) } ?? fontSize)
            let source = CGRect(x: x, y: max(0, block.rect.minY * size.height),
                                width: block.rect.width * size.width, height: block.rect.height * size.height)
            var textHeight: CGFloat = 0
            func frame(width: CGFloat) -> CGRect {
                let textRect = (block.text as NSString).boundingRect(with: NSSize(width: max(1, width - 4), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin,.usesFontLeading], attributes: [.font:font])
                var y = source.minY
                for prior in placed where prior.frame.minX < x+width && prior.frame.maxX > x {
                    y = max(y, prior.frame.maxY+3)
                }
                textHeight = ceil(max(textRect.height, font.ascender - font.descender))
                return CGRect(x: x, y: y, width: width, height: max(source.height, textHeight + 3))
            }
            let naturalWidth = max(88, block.rect.width * size.width + 8)
            var rect = frame(width: max(1, min(size.width-3-x, naturalWidth)))
            // 相邻栏错落排布时，译文段落可能越过邻栏顶部。
            // 放置后续段落前先预留栏间距。
            for neighbor in ordered where neighbor.rect.minX > block.rect.minX && neighbor.rect.minX >= block.rect.maxX-0.005 {
                let available = max(1, neighbor.rect.minX*size.width-8-x)
                if available < rect.width, neighbor.rect.maxY > block.rect.minY-0.03,
                   neighbor.rect.minY*size.height < max(rect.maxY, block.rect.maxY*size.height)+3 {
                    rect = frame(width: available)
                }
            }
            placed.append(TranslatedPlacement(text: block.text, sourceFrame: source, frame: rect, font: font, textHeight: textHeight))
        }
        return placed
    }
}
