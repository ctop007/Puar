import AppKit
import Vision

/// 归一化矩形统一以左上角为原点，主屏左侧的显示器也遵循此约定。
struct OCRBlock: Equatable {
    var text: String
    var rect: CGRect
    var lineHeight: CGFloat? = nil
}

enum CaptureOCR {
    private static let prewarmLock = NSLock()
    private static var prewarmStarted = false

    /// 缓存系统支持的全部识别语种，将常用语种置前并保留韩语、俄语、法德西等小语种。
    private static let preferredRecognitionLanguages: [String] = {
        let priority = ["zh-Hans", "en-US", "zh-Hant", "ja-JP", "ko-KR"]
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? priority
        var ordered = [String]()
        var seen = Set<String>()
        for code in priority where supported.contains(code) {
            if seen.insert(code).inserted { ordered.append(code) }
        }
        for code in supported where seen.insert(code).inserted {
            ordered.append(code)
        }
        return ordered.isEmpty ? priority : ordered
    }()

    /// 在用户开始框选截图翻译/取字时后台单次预热 Vision 模型，避免首次点击后干等冷启动。
    static func prewarmIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let shouldStart: Bool = {
            prewarmLock.lock()
            defer { prewarmLock.unlock() }
            if prewarmStarted { return false }
            prewarmStarted = true
            return true
        }()
        guard shouldStart else { return }
        Task.detached(priority: .utility) {
            autoreleasepool {
                guard let cg = CGContext(data: nil, width: 48, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.fill(CGRect(x: 0, y: 0, width: 48, height: 24))
                let previous = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
                ("Hi 你好" as NSString).draw(at: CGPoint(x: 4, y: 4),
                                            withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
                NSGraphicsContext.current = previous
                guard let sample = cg.makeImage() else { return }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = preferredRecognitionLanguages
                request.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(cgImage: sample).perform([request])
            }
        }
    }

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

    private static func makeRequest(level: VNRequestTextRecognitionLevel) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = true
        request.recognitionLanguages = preferredRecognitionLanguages
        request.automaticallyDetectsLanguage = true
        return request
    }

    /// 超大图按长边上限等比降采样，缩短识别耗时并降低峰值内存；归一化坐标与原图保持一致。
    private static func downscaledImageIfNeeded(_ image: CGImage, maxEdge: CGFloat = 3200) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxEdge, longest > 0 else { return image }
        let ratio = maxEdge / longest
        let width = max(1, Int((CGFloat(image.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(image.height) * ratio).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// 采样四边边缘像素均值，作为自然留白底色，避免补白边缘产生对比伪影。
    private static func averageBorderColor(_ image: CGImage) -> CGColor {
        let width = image.width
        let height = image.height
        let fallback = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let raw = context.data else {
            return fallback
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = raw.assumingMemoryBound(to: UInt8.self)
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, count = 0.0
        func addPixel(x: Int, y: Int) {
            let offset = (y * width + x) * 4
            let a = Double(pixels[offset + 3])
            guard a > 0 else { return }
            let scale = 255.0 / a
            rSum += min(255.0, Double(pixels[offset]) * scale)
            gSum += min(255.0, Double(pixels[offset + 1]) * scale)
            bSum += min(255.0, Double(pixels[offset + 2]) * scale)
            count += 1
        }
        let stepX = max(1, width / 64)
        let stepY = max(1, height / 64)
        for x in stride(from: 0, to: width, by: stepX) {
            addPixel(x: x, y: 0)
            if height > 1 { addPixel(x: x, y: height - 1) }
        }
        for y in stride(from: 1, to: max(1, height - 1), by: stepY) {
            addPixel(x: 0, y: y)
            if width > 1 { addPixel(x: width - 1, y: y) }
        }
        guard count > 0 else { return fallback }
        return CGColor(srgbRed: CGFloat(rSum / count / 255.0),
                       green: CGFloat(gSum / count / 255.0),
                       blue: CGFloat(bSum / count / 255.0),
                       alpha: 1)
    }

    /// 针对紧贴边缘或小字号截图做自然底色留白与高质量放大，提高 Vision 检出率并返回原图在画布中的位置。
    static func makePaddedUpscaledImage(_ image: CGImage) -> (image: CGImage, contentRect: CGRect)? {
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        guard srcW > 0, srcH > 0 else { return nil }
        let minSide = min(srcW, srcH)
        let maxSide = max(srcW, srcH)
        let area = srcW * srcH
        var scale: CGFloat = 1
        if minSide < 180 || area < 40_000 {
            let targetScale: CGFloat = minSide < 48 ? 3.0 : 2.0
            scale = min(targetScale, 2400.0 / maxSide)
            scale = max(1.0, scale)
        }
        let drawW = max(1, (srcW * scale).rounded())
        let drawH = max(1, (srcH * scale).rounded())
        let pad: CGFloat = 20
        let canvasW = Int((drawW + pad * 2).rounded())
        let canvasH = Int((drawH + pad * 2).rounded())
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: canvasW, height: canvasH, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(averageBorderColor(image))
        context.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        context.interpolationQuality = .high
        let drawRect = CGRect(x: pad, y: pad, width: drawW, height: drawH)
        context.draw(image, in: drawRect)
        guard let result = context.makeImage() else { return nil }
        let normalizedContent = CGRect(x: pad / CGFloat(canvasW),
                                       y: pad / CGFloat(canvasH),
                                       width: drawW / CGFloat(canvasW),
                                       height: drawH / CGFloat(canvasH))
        return (result, normalizedContent)
    }

    private static func mapBlocks(from results: [VNRecognizedTextObservation], contentRect: CGRect?) -> [OCRBlock] {
        results.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let b = observation.boundingBox
            var topRect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            if let content = contentRect, content.width > 0, content.height > 0 {
                // contentRect 使用左上角归一化坐标；留白画布内上下对称，直接按比例映射回原图。
                let mappedX = (topRect.minX - content.minX) / content.width
                let mappedY = (topRect.minY - content.minY) / content.height
                let mappedW = topRect.width / content.width
                let mappedH = topRect.height / content.height
                let raw = CGRect(x: mappedX, y: mappedY, width: mappedW, height: mappedH)
                let clamped = raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                guard !clamped.isNull, clamped.width > 0.001, clamped.height > 0.001 else { return nil }
                topRect = clamped
            }
            return OCRBlock(text: candidate.string, rect: topRect, lineHeight: topRect.height)
        }
    }

    static func lines(_ image: CGImage) async throws -> [OCRBlock] {
        final class RequestHolder: @unchecked Sendable {
            private let lock = NSLock()
            private var current: VNRecognizeTextRequest?
            private var cancelled = false

            func set(_ request: VNRecognizeTextRequest) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if cancelled {
                    request.cancel()
                    return false
                }
                current = request
                return true
            }

            func cancel() {
                lock.lock()
                cancelled = true
                let active = current
                lock.unlock()
                active?.cancel()
            }
        }
        let holder = RequestHolder()
        let work = Task.detached(priority: .userInitiated) { () throws -> [OCRBlock] in
            try Task.checkCancellation()
            if isSolidBitmap(image) { return [] }
            try Task.checkCancellation()

            func run(on target: CGImage, level: VNRequestTextRecognitionLevel, contentRect: CGRect?) throws -> [OCRBlock] {
                let request = makeRequest(level: level)
                guard holder.set(request) else { throw CancellationError() }
                try VNImageRequestHandler(cgImage: target).perform([request])
                try Task.checkCancellation()
                return mapBlocks(from: request.results ?? [], contentRect: contentRect)
            }

            let minSide = min(image.width, image.height)
            let area = image.width * image.height
            let scaled = downscaledImageIfNeeded(image)

            do {
                if minSide < 72, let padded = makePaddedUpscaledImage(scaled) {
                    let blocks = try run(on: padded.image, level: .accurate, contentRect: padded.contentRect)
                    if !blocks.isEmpty { return blocks }
                    return try run(on: scaled, level: .accurate, contentRect: nil)
                }
                let blocks = try run(on: scaled, level: .accurate, contentRect: nil)
                if !blocks.isEmpty { return blocks }
                if (minSide < 360 || area < 240_000), let padded = makePaddedUpscaledImage(scaled) {
                    return try run(on: padded.image, level: .accurate, contentRect: padded.contentRect)
                }
                return []
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                return try run(on: scaled, level: .fast, contentRect: nil)
            }
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            holder.cancel()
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
