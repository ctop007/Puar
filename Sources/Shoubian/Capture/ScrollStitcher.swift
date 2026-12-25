import CoreGraphics
import Foundation

/// 单帧送入长截图拼接器后的处理结果。
enum ScrollStitchResult: Equatable, Sendable {
    /// 首帧初始化完成（或自适应替换预热占位首帧）。
    case initial(width: Int, height: Int)
    /// 成功匹配并扩展了新内容（向下追加或向上前置拼接）。
    case appended(deltaPixels: Int, totalHeight: Int)
    /// 画面未发生实质滚动变化（如静止、微小蠕动或仅光标闪烁）。
    case unchanged
    /// 在已截取范围内回滚，无需重复拼接。
    case scrolledBackward
    /// 滚动过快或画面跳变导致未能找到可信重叠区域。
    case mismatch
    /// 已达到最大拼接高度上限。
    case reachedLimit(totalHeight: Int)
}

/// 最近一次有效扩展的方向，用于控制超长预览窗自动聚焦到最新拼接边缘。
enum ScrollExpandDirection: Sendable {
    case down
    case up
}

/// 灰度特征平面：水平高速降采样至最高 256 列以兼顾细笔画与实时帧率，垂直保持 1:1 原生像素精度。
private struct LumaPlane {
    static let bucketCount = 12

    let width: Int
    let height: Int
    let bytes: [UInt8]
    let activeColumns: Range<Int>
    let rowTexture: [Double]
    /// 每行按有效列均分为 12 段的平均灰度签名，用于高灵敏度 1D 快速粗配与静止侧边栏剔除。
    let rowBuckets: [UInt8]

    init?(_ image: CGImage, targetWidth: Int? = nil, targetHeight: Int? = nil) {
        let outWidth = targetWidth ?? image.width
        let outHeight = targetHeight ?? image.height
        guard outWidth >= 8, outHeight >= 16 else { return nil }
        let sampleWidth = min(256, outWidth)
        var buffer = [UInt8](repeating: 0, count: sampleWidth * outHeight)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let rendered = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: sampleWidth,
                      height: outHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: sampleWidth,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            // 垂直 1:1 无损对齐，水平采用高速双线性插值降低 Retina 宽屏每帧 CPU 开销。
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: outHeight))
            return true
        }
        guard rendered else { return nil }

        // 左右留边，右侧避开 macOS 叠加滚动条（约占宽度的 5%～7%，限定在采样列 6～28 列）。
        let leftMargin = min(max(2, sampleWidth / 40), 10)
        let rightMargin = min(max(6, sampleWidth / 16), 28)
        let startCol: Int
        let endCol: Int
        if sampleWidth - leftMargin - rightMargin >= max(8, sampleWidth * 6 / 10) {
            startCol = leftMargin
            endCol = sampleWidth - rightMargin
        } else {
            startCol = 0
            endCol = sampleWidth
        }

        let activeSpan = max(1, endCol - startCol)
        let gradSpan = max(1, activeSpan - 1)
        var texture = [Double](repeating: 0, count: outHeight)
        var buckets = [UInt8](repeating: 0, count: outHeight * Self.bucketCount)

        for row in 0..<outHeight {
            let offset = row * sampleWidth
            var grad = 0
            if activeSpan > 1 {
                for col in startCol..<(endCol - 1) {
                    grad += abs(Int(buffer[offset + col + 1]) - Int(buffer[offset + col]))
                }
            }

            let rowBucketOffset = row * Self.bucketCount
            var minBucket = 255
            var maxBucket = 0
            var top1Grad = 0.0
            var top2Grad = 0.0

            for b in 0..<Self.bucketCount {
                let bStart = startCol + (b * activeSpan) / Self.bucketCount
                let bEnd = startCol + ((b + 1) * activeSpan) / Self.bucketCount
                if bEnd > bStart {
                    var sum = 0
                    var localGrad = 0
                    for col in bStart..<bEnd {
                        let v = Int(buffer[offset + col])
                        sum += v
                        if col + 1 < bEnd {
                            localGrad += abs(Int(buffer[offset + col + 1]) - v)
                        }
                    }
                    let count = bEnd - bStart
                    let avg = sum / count
                    buckets[rowBucketOffset + b] = UInt8(avg)
                    if avg < minBucket { minBucket = avg }
                    if avg > maxBucket { maxBucket = avg }

                    if count > 1 {
                        let bGradMean = Double(localGrad) / Double(count - 1)
                        if bGradMean > top1Grad {
                            top2Grad = top1Grad
                            top1Grad = bGradMean
                        } else if bGradMean > top2Grad {
                            top2Grad = bGradMean
                        }
                    }
                }
            }

            // 结合整行梯度与局部最活跃双分块梯度，防止宽屏稀疏短文本被右侧大片留白稀释。
            let gradMean = Double(grad) / Double(gradSpan)
            let topBucketGrad = (top1Grad + top2Grad) * 0.5
            let bucketRange = Double(maxBucket - minBucket)
            texture[row] = max(gradMean, topBucketGrad * 0.65) + bucketRange * 0.10
        }

        self.width = sampleWidth
        self.height = outHeight
        self.bytes = buffer
        self.activeColumns = startCol..<endCol
        self.rowTexture = texture
        self.rowBuckets = buckets
    }

    /// 统计指定行区间内的有纹理行数，用于统一判定动态区与重叠区是否包含实质内容。
    func texturedRowCount(in rows: Range<Int>, threshold: Double = 1.8) -> Int {
        guard !rows.isEmpty else { return 0 }
        var count = 0
        for row in rows where rowTexture[row] >= threshold {
            count += 1
        }
        return count
    }

    /// 计算两帧指定行在选定水平分桶上的灰度签名差值均值（自动忽略静止侧边栏分桶）。
    func bucketMAD(at rowA: Int, other: LumaPlane, at rowB: Int, buckets: [Int]) -> Double {
        guard !buckets.isEmpty else { return 0 }
        let baseA = rowA * Self.bucketCount
        let baseB = rowB * Self.bucketCount
        var sum = 0
        for b in buckets {
            sum += abs(Int(rowBuckets[baseA + b]) - Int(other.rowBuckets[baseB + b]))
        }
        return Double(sum) / Double(buckets.count)
    }

    /// 计算选定活跃分桶内的行纹理强度；全分桶时直接复用预计算值，剔除侧边栏后仅评估滚动正文的水平起伏与垂直边缘变化。
    func effectiveRowTexture(at row: Int, buckets: [Int]) -> Double {
        if buckets.count == Self.bucketCount {
            return rowTexture[row]
        }
        guard !buckets.isEmpty else { return 0 }
        let base = row * Self.bucketCount
        var minB = 255
        var maxB = 0
        var hDiff = 0
        for (idx, b) in buckets.enumerated() {
            let v = Int(rowBuckets[base + b])
            if v < minB { minB = v }
            if v > maxB { maxB = v }
            if idx > 0 {
                let prevV = Int(rowBuckets[base + buckets[idx - 1]])
                hDiff += abs(v - prevV)
            }
        }
        var vDiff = 0
        if row > 0 {
            let prevRowBase = (row - 1) * Self.bucketCount
            for b in buckets {
                vDiff += abs(Int(rowBuckets[base + b]) - Int(rowBuckets[prevRowBase + b]))
            }
        }
        let hMean = buckets.count > 1 ? Double(hDiff) / Double(buckets.count - 1) : 0
        let vMean = Double(vDiff) / Double(buckets.count)
        return max(hMean * 0.45, vMean * 0.65) + Double(maxB - minB) * 0.12
    }

    /// 按选定的水平滚动列集合计算两帧指定行的平均绝对差。
    func rowMAD(at rowA: Int, other: LumaPlane, at rowB: Int, columns: [Int]) -> Double {
        guard !columns.isEmpty else { return 0 }
        let baseA = rowA * width
        let baseB = rowB * other.width
        var sum = 0
        for col in columns {
            sum += abs(Int(bytes[baseA + col]) - Int(other.bytes[baseB + col]))
        }
        return Double(sum) / Double(columns.count)
    }

    /// 根据两帧在动态行区间内各分桶的变化强度，剔除左右固定侧边栏与静止边框分桶，返回真正发生滚动的分桶索引与采样列集合。
    func detectScrollingColumns(comparedTo other: LumaPlane, rows: Range<Int>, maxSampleCols: Int = 120) -> (buckets: [Int], columns: [Int]) {
        let allBuckets = Array(0..<Self.bucketCount)
        let activeSpan = max(1, activeColumns.count)
        guard rows.count >= 16, width == other.width else {
            let stride = max(1, activeSpan / maxSampleCols)
            let cols = Array(Swift.stride(from: activeColumns.lowerBound, to: activeColumns.upperBound, by: stride))
            return (allBuckets, cols)
        }

        let rowStep = max(1, rows.count / 96)
        var bucketDiffs = [Double](repeating: 0, count: Self.bucketCount)
        var sampledRows = 0
        var r = rows.lowerBound
        while r < rows.upperBound {
            let baseA = r * Self.bucketCount
            let baseB = r * Self.bucketCount
            for b in 0..<Self.bucketCount {
                bucketDiffs[b] += Double(abs(Int(rowBuckets[baseA + b]) - Int(other.rowBuckets[baseB + b])))
            }
            sampledRows += 1
            r += rowStep
        }
        if sampledRows > 0 {
            for b in 0..<Self.bucketCount {
                bucketDiffs[b] /= Double(sampledRows)
            }
        }

        let peakDiff = bucketDiffs.max() ?? 0
        var movingBuckets: [Int] = []
        if peakDiff >= 3.2 {
            // 仅剔除从左右边缘向内连续静止的侧边栏/边框分桶，保留正文中间的空白分桶以免误裁稀疏排版。
            let staticCutoff = min(1.35, peakDiff * 0.22)
            var left = 0
            while left < Self.bucketCount && bucketDiffs[left] <= staticCutoff {
                left += 1
            }
            var right = Self.bucketCount - 1
            while right >= left && bucketDiffs[right] <= staticCutoff {
                right -= 1
            }
            if right - left + 1 >= 3 {
                movingBuckets = Array(left...right)
            }
        }
        let chosenBuckets = movingBuckets.isEmpty ? allBuckets : movingBuckets

        let firstBucket = chosenBuckets.first ?? 0
        let lastBucket = chosenBuckets.last ?? (Self.bucketCount - 1)
        let colStart = activeColumns.lowerBound + (firstBucket * activeSpan) / Self.bucketCount
        let colEnd = max(colStart + 1, activeColumns.lowerBound + ((lastBucket + 1) * activeSpan) / Self.bucketCount)
        let span = max(1, colEnd - colStart)
        let colStride = max(1, span / maxSampleCols)
        var cols: [Int] = []
        cols.reserveCapacity(span / colStride + 2)
        var c = colStart
        while c < colEnd {
            cols.append(c)
            c += colStride
        }
        return (chosenBuckets, cols)
    }

    /// 计算与另一帧在指定行上的有效列平均绝对差。
    func rowMAD(at rowA: Int, other: LumaPlane, at rowB: Int, colStride: Int = 1) -> Double {
        let start = activeColumns.lowerBound
        let end = activeColumns.upperBound
        guard start < end else { return 0 }
        let baseA = rowA * width
        let baseB = rowB * other.width
        var sum = 0
        var count = 0
        var col = start
        while col < end {
            sum += abs(Int(bytes[baseA + col]) - Int(other.bytes[baseB + col]))
            count += 1
            col += colStride
        }
        return count > 0 ? Double(sum) / Double(count) : 0
    }

    /// 计算某行区间内与另一帧的平均绝对差均值，用于校验吸顶/吸底栏是否保持静止。
    func meanMAD(in rows: Range<Int>, other: LumaPlane, colStride: Int = 2) -> Double {
        guard !rows.isEmpty else { return 0 }
        var sum = 0.0
        for row in rows {
            sum += rowMAD(at: row, other: other, at: row, colStride: colStride)
        }
        return sum / Double(rows.count)
    }

    /// 判断一段行区域是否包含真实结构化内容（区分固定导航栏与大片纯色背景）。
    func hasStructure(in rows: Range<Int>) -> Bool {
        guard !rows.isEmpty else { return false }
        var maxTex = 0.0
        var minVal = 255
        var maxVal = 0
        let colStep = max(1, activeColumns.count / 32)
        for row in rows {
            if rowTexture[row] > maxTex { maxTex = rowTexture[row] }
            let offset = row * width
            var col = activeColumns.lowerBound
            while col < activeColumns.upperBound {
                let v = Int(bytes[offset + col])
                if v < minVal { minVal = v }
                if v > maxVal { maxVal = v }
                col += colStep
            }
        }
        return maxTex >= 2.2 || (maxVal - minVal) >= 18
    }
}

/// 纵向滚动长截图拼接核心：所有留存切片均脱离底层 IOSurface，支持 1D/2D 双向精配、吸顶/吸底去重与锚点自愈。
final class ScrollStitcher {
    private struct Strip {
        let image: CGImage
        let height: Int
    }

    private struct MatchCandidate {
        let shift: Int
        let overlapHeight: Int
        let mad: Double
        let weightedMAD: Double
        let trimmedMAD: Double
        let matchedRowRatio: Double
        let texturedMatchRatio: Double
        let texturedRows: Int
        let ncc: Double
        let hasTexture: Bool
    }

    private struct AnchorFrame {
        let luma: LumaPlane
        let offset: Int
    }

    private struct CoarseEntry {
        let shift: Int
        let overlap: Int
        let texturedHits: Int
        let score: Double
    }

    let maxHeight: Int
    private(set) var pixelWidth = 0
    private(set) var frameHeight = 0
    private(set) var appendedFrames = 0
    private(set) var lastExpandDirection: ScrollExpandDirection = .down

    private var firstFrame: CGImage?
    private var firstLuma: LumaPlane?
    private var firstFrameIsPlaceholder = false

    private var headerStrip: Strip?
    private var initialBody: Strip?
    private var topStrips: [Strip] = []
    private var bottomStrips: [Strip] = []
    private var footerStrip: Strip?
    private var lockedHeaderHeight: Int?
    private var activeFooterHeight = 0

    /// 动态区域逻辑坐标范围：[minOffset, maxOffset]；首帧动态区起始于 0。
    private var minOffset = 0
    private var maxOffset = 0
    private var lastMatchedShift = 0
    private var currentAnchor: AnchorFrame?
    private var topAnchor: AnchorFrame?
    private var bottomAnchor: AnchorFrame?

    var totalHeight: Int {
        guard let firstFrame else { return 0 }
        guard let initialBody else { return firstFrame.height }
        let topAdded = topStrips.reduce(0) { $0 + $1.height }
        let bottomAdded = bottomStrips.reduce(0) { $0 + $1.height }
        return (headerStrip?.height ?? 0) + topAdded + initialBody.height + bottomAdded + (footerStrip?.height ?? 0)
    }

    var hasImage: Bool { firstFrame != nil }

    init(maxHeight: Int = 24_000) {
        self.maxHeight = max(100, maxHeight)
    }

    /// 用预热阶段的选区静态截图初始化，允许随后到达的 SCStream 首帧无缝替换基准尺寸与色彩空间。
    @discardableResult
    func setPlaceholderInitialFrame(_ frame: CGImage) -> ScrollStitchResult {
        guard let luma = LumaPlane(frame), let detached = Self.detachFull(frame) else { return .mismatch }
        resetState(with: detached, luma: luma, isPlaceholder: true)
        return .initial(width: detached.width, height: detached.height)
    }

    /// 当尚未发生任何拼接时，采用 SCStream 的真实首帧作为独立拷贝基准帧，根绝 1px 失配与 IOSurface 滞留。
    @discardableResult
    func adoptStreamBaseFrame(_ frame: CGImage) -> ScrollStitchResult? {
        guard appendedFrames == 0, initialBody == nil else { return nil }
        guard let luma = LumaPlane(frame), let detached = Self.detachFull(frame) else { return nil }
        resetState(with: detached, luma: luma, isPlaceholder: false)
        return .initial(width: detached.width, height: detached.height)
    }

    /// 输入新的一帧图像并尝试双向增量拼接。
    @discardableResult
    func append(_ frame: CGImage) -> ScrollStitchResult {
        if firstFrame == nil {
            guard let luma = LumaPlane(frame), let detached = Self.detachFull(frame) else { return .mismatch }
            resetState(with: detached, luma: luma, isPlaceholder: false)
            return .initial(width: detached.width, height: detached.height)
        }

        // 若尚未开始拼接且输入帧尺寸与占位首帧不同，直接自适应替换为当前帧作为基准。
        if appendedFrames == 0 && initialBody == nil && (frame.width != pixelWidth || frame.height != frameHeight) {
            if firstFrameIsPlaceholder || (abs(frame.width - pixelWidth) <= 8 && abs(frame.height - frameHeight) <= 8) {
                guard let luma = LumaPlane(frame), let detached = Self.detachFull(frame) else { return .mismatch }
                resetState(with: detached, luma: luma, isPlaceholder: false)
                return .initial(width: detached.width, height: detached.height)
            }
            return .mismatch
        }

        if totalHeight >= maxHeight {
            return .reachedLimit(totalHeight: totalHeight)
        }

        // 已开始拼接后若偶发尺寸微偏，重绘归一化到基准尺寸再做匹配与切条。
        let workingFrame: CGImage
        if frame.width == pixelWidth && frame.height == frameHeight {
            workingFrame = frame
        } else if abs(frame.width - pixelWidth) <= 8 && abs(frame.height - frameHeight) <= 8,
                  let resized = Self.normalize(frame, width: pixelWidth, height: frameHeight) {
            workingFrame = resized
        } else {
            return .mismatch
        }

        guard let currLuma = LumaPlane(workingFrame),
              let firstLuma,
              let currentAnchor else {
            return .mismatch
        }

        // 先识别发生滚动变化的活跃水平列（自动排除左右静止侧边栏），再做静止帧判定与吸顶/吸底栏识别。
        let (_, scrollingCols) = currentAnchor.luma.detectScrollingColumns(comparedTo: currLuma, rows: 0..<frameHeight, maxSampleCols: 96)
        var anchorRowDiffs = [Double](repeating: 0, count: frameHeight)
        var diffSum = 0.0
        var changedRows = 0
        let colStride = max(1, currLuma.activeColumns.count / 96)
        for row in 0..<frameHeight {
            let diff = currentAnchor.luma.rowMAD(at: row, other: currLuma, at: row, columns: scrollingCols)
            anchorRowDiffs[row] = diff
            diffSum += diff
            if diff > 2.5 { changedRows += 1 }
        }
        let averageDiff = diffSum / Double(frameHeight)
        if averageDiff < 0.9 && Double(changedRows) / Double(frameHeight) < 0.015 {
            return .unchanged
        }

        // 如果顶部尚未前置拼接且此前锁定的顶栏实际上发生了显著变化，说明它并非固定顶栏，解除锁定。
        if let locked = lockedHeaderHeight, locked > 0, topStrips.isEmpty {
            let headerDrift = firstLuma.meanMAD(in: 0..<locked, other: currLuma, colStride: colStride)
            if headerDrift > 8.5 {
                unlockHeaderIntoInitialBody()
            }
        }
        // 如果底部尚未追加拼接且此前锁定的底栏实际上发生了滚动变化，同样动态解除底栏锁定。
        if activeFooterHeight > 0, bottomStrips.isEmpty {
            let footerRange = max(0, frameHeight - activeFooterHeight)..<frameHeight
            let footerDrift = firstLuma.meanMAD(in: footerRange, other: currLuma, colStride: colStride)
            if footerDrift > 8.5 {
                unlockFooterIntoInitialBody()
            }
        }

        let (_, firstScrollingCols) = firstLuma.detectScrollingColumns(comparedTo: currLuma, rows: 0..<frameHeight, maxSampleCols: 96)
        var firstRowDiffs = [Double](repeating: 0, count: frameHeight)
        for row in 0..<frameHeight {
            firstRowDiffs[row] = firstLuma.rowMAD(at: row, other: currLuma, at: row, columns: firstScrollingCols)
        }

        let (dynTop, dynBottom) = resolveDynamicBand(
            firstRowDiffs: firstRowDiffs,
            anchorRowDiffs: anchorRowDiffs,
            firstLuma: firstLuma
        )
        let dynHeight = dynBottom - dynTop
        guard dynHeight >= 24 else { return .mismatch }

        // 优先匹配当前锚点；失败时依次回退至底部与顶部边界锚点以实现自动衔接自愈。
        var candidatesToTry: [AnchorFrame] = [currentAnchor]
        if let bottomAnchor, bottomAnchor.offset != currentAnchor.offset {
            candidatesToTry.append(bottomAnchor)
        }
        if let topAnchor, topAnchor.offset != currentAnchor.offset && topAnchor.offset != bottomAnchor?.offset {
            candidatesToTry.append(topAnchor)
        }

        let maxShift = max(1, min(dynHeight - 16, Int(Double(dynHeight) * 0.86)))
        let currHasTexture = currLuma.texturedRowCount(in: dynTop..<dynBottom) >= 4
        for anchor in candidatesToTry {
            let dynHasTexture = anchor.luma.texturedRowCount(in: dynTop..<dynBottom) >= 4 && currHasTexture
            if let match = findBestBidirectionalShift(
                prev: anchor.luma,
                curr: currLuma,
                dynTop: dynTop,
                dynBottom: dynBottom,
                maxShift: maxShift,
                dynHasTexture: dynHasTexture
            ), isAcceptable(match, overlapHeight: match.overlapHeight, dynHasTexture: dynHasTexture) {
                return applyMatch(
                    frame: workingFrame,
                    luma: currLuma,
                    anchorOffset: anchor.offset,
                    match: match,
                    dynTop: dynTop,
                    dynBottom: dynBottom
                )
            }
        }

        return .mismatch
    }

    /// 一次性合成最终无损高清长图（按固定顶栏 -> 向上历史条带 -> 首帧动态区 -> 向下新条带 -> 固定底栏顺序）。
    func renderFinalImage() -> CGImage? {
        guard let firstFrame else { return nil }
        guard let initialBody else { return firstFrame }
        let finalHeight = totalHeight
        guard pixelWidth > 0, finalHeight > 0 else { return nil }
        let context = Self.makeContext(width: pixelWidth, height: finalHeight, reference: firstFrame)
        guard let context else { return nil }
        context.interpolationQuality = .none

        var topOffset = 0
        func drawStrip(_ strip: Strip) {
            guard strip.height > 0 else { return }
            let drawRect = CGRect(
                x: 0,
                y: finalHeight - topOffset - strip.height,
                width: pixelWidth,
                height: strip.height
            )
            context.draw(strip.image, in: drawRect)
            topOffset += strip.height
        }

        if let headerStrip { drawStrip(headerStrip) }
        for strip in topStrips.reversed() { drawStrip(strip) }
        drawStrip(initialBody)
        for strip in bottomStrips { drawStrip(strip) }
        if let footerStrip { drawStrip(footerStrip) }
        return context.makeImage()
    }

    /// 生成悬浮预览卡片缩略图：中等高度时完整展示全图拉长过程，超长时聚焦最新拼接方向边缘。
    func makePreviewImage(maxWidth: Int = 180, maxHeight: Int = 480) -> CGImage? {
        guard let firstFrame else { return nil }
        let currentHeight = totalHeight
        guard pixelWidth > 0, currentHeight > 0, maxWidth > 0, maxHeight > 0 else { return nil }

        let targetWidth = min(maxWidth, pixelWidth)
        let scale = Double(targetWidth) / Double(pixelWidth)
        let scaledFullHeight = max(1, Int((Double(currentHeight) * scale).rounded()))
        let targetHeight = min(maxHeight, scaledFullHeight)

        let visibleSourceHeight = min(Double(currentHeight), Double(targetHeight) / scale)
        let sourceTopStart: Double
        if scaledFullHeight <= maxHeight {
            sourceTopStart = 0
        } else if lastExpandDirection == .up {
            sourceTopStart = 0
        } else {
            sourceTopStart = Double(currentHeight) - visibleSourceHeight
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        context.interpolationQuality = .medium

        var strips: [Strip] = []
        if let initialBody {
            if let headerStrip { strips.append(headerStrip) }
            strips.append(contentsOf: topStrips.reversed())
            strips.append(initialBody)
            strips.append(contentsOf: bottomStrips)
            if let footerStrip { strips.append(footerStrip) }
        } else {
            strips.append(Strip(image: firstFrame, height: firstFrame.height))
        }

        var cursorY = 0.0
        for strip in strips {
            let stripStart = cursorY
            let stripEnd = cursorY + Double(strip.height)
            cursorY = stripEnd
            if stripEnd <= sourceTopStart { continue }
            if stripStart >= sourceTopStart + visibleSourceHeight { break }
            let drawTop = (stripStart - sourceTopStart) * scale
            let drawHeight = Double(strip.height) * scale
            let drawRect = CGRect(
                x: 0,
                y: Double(targetHeight) - drawTop - drawHeight,
                width: Double(targetWidth),
                height: drawHeight
            )
            context.draw(strip.image, in: drawRect)
        }
        return context.makeImage()
    }

    // MARK: - 像素拷贝隔离与状态维护

    private static func makeContext(width: Int, height: Int, reference: CGImage) -> CGContext? {
        guard width >= 1, height >= 1 else { return nil }
        let fallbackSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let preferredSpace = (reference.colorSpace?.model == .rgb) ? (reference.colorSpace ?? fallbackSpace) : fallbackSpace
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: preferredSpace,
            bitmapInfo: bitmapInfo
        ) ?? CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: fallbackSpace,
            bitmapInfo: bitmapInfo
        )
    }

    /// 裁剪并立即重绘到独立内存位图，彻底斩断对底层 CVPixelBuffer / IOSurface 的引用链。
    private static func detachCrop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clipped = rect.integral.intersection(bounds)
        guard clipped.width >= 1, clipped.height >= 1,
              let sub = image.cropping(to: clipped),
              let context = makeContext(width: sub.width, height: sub.height, reference: image) else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(sub, in: CGRect(x: 0, y: 0, width: sub.width, height: sub.height))
        return context.makeImage()
    }

    private static func detachFull(_ image: CGImage) -> CGImage? {
        detachCrop(image, to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    private func resetState(with detachedFrame: CGImage, luma: LumaPlane, isPlaceholder: Bool) {
        firstFrame = detachedFrame
        firstLuma = luma
        firstFrameIsPlaceholder = isPlaceholder
        pixelWidth = detachedFrame.width
        frameHeight = detachedFrame.height
        appendedFrames = 0
        lastExpandDirection = .down

        headerStrip = nil
        initialBody = nil
        topStrips.removeAll()
        bottomStrips.removeAll()
        footerStrip = nil
        lockedHeaderHeight = nil
        activeFooterHeight = 0

        minOffset = 0
        maxOffset = 0
        lastMatchedShift = 0
        let baseAnchor = AnchorFrame(luma: luma, offset: 0)
        currentAnchor = baseAnchor
        topAnchor = baseAnchor
        bottomAnchor = baseAnchor
    }

    private func unlockHeaderIntoInitialBody() {
        guard let firstFrame, topStrips.isEmpty else { return }
        lockedHeaderHeight = 0
        headerStrip = nil
        let bodyHeight = max(1, frameHeight - activeFooterHeight)
        if let bodyImage = Self.detachCrop(firstFrame, to: CGRect(x: 0, y: 0, width: pixelWidth, height: bodyHeight)) {
            initialBody = Strip(image: bodyImage, height: bodyHeight)
        }
    }

    private func unlockFooterIntoInitialBody() {
        guard let firstFrame, bottomStrips.isEmpty else { return }
        activeFooterHeight = 0
        footerStrip = nil
        let topY = lockedHeaderHeight ?? 0
        let bodyHeight = max(1, frameHeight - topY)
        if let bodyImage = Self.detachCrop(firstFrame, to: CGRect(x: 0, y: topY, width: pixelWidth, height: bodyHeight)) {
            initialBody = Strip(image: bodyImage, height: bodyHeight)
        }
    }

    private static func normalize(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = makeContext(width: width, height: height, reference: image) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// 结合首帧与当前锚点的双重静止校验识别吸顶/吸底固定栏（最高支持 45% 占比以兼容微信聊天底部大输入框），并将边缘回缩至真实结构分界处。
    private func resolveDynamicBand(
        firstRowDiffs: [Double],
        anchorRowDiffs: [Double],
        firstLuma: LumaPlane
    ) -> (Int, Int) {
        let maxStaticRatio = 0.45
        let minDynamicHeight = max(24, Int(Double(frameHeight) * 0.25))
        if let locked = lockedHeaderHeight {
            let effectiveTop = min(locked, Int(Double(frameHeight) * maxStaticRatio))
            let effectiveBottom = frameHeight - activeFooterHeight
            if effectiveBottom - effectiveTop >= minDynamicHeight {
                return (effectiveTop, effectiveBottom)
            }
            return (0, frameHeight)
        }

        let staticLimit = Int(Double(frameHeight) * maxStaticRatio)
        let staticThreshold = 2.8

        var topStatic = 0
        while topStatic < staticLimit &&
                firstRowDiffs[topStatic] <= staticThreshold &&
                anchorRowDiffs[topStatic] <= staticThreshold {
            topStatic += 1
        }
        // 回缩尾部与紧邻动态首行颜色一致的纯背景行，防止将页面留白误算作固定顶栏。
        if topStatic > 0 && topStatic < frameHeight {
            while topStatic > 0 &&
                    firstLuma.rowTexture[topStatic - 1] < 0.6 &&
                    firstLuma.rowMAD(at: topStatic - 1, other: firstLuma, at: topStatic, colStride: 2) <= 1.5 {
                topStatic -= 1
            }
        }
        if topStatic < 8 || !firstLuma.hasStructure(in: 0..<topStatic) {
            topStatic = 0
        }

        var bottomStatic = 0
        while bottomStatic < staticLimit &&
                firstRowDiffs[frameHeight - 1 - bottomStatic] <= staticThreshold &&
                anchorRowDiffs[frameHeight - 1 - bottomStatic] <= staticThreshold {
            bottomStatic += 1
        }
        if bottomStatic > 0 && bottomStatic < frameHeight {
            while bottomStatic > 0 &&
                    firstLuma.rowTexture[frameHeight - bottomStatic] < 0.6 &&
                    firstLuma.rowMAD(at: frameHeight - bottomStatic, other: firstLuma, at: frameHeight - bottomStatic - 1, colStride: 2) <= 1.5 {
                bottomStatic -= 1
            }
        }
        if bottomStatic < 8 || !firstLuma.hasStructure(in: (frameHeight - bottomStatic)..<frameHeight) {
            bottomStatic = 0
        }

        let effectiveBottom = frameHeight - bottomStatic
        if effectiveBottom - topStatic < minDynamicHeight {
            return (0, frameHeight)
        }
        return (topStatic, effectiveBottom)
    }

    // MARK: - 1D 两级双向搜索与 2D 纹理加权精配

    private func evaluateCoarse(
        prev: LumaPlane,
        curr: LumaPlane,
        dynTop: Int,
        dynBottom: Int,
        shift: Int,
        buckets: [Int],
        dynHasTexture: Bool
    ) -> CoarseEntry? {
        let dynHeight = dynBottom - dynTop
        let overlap = dynHeight - abs(shift)
        guard overlap >= 16 else { return nil }
        let prevStart = shift >= 0 ? dynTop + shift : dynTop
        let currStart = shift >= 0 ? dynTop : dynTop - shift
        // 纵向采样步长限制在 1～3px，确保 Retina 大选区也不会漏掉稀疏细文字行。
        let rowStep = max(1, min(3, overlap / 180))

        var weightedSum = 0.0
        var weightTotal = 0.0
        var texturedHits = 0
        var offset = 0
        while offset < overlap {
            let rA = prevStart + offset
            let rB = currStart + offset
            let tex = max(prev.effectiveRowTexture(at: rA, buckets: buckets),
                          curr.effectiveRowTexture(at: rB, buckets: buckets))
            if tex >= 1.8 { texturedHits += 1 }
            let weight = 1.0 + min(5.0, tex * 0.35)
            // 对单行粗配差值施加 Huber 软上限，防止局部鼠标悬停高亮条把真实对齐位移挤出精配候选池。
            let rowBucketDiff = min(22.0, prev.bucketMAD(at: rA, other: curr, at: rB, buckets: buckets))
            weightedSum += rowBucketDiff * weight
            weightTotal += weight
            offset += rowStep
        }
        guard weightTotal > 0 else { return nil }
        if dynHasTexture && texturedHits < 2 { return nil }
        return CoarseEntry(shift: shift, overlap: overlap, texturedHits: texturedHits, score: weightedSum / weightTotal)
    }

    private func findBestBidirectionalShift(
        prev: LumaPlane,
        curr: LumaPlane,
        dynTop: Int,
        dynBottom: Int,
        maxShift: Int,
        dynHasTexture: Bool
    ) -> MatchCandidate? {
        guard maxShift >= 1 else { return nil }
        let minShift = -maxShift
        let (activeBuckets, sampleColumns) = prev.detectScrollingColumns(comparedTo: curr, rows: dynTop..<dynBottom)

        func sortCoarse(_ entries: inout [CoarseEntry]) {
            entries.sort { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.25 { return lhs.score < rhs.score }
                if lhs.texturedHits != rhs.texturedHits { return lhs.texturedHits > rhs.texturedHits }
                return lhs.overlap > rhs.overlap
            }
        }

        var coarse: [CoarseEntry] = []
        // 优先在连续滚动预测邻域内做快速扫描，命中高置信度匹配时免除全画幅遍历，将高分屏单帧耗时压至数毫秒。
        if maxShift > 280 {
            let center = max(minShift, min(maxShift, lastMatchedShift))
            let fastLow = max(minShift, min(-180, center - 160))
            let fastHigh = min(maxShift, max(180, center + 160))
            var fastPass: [CoarseEntry] = []
            var fs = fastLow
            while fs <= fastHigh {
                if let entry = evaluateCoarse(prev: prev, curr: curr, dynTop: dynTop, dynBottom: dynBottom,
                                              shift: fs, buckets: activeBuckets, dynHasTexture: dynHasTexture) {
                    fastPass.append(entry)
                }
                fs += 2
            }
            sortCoarse(&fastPass)
            if let topFast = fastPass.first, topFast.score <= 3.6 {
                var fastRefined = Set<Int>()
                for entry in fastPass.prefix(8) {
                    for delta in -2...2 {
                        let c = entry.shift + delta
                        if c >= minShift && c <= maxShift { fastRefined.insert(c) }
                    }
                }
                for candidate in fastRefined {
                    if let entry = evaluateCoarse(prev: prev, curr: curr, dynTop: dynTop, dynBottom: dynBottom,
                                                  shift: candidate, buckets: activeBuckets, dynHasTexture: dynHasTexture) {
                        coarse.append(entry)
                    }
                }
            }
        }

        if coarse.isEmpty {
            if maxShift > 320 {
                var passOne: [CoarseEntry] = []
                passOne.reserveCapacity((maxShift * 2) / 3 + 4)
                var s = minShift
                while s <= maxShift {
                    if let entry = evaluateCoarse(prev: prev, curr: curr, dynTop: dynTop, dynBottom: dynBottom,
                                                  shift: s, buckets: activeBuckets, dynHasTexture: dynHasTexture) {
                        passOne.append(entry)
                    }
                    s += 3
                }
                sortCoarse(&passOne)
                var refinedShifts = Set<Int>()
                for entry in passOne.prefix(12) {
                    for delta in -3...3 {
                        let candidate = entry.shift + delta
                        if candidate >= minShift && candidate <= maxShift {
                            refinedShifts.insert(candidate)
                        }
                    }
                }
                coarse.reserveCapacity(refinedShifts.count)
                for candidate in refinedShifts {
                    if let entry = evaluateCoarse(prev: prev, curr: curr, dynTop: dynTop, dynBottom: dynBottom,
                                                  shift: candidate, buckets: activeBuckets, dynHasTexture: dynHasTexture) {
                        coarse.append(entry)
                    }
                }
            } else {
                coarse.reserveCapacity(maxShift * 2 + 1)
                for s in minShift...maxShift {
                    if let entry = evaluateCoarse(prev: prev, curr: curr, dynTop: dynTop, dynBottom: dynBottom,
                                                  shift: s, buckets: activeBuckets, dynHasTexture: dynHasTexture) {
                        coarse.append(entry)
                    }
                }
            }
        }

        guard !coarse.isEmpty else { return nil }
        sortCoarse(&coarse)

        var fineShifts = Set<Int>()
        for entry in coarse.prefix(8) {
            for delta in -1...1 {
                let s = entry.shift + delta
                if s >= minShift && s <= maxShift {
                    fineShifts.insert(s)
                }
            }
        }

        var best: MatchCandidate?
        for shift in fineShifts.sorted() {
            let candidate = evaluateOverlap(
                prev: prev,
                curr: curr,
                dynTop: dynTop,
                dynBottom: dynBottom,
                shift: shift,
                buckets: activeBuckets,
                columns: sampleColumns
            )
            if let currentBest = best {
                if isBetter(candidate, than: currentBest) {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }

    private func evaluateOverlap(
        prev: LumaPlane,
        curr: LumaPlane,
        dynTop: Int,
        dynBottom: Int,
        shift: Int,
        buckets: [Int],
        columns: [Int]
    ) -> MatchCandidate {
        let overlapHeight = (dynBottom - dynTop) - abs(shift)
        guard overlapHeight >= 16, !columns.isEmpty else {
            return MatchCandidate(
                shift: shift,
                overlapHeight: overlapHeight,
                mad: 255,
                weightedMAD: 255,
                trimmedMAD: 255,
                matchedRowRatio: 0,
                texturedMatchRatio: 0,
                texturedRows: 0,
                ncc: -1,
                hasTexture: false
            )
        }
        let prevStart = shift >= 0 ? dynTop + shift : dynTop
        let currStart = shift >= 0 ? dynTop : dynTop - shift

        let rowStep = max(1, min(3, overlapHeight / 200))
        let rowCount = columns.count

        var totalAbsDiff = 0.0
        var totalSamples = 0
        var weightedDiffSum = 0.0
        var weightTotal = 0.0
        var matchedRows = 0
        var evaluatedRows = 0
        var texturedRows = 0
        var matchedTexturedRows = 0
        var rowEntries: [(mean: Double, weight: Double)] = []
        rowEntries.reserveCapacity(overlapHeight / rowStep + 2)

        var sumA = 0.0
        var sumB = 0.0
        var sumAA = 0.0
        var sumBB = 0.0
        var sumAB = 0.0

        var offset = 0
        while offset < overlapHeight {
            let rA = prevStart + offset
            let rB = currStart + offset
            let baseA = rA * prev.width
            let baseB = rB * curr.width
            var rowDiff = 0
            for col in columns {
                let a = Double(prev.bytes[baseA + col])
                let b = Double(curr.bytes[baseB + col])
                rowDiff += abs(Int(a) - Int(b))
                sumA += a
                sumB += b
                sumAA += a * a
                sumBB += b * b
                sumAB += a * b
            }
            let rowMean = Double(rowDiff) / Double(rowCount)
            if rowMean <= 9.5 { matchedRows += 1 }
            let tex = max(prev.effectiveRowTexture(at: rA, buckets: buckets),
                          curr.effectiveRowTexture(at: rB, buckets: buckets))
            if tex >= 1.8 {
                texturedRows += 1
                if rowMean <= 10.5 { matchedTexturedRows += 1 }
            }
            let weight = 1.0 + min(5.0, tex * 0.35)
            rowEntries.append((rowMean, weight))
            weightedDiffSum += rowMean * weight
            weightTotal += weight
            totalAbsDiff += Double(rowDiff)
            totalSamples += rowCount
            evaluatedRows += 1
            offset += rowStep
        }

        guard totalSamples > 0, evaluatedRows > 0 else {
            return MatchCandidate(
                shift: shift,
                overlapHeight: overlapHeight,
                mad: 255,
                weightedMAD: 255,
                trimmedMAD: 255,
                matchedRowRatio: 0,
                texturedMatchRatio: 0,
                texturedRows: 0,
                ncc: -1,
                hasTexture: false
            )
        }
        let mad = totalAbsDiff / Double(totalSamples)
        let weightedMAD = weightTotal > 0 ? weightedDiffSum / weightTotal : mad
        let matchedRowRatio = Double(matchedRows) / Double(evaluatedRows)
        let texturedMatchRatio = texturedRows > 0 ? Double(matchedTexturedRows) / Double(texturedRows) : matchedRowRatio

        // 剔除重叠区中误差最大的 20% 异常行后仍按行纹理权重求加权均值，兼顾抗鼠标悬停高亮与文字行亚像素定位精度。
        let trimmedMAD: Double
        if rowEntries.count >= 6 {
            let sortedEntries = rowEntries.sorted { $0.mean < $1.mean }
            let keepCount = max(4, Int(Double(sortedEntries.count) * 0.80))
            var tSum = 0.0
            var tWeight = 0.0
            for item in sortedEntries.prefix(keepCount) {
                tSum += item.mean * item.weight
                tWeight += item.weight
            }
            trimmedMAD = tWeight > 0 ? tSum / tWeight : mad
        } else {
            trimmedMAD = weightedMAD
        }

        let n = Double(totalSamples)
        let varA = max(0, sumAA - (sumA * sumA) / n)
        let varB = max(0, sumBB - (sumB * sumB) / n)
        let hasTexture = texturedRows >= 2
        let ncc: Double
        if varA > 1e-6 && varB > 1e-6 {
            let cov = sumAB - (sumA * sumB) / n
            ncc = cov / sqrt(varA * varB)
        } else {
            ncc = mad <= 2.4 ? 1.0 : 0.0
        }
        return MatchCandidate(
            shift: shift,
            overlapHeight: overlapHeight,
            mad: mad,
            weightedMAD: weightedMAD,
            trimmedMAD: trimmedMAD,
            matchedRowRatio: matchedRowRatio,
            texturedMatchRatio: texturedMatchRatio,
            texturedRows: texturedRows,
            ncc: ncc,
            hasTexture: hasTexture
        )
    }

    private func isBetter(_ lhs: MatchCandidate, than rhs: MatchCandidate) -> Bool {
        if lhs.hasTexture != rhs.hasTexture {
            return lhs.hasTexture
        }
        if abs(lhs.trimmedMAD - rhs.trimmedMAD) > 0.38 {
            return lhs.trimmedMAD < rhs.trimmedMAD
        }
        if abs(lhs.weightedMAD - rhs.weightedMAD) > 0.4 {
            return lhs.weightedMAD < rhs.weightedMAD
        }
        if abs(lhs.mad - rhs.mad) > 0.35 {
            return lhs.mad < rhs.mad
        }
        if abs(lhs.ncc - rhs.ncc) > 0.015 {
            return lhs.ncc > rhs.ncc
        }
        if lhs.texturedRows != rhs.texturedRows {
            return lhs.texturedRows > rhs.texturedRows
        }
        if lhs.overlapHeight != rhs.overlapHeight {
            return lhs.overlapHeight > rhs.overlapHeight
        }
        return lhs.texturedMatchRatio > rhs.texturedMatchRatio
    }

    private func isAcceptable(_ candidate: MatchCandidate, overlapHeight: Int, dynHasTexture: Bool) -> Bool {
        guard overlapHeight >= 16 else { return false }
        if candidate.hasTexture {
            let strictPass = candidate.weightedMAD <= 9.0 &&
                candidate.mad <= 8.8 &&
                candidate.texturedMatchRatio >= 0.72 &&
                candidate.ncc >= 0.72
            if strictPass { return true }
            // 允许存在鼠标悬停单行变色或局部闪烁，但剔除局部高亮后的主体像素及整体相关性必须高度一致，防止无重叠段落误拼。
            return overlapHeight >= 64 &&
                candidate.trimmedMAD <= 3.2 &&
                candidate.mad <= 11.0 &&
                candidate.texturedMatchRatio >= 0.70 &&
                candidate.ncc >= 0.80
        }
        guard !dynHasTexture else { return false }
        return candidate.mad <= 2.3 && candidate.matchedRowRatio >= 0.93
    }

    // MARK: - 双向切条与提交

    private func ensureInitialSlices(dynTop: Int, dynBottom: Int) -> Bool {
        guard initialBody == nil else { return true }
        guard let firstFrame else { return false }
        let footerHeight = frameHeight - dynBottom
        let bodyHeight = max(1, dynBottom - dynTop)

        if dynTop > 0, let headerImage = Self.detachCrop(firstFrame, to: CGRect(x: 0, y: 0, width: pixelWidth, height: dynTop)) {
            headerStrip = Strip(image: headerImage, height: dynTop)
        }
        guard let bodyImage = Self.detachCrop(firstFrame, to: CGRect(x: 0, y: dynTop, width: pixelWidth, height: bodyHeight)) else {
            return false
        }
        initialBody = Strip(image: bodyImage, height: bodyHeight)
        if footerHeight > 0, let footerImage = Self.detachCrop(firstFrame, to: CGRect(x: 0, y: dynBottom, width: pixelWidth, height: footerHeight)) {
            footerStrip = Strip(image: footerImage, height: footerHeight)
        }
        lockedHeaderHeight = dynTop
        activeFooterHeight = footerHeight
        return true
    }

    private func applyMatch(
        frame: CGImage,
        luma: LumaPlane,
        anchorOffset: Int,
        match: MatchCandidate,
        dynTop: Int,
        dynBottom: Int
    ) -> ScrollStitchResult {
        lastMatchedShift = match.shift
        let nextOffset = anchorOffset + match.shift

        // 微小蠕动暂不切条也不推进锚点，攒够 4px 以上再一次性无损拼接，防止产生碎片。
        if nextOffset >= minOffset && nextOffset <= maxOffset {
            if abs(match.shift) < 4 && match.mad < 2.5 {
                return .unchanged
            }
            if nextOffset == currentAnchor?.offset && match.mad < 2.5 {
                return .unchanged
            }
            currentAnchor = AnchorFrame(luma: luma, offset: nextOffset)
            return .scrolledBackward
        }

        if nextOffset > maxOffset {
            let delta = nextOffset - maxOffset
            if delta < 4 {
                return .unchanged
            }
            guard ensureInitialSlices(dynTop: dynTop, dynBottom: dynBottom) else { return .mismatch }
            let effTop = lockedHeaderHeight ?? dynTop
            let effBottom = frameHeight - activeFooterHeight
            let effDynHeight = effBottom - effTop
            guard delta <= effDynHeight - 12 else { return .mismatch }

            let remainingAllowance = maxHeight - totalHeight
            if remainingAllowance <= 0 {
                return .reachedLimit(totalHeight: totalHeight)
            }
            let acceptedDelta = min(delta, remainingAllowance)
            let cropY = effBottom - delta
            guard let stripImage = Self.detachCrop(frame, to: CGRect(x: 0, y: cropY, width: pixelWidth, height: acceptedDelta)) else {
                return .mismatch
            }
            bottomStrips.append(Strip(image: stripImage, height: acceptedDelta))
            if activeFooterHeight > 0,
               let footerImage = Self.detachCrop(frame, to: CGRect(x: 0, y: effBottom, width: pixelWidth, height: activeFooterHeight)) {
                footerStrip = Strip(image: footerImage, height: activeFooterHeight)
            }
            maxOffset += acceptedDelta
            appendedFrames += 1
            lastExpandDirection = .down
            let updatedAnchor = AnchorFrame(luma: luma, offset: maxOffset)
            bottomAnchor = updatedAnchor
            currentAnchor = updatedAnchor
            let newHeight = totalHeight
            return newHeight >= maxHeight ? .reachedLimit(totalHeight: newHeight) : .appended(deltaPixels: acceptedDelta, totalHeight: newHeight)
        }

        // nextOffset < minOffset：向上滚动露出顶部新内容（如微信聊天向上翻看历史记录）。
        let delta = minOffset - nextOffset
        if delta < 4 {
            return .unchanged
        }
        guard ensureInitialSlices(dynTop: dynTop, dynBottom: dynBottom) else { return .mismatch }
        let effTop = lockedHeaderHeight ?? dynTop
        let effBottom = frameHeight - activeFooterHeight
        let effDynHeight = effBottom - effTop
        guard delta <= effDynHeight - 12 else { return .mismatch }

        let remainingAllowance = maxHeight - totalHeight
        if remainingAllowance <= 0 {
            return .reachedLimit(totalHeight: totalHeight)
        }
        let acceptedDelta = min(delta, remainingAllowance)
        // 若受最大高度限制需要截断，保留紧邻已有顶部边界的那一段以确保无缝衔接。
        let cropY = effTop + (delta - acceptedDelta)
        guard let stripImage = Self.detachCrop(frame, to: CGRect(x: 0, y: cropY, width: pixelWidth, height: acceptedDelta)) else {
            return .mismatch
        }
        topStrips.append(Strip(image: stripImage, height: acceptedDelta))
        if effTop > 0, let headerImage = Self.detachCrop(frame, to: CGRect(x: 0, y: 0, width: pixelWidth, height: effTop)) {
            headerStrip = Strip(image: headerImage, height: effTop)
        }
        minOffset -= acceptedDelta
        appendedFrames += 1
        lastExpandDirection = .up
        let updatedAnchor = AnchorFrame(luma: luma, offset: minOffset)
        topAnchor = updatedAnchor
        currentAnchor = updatedAnchor
        let newHeight = totalHeight
        return newHeight >= maxHeight ? .reachedLimit(totalHeight: newHeight) : .appended(deltaPixels: acceptedDelta, totalHeight: newHeight)
    }
}
