import AppKit
import CoreGraphics
import CoreVideo
import VideoToolbox
import XCTest
@testable import Shoubian

final class ScrollCaptureTests: XCTestCase {
    /// 生成带有丰富独特纹理行与色彩块的模拟长文档画布，便于做像素级拼接验收。
    private func makeDocumentCanvas(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        context.setFillColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // 按每 28px 绘制内容卡片和差异化横条，确保纵向任意位置都具备可辨识结构。
        let step = 28
        var index = 0
        var topY = 8
        while topY + 20 < height {
            let r = CGFloat((index * 47 + 31) % 200) / 255.0
            let g = CGFloat((index * 83 + 59) % 200) / 255.0
            let b = CGFloat((index * 113 + 97) % 200) / 255.0
            let cgY = height - topY - 18
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            let barWidth = 60 + (index * 37) % max(40, width - 110)
            context.fill(CGRect(x: 18, y: cgY, width: barWidth, height: 12))

            // 模拟文本行与分隔线。
            context.setFillColor(red: 0.18, green: 0.22, blue: 0.26, alpha: 1)
            let textX = 24 + (index * 19) % 45
            context.fill(CGRect(x: textX, y: cgY - 5, width: width - textX - 36, height: 3))
            topY += step
            index += 1
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// 截取文档窗口帧，并可选叠加固定顶栏、固定底栏与移动中的右侧滚动条。
    private func makeViewportFrame(
        from document: CGImage,
        scrollY: Int,
        viewportHeight: Int,
        headerHeight: Int = 0,
        footerHeight: Int = 0,
        scrollbarProgress: CGFloat? = nil
    ) throws -> CGImage {
        let width = document.width
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: viewportHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))

        let dynamicHeight = viewportHeight - headerHeight - footerHeight
        let cropRect = CGRect(x: 0, y: scrollY, width: width, height: dynamicHeight)
        let slice = try XCTUnwrap(document.cropping(to: cropRect))
        context.draw(slice, in: CGRect(x: 0, y: footerHeight, width: width, height: dynamicHeight))

        if headerHeight > 0 {
            context.setFillColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1)
            context.fill(CGRect(x: 0, y: viewportHeight - headerHeight, width: width, height: headerHeight))
            context.setFillColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1)
            context.fill(CGRect(x: 16, y: viewportHeight - headerHeight + 12, width: 96, height: 14))
        }
        if footerHeight > 0 {
            context.setFillColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: footerHeight))
            context.setFillColor(red: 0.72, green: 0.85, blue: 0.78, alpha: 1)
            context.fill(CGRect(x: 20, y: 10, width: width - 40, height: 14))
        }
        if let progress = scrollbarProgress {
            let trackTop = headerHeight + 6
            let trackHeight = max(24, dynamicHeight - 12)
            let thumbHeight = max(28, trackHeight / 4)
            let thumbTop = trackTop + Int(CGFloat(trackHeight - thumbHeight) * progress)
            let cgY = viewportHeight - thumbTop - thumbHeight
            context.setFillColor(red: 0.45, green: 0.48, blue: 0.52, alpha: 0.85)
            context.fill(CGRect(x: width - 10, y: cgY, width: 7, height: thumbHeight))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func meanAbsDiff(_ a: CGImage, _ b: CGImage, ignoreRightColumns: Int = 0) throws -> Double {
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        let w = a.width
        let h = a.height
        let bytesPerRow = w * 4
        var bufA = [UInt8](repeating: 0, count: bytesPerRow * h)
        var bufB = [UInt8](repeating: 0, count: bytesPerRow * h)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        bufA.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs, bitmapInfo: info)!
            ctx.draw(a, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        bufB.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs, bitmapInfo: info)!
            ctx.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let activeW = max(1, w - ignoreRightColumns)
        var sum = 0
        var count = 0
        for y in 0..<h {
            let row = y * bytesPerRow
            for x in 0..<activeW {
                let p = row + x * 4
                sum += abs(Int(bufA[p]) - Int(bufB[p]))
                sum += abs(Int(bufA[p + 1]) - Int(bufB[p + 1]))
                sum += abs(Int(bufA[p + 2]) - Int(bufB[p + 2]))
                count += 3
            }
        }
        return Double(sum) / Double(count)
    }

    func testMultiStepScrollStitchingMatchesOriginalDocumentAndIgnoresScrollbar() throws {
        let document = try makeDocumentCanvas(width: 320, height: 1120)
        let viewportHeight = 320
        let offsets = [0, 74, 198, 355, 512, 680, 800]
        let stitcher = ScrollStitcher()

        for (index, y) in offsets.enumerated() {
            let progress = CGFloat(y) / CGFloat(document.height - viewportHeight)
            let frame = try makeViewportFrame(from: document, scrollY: y, viewportHeight: viewportHeight, scrollbarProgress: progress)
            let result = stitcher.append(frame)
            if index == 0 {
                XCTAssertEqual(result, .initial(width: 320, height: viewportHeight))
            } else {
                let expectedDelta = y - offsets[index - 1]
                XCTAssertEqual(result, .appended(deltaPixels: expectedDelta, totalHeight: viewportHeight + y))
            }
        }

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.width, 320)
        XCTAssertEqual(stitched.height, 1120)
        // 忽略最右侧 14px 滚动条区域，正文像素应与原始文档高度一致。
        let diff = try meanAbsDiff(stitched, document, ignoreRightColumns: 14)
        XCTAssertLessThan(diff, 0.5, "拼接后的正文像素应几乎零误差")

        let preview = try XCTUnwrap(stitcher.makePreviewImage(maxWidth: 160, maxHeight: 360))
        XCTAssertEqual(preview.width, 160)
        XCTAssertLessThanOrEqual(preview.height, 360)
    }

    func testStickyHeaderAndFooterArePreservedWithoutDuplication() throws {
        let document = try makeDocumentCanvas(width: 340, height: 900)
        let viewportHeight = 340
        let header = 42
        let footer = 36
        let dynamicHeight = viewportHeight - header - footer
        let offsets = [0, 90, 210, 340]
        let stitcher = ScrollStitcher()

        for (idx, y) in offsets.enumerated() {
            let frame = try makeViewportFrame(
                from: document,
                scrollY: y,
                viewportHeight: viewportHeight,
                headerHeight: header,
                footerHeight: footer
            )
            let result = stitcher.append(frame)
            if idx == 0 {
                XCTAssertEqual(result, .initial(width: 340, height: viewportHeight))
            } else {
                let delta = y - offsets[idx - 1]
                XCTAssertEqual(result, .appended(deltaPixels: delta, totalHeight: header + dynamicHeight + y + footer))
            }
        }

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        let expectedHeight = header + dynamicHeight + 340 + footer
        XCTAssertEqual(stitched.height, expectedHeight)

        // 验证中间拼接正文区域与原文档 [0 ..< dynamicHeight + 340] 完全对应。
        let stitchedBody = try XCTUnwrap(stitched.cropping(to: CGRect(x: 0, y: header, width: 340, height: dynamicHeight + 340)))
        let expectedBody = try XCTUnwrap(document.cropping(to: CGRect(x: 0, y: 0, width: 340, height: dynamicHeight + 340)))
        let bodyDiff = try meanAbsDiff(stitchedBody, expectedBody)
        XCTAssertLessThan(bodyDiff, 0.5)
    }

    func testUnchangedBackwardMismatchAndHeightLimitProtection() throws {
        let document = try makeDocumentCanvas(width: 300, height: 1400)
        let viewport = 300
        let stitcher = ScrollStitcher(maxHeight: 520)

        let f0 = try makeViewportFrame(from: document, scrollY: 0, viewportHeight: viewport)
        XCTAssertEqual(stitcher.append(f0), .initial(width: 300, height: 300))

        // 静止帧不重复拼接。
        XCTAssertEqual(stitcher.append(f0), .unchanged)
        XCTAssertEqual(stitcher.totalHeight, 300)

        // 正常向下滚 120px。
        let f1 = try makeViewportFrame(from: document, scrollY: 120, viewportHeight: viewport)
        XCTAssertEqual(stitcher.append(f1), .appended(deltaPixels: 120, totalHeight: 420))

        // 向上回滚到 60px，识别为回滚不拼接。
        let fBack = try makeViewportFrame(from: document, scrollY: 60, viewportHeight: viewport)
        XCTAssertEqual(stitcher.append(fBack), .scrolledBackward)
        XCTAssertEqual(stitcher.totalHeight, 420)

        // 滚动过快（跳到 760px，与 120px 无重叠），返回 mismatch 且不破坏当前状态。
        let fTooFast = try makeViewportFrame(from: document, scrollY: 760, viewportHeight: viewport)
        XCTAssertEqual(stitcher.append(fTooFast), .mismatch)
        XCTAssertEqual(stitcher.totalHeight, 420)

        // 回滚至可衔接位置（260px，超出 520 上限），精确截断至 520 并报告达到上限。
        let fRecover = try makeViewportFrame(from: document, scrollY: 260, viewportHeight: viewport)
        XCTAssertEqual(stitcher.append(fRecover), .reachedLimit(totalHeight: 520))
        XCTAssertEqual(stitcher.renderFinalImage()?.height, 520)
    }

    func testScrollCaptureLayoutStaysWithinVisibleScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let centerSelection = CGRect(x: 320, y: 200, width: 520, height: 420)
        let controlsSize = CGSize(width: 440, height: 38)

        let guide = ScrollCaptureLayout.guideFrame(selection: centerSelection, screenFrame: visible)
        XCTAssertTrue(guide.contains(centerSelection))
        XCTAssertTrue(visible.contains(guide))

        let controls = ScrollCaptureLayout.controlsFrame(size: controlsSize, selection: centerSelection, visible: visible)
        XCTAssertTrue(visible.contains(controls))
        XCTAssertFalse(controls.intersects(centerSelection))

        let previewRight = ScrollCaptureLayout.previewFrame(selection: centerSelection, controlsFrame: controls, visible: visible)
        XCTAssertNotNil(previewRight)
        XCTAssertGreaterThan(previewRight!.minX, centerSelection.maxX)
        XCTAssertTrue(visible.contains(previewRight!))
        XCTAssertFalse(previewRight!.intersects(controls))

        // 选区紧贴右边缘时，预览窗应自动翻到左侧。
        let rightSelection = CGRect(x: 920, y: 200, width: 500, height: 420)
        let rightControls = ScrollCaptureLayout.controlsFrame(size: controlsSize, selection: rightSelection, visible: visible)
        let previewLeft = ScrollCaptureLayout.previewFrame(selection: rightSelection, controlsFrame: rightControls, visible: visible)
        XCTAssertNotNil(previewLeft)
        XCTAssertLessThan(previewLeft!.maxX, rightSelection.minX)

        // 全屏选区两侧都放不下预览窗时应优雅返回 nil。
        let fullSelection = visible
        let fullControls = ScrollCaptureLayout.controlsFrame(size: controlsSize, selection: fullSelection, visible: visible)
        XCTAssertNil(ScrollCaptureLayout.previewFrame(selection: fullSelection, controlsFrame: fullControls, visible: visible))
    }

    /// 模拟预热静态截图与 SCStream 采集流存在 1px 宽高差时，自动替换基准帧并继续无损拼接。
    func testPlaceholderInitialFrameWithOnePixelMismatchAdoptsStreamFrameAndStitches() throws {
        let document = try makeDocumentCanvas(width: 320, height: 820)
        let oddPlaceholder = try makeDocumentCanvas(width: 321, height: 320)
        let stitcher = ScrollStitcher()

        XCTAssertEqual(stitcher.setPlaceholderInitialFrame(oddPlaceholder), .initial(width: 321, height: 320))

        // 模拟 SCStream 送来 320×320 的真实首帧与后续滚动帧。
        let streamBase = try makeViewportFrame(from: document, scrollY: 0, viewportHeight: 320)
        XCTAssertEqual(stitcher.adoptStreamBaseFrame(streamBase), .initial(width: 320, height: 320))

        let offsets = [85, 190, 320, 500]
        var prev = 0
        for y in offsets {
            let frame = try makeViewportFrame(from: document, scrollY: y, viewportHeight: 320)
            let result = stitcher.append(frame)
            XCTAssertEqual(result, .appended(deltaPixels: y - prev, totalHeight: 320 + y))
            prev = y
        }

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.width, 320)
        XCTAssertEqual(stitched.height, 820)
        XCTAssertLessThan(try meanAbsDiff(stitched, document), 0.5)

        // 同时验证直接通过 append 传入尺寸差 1px 的流帧也会在首轮自动对齐。
        let directStitcher = ScrollStitcher()
        XCTAssertEqual(directStitcher.setPlaceholderInitialFrame(oddPlaceholder), .initial(width: 321, height: 320))
        XCTAssertEqual(directStitcher.append(streamBase), .initial(width: 320, height: 320))
        let f1 = try makeViewportFrame(from: document, scrollY: 110, viewportHeight: 320)
        XCTAssertEqual(directStitcher.append(f1), .appended(deltaPixels: 110, totalHeight: 430))
    }

    /// 模拟微信等聊天窗口默认停留在底部，用户向上滚动截取历史消息。
    func testUpwardScrollPrependsChatHistorySeamlessly() throws {
        let document = try makeDocumentCanvas(width: 340, height: 1000)
        let viewport = 320
        let stitcher = ScrollStitcher()

        // 从最底部 scrollY=680 开始，逐步向上滚到顶部 0。
        let offsets = [680, 560, 410, 260, 110, 0]
        for (idx, y) in offsets.enumerated() {
            let progress = CGFloat(y) / CGFloat(document.height - viewport)
            let frame = try makeViewportFrame(from: document, scrollY: y, viewportHeight: viewport, scrollbarProgress: progress)
            let result = stitcher.append(frame)
            if idx == 0 {
                XCTAssertEqual(result, .initial(width: 340, height: viewport))
            } else {
                let delta = offsets[idx - 1] - y
                XCTAssertEqual(result, .appended(deltaPixels: delta, totalHeight: viewport + (680 - y)))
            }
        }

        XCTAssertEqual(stitcher.lastExpandDirection, .up)
        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.height, 1000)
        let diff = try meanAbsDiff(stitched, document, ignoreRightColumns: 14)
        XCTAssertLessThan(diff, 0.5)

        let preview = try XCTUnwrap(stitcher.makePreviewImage(maxWidth: 160, maxHeight: 300))
        XCTAssertEqual(preview.width, 160)
        XCTAssertLessThanOrEqual(preview.height, 300)
    }

    /// 验证先向下滚、回滚至已覆盖区间、再向上突破顶部、最后向下突破底部的双向无缝拼接。
    func testBidirectionalScrollUpAndDownWithoutDuplication() throws {
        let document = try makeDocumentCanvas(width: 320, height: 960)
        let viewport = 300
        let stitcher = ScrollStitcher()

        // 从中间 300 起步：向下到 440 -> 回滚到 340（不重复拼接） -> 向上突破到 180 -> 向上到 0 -> 向下经 340 到 660。
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 300, viewportHeight: viewport)),
                       .initial(width: 320, height: viewport))
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 440, viewportHeight: viewport)),
                       .appended(deltaPixels: 140, totalHeight: 440))
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 340, viewportHeight: viewport)),
                       .scrolledBackward)
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 180, viewportHeight: viewport)),
                       .appended(deltaPixels: 120, totalHeight: 560))
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 0, viewportHeight: viewport)),
                       .appended(deltaPixels: 180, totalHeight: 740))
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 160, viewportHeight: viewport)),
                       .scrolledBackward)
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 320, viewportHeight: viewport)),
                       .scrolledBackward)
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 440, viewportHeight: viewport)),
                       .scrolledBackward)
        XCTAssertEqual(stitcher.append(try makeViewportFrame(from: document, scrollY: 660, viewportHeight: viewport)),
                       .appended(deltaPixels: 220, totalHeight: 960))

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.height, 960)
        XCTAssertLessThan(try meanAbsDiff(stitched, document), 0.5)
    }

    /// 模拟微信浅灰纯色背景 + 稀疏聊天气泡 + 右侧滚动条 + 微小起步滚动，确认不误锁顶栏且双向自动滚动事件方向正确。
    func testSparseChatBubblesOnUniformGrayBackgroundDoNotMisdetectHeader() throws {
        let width = 360
        let totalDocHeight = 960
        let viewport = 340
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: totalDocHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        // 微信浅灰聊天底色。
        ctx.setFillColor(red: 243.0 / 255.0, green: 243.0 / 255.0, blue: 243.0 / 255.0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalDocHeight))

        // 稀疏分布的左右消息气泡，顶部留出 46px 空白以考验固定顶栏误判防护。
        let messages: [(yTop: Int, isSelf: Bool, w: Int, h: Int)] = [
            (52, false, 180, 38),
            (138, true, 160, 42),
            (236, false, 210, 62),
            (360, true, 145, 36),
            (462, false, 230, 56),
            (590, true, 195, 44),
            (704, false, 175, 48),
            (818, true, 200, 50),
            (902, false, 150, 34)
        ]
        for (idx, msg) in messages.enumerated() {
            let x = msg.isSelf ? width - 28 - msg.w : 28
            let cgY = totalDocHeight - msg.yTop - msg.h
            if msg.isSelf {
                ctx.setFillColor(red: 149.0 / 255.0, green: 236.0 / 255.0, blue: 105.0 / 255.0, alpha: 1)
            } else {
                ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            }
            ctx.fill(CGRect(x: x, y: cgY, width: msg.w, height: msg.h))
            // 气泡内文字线条。
            ctx.setFillColor(red: 0.14, green: 0.14, blue: 0.14, alpha: 1)
            ctx.fill(CGRect(x: x + 12, y: cgY + msg.h / 2 - 2, width: msg.w - 28 - (idx % 3) * 14, height: 4))
            // 头像方块。
            let avatarX = msg.isSelf ? width - 24 : 6
            ctx.setFillColor(red: CGFloat((idx * 61 + 40) % 200) / 255.0,
                             green: CGFloat((idx * 97 + 70) % 200) / 255.0,
                             blue: CGFloat((idx * 37 + 110) % 200) / 255.0,
                             alpha: 1)
            ctx.fill(CGRect(x: avatarX, y: cgY + msg.h - 20, width: 18, height: 18))
        }
        let chatDoc = try XCTUnwrap(ctx.makeImage())

        let stitcher = ScrollStitcher()
        let offsets = [0, 12, 58, 178, 320, 470, 620]
        for (idx, y) in offsets.enumerated() {
            let progress = CGFloat(y) / CGFloat(totalDocHeight - viewport)
            let frame = try makeViewportFrame(from: chatDoc, scrollY: y, viewportHeight: viewport, scrollbarProgress: progress)
            let result = stitcher.append(frame)
            if idx == 0 {
                XCTAssertEqual(result, .initial(width: width, height: viewport))
            } else {
                XCTAssertEqual(result, .appended(deltaPixels: y - offsets[idx - 1], totalHeight: viewport + y))
            }
        }
        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.height, totalDocHeight)
        XCTAssertLessThan(try meanAbsDiff(stitched, chatDoc, ignoreRightColumns: 14), 0.5)

        let downEvent = try XCTUnwrap(ScrollCaptureSession.makeSyntheticScrollEvent(deltaPixels: 22, direction: .down))
        let upEvent = try XCTUnwrap(ScrollCaptureSession.makeSyntheticScrollEvent(deltaPixels: 22, direction: .up))
        XCTAssertEqual(downEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -22)
        XCTAssertEqual(upEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 22)
    }

    /// 模拟 SCStream 固定容量 IOSurface 缓冲池，确认拼接器留存切片后绝不持有任何 CVPixelBuffer。
    func testIOSurfacePixelBuffersAreImmediatelyReleasedAcrossManyFrames() throws {
        final class WeakBox {
            weak var object: AnyObject?
            init(_ object: AnyObject) { self.object = object }
        }

        let width = 320
        let viewport = 400
        let docHeight = 1600
        let document = try makeDocumentCanvas(width: width, height: docHeight)
        let stitcher = ScrollStitcher()
        var trackedBuffers: [WeakBox] = []

        for step in 0...24 {
            let scrollY = step * 50
            try autoreleasepool {
                var pixelBuffer: CVPixelBuffer?
                let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
                let status = CVPixelBufferCreate(nil, width, viewport, kCVPixelFormatType_32BGRA, attrs, &pixelBuffer)
                XCTAssertEqual(status, kCVReturnSuccess)
                let pb = try XCTUnwrap(pixelBuffer)
                trackedBuffers.append(WeakBox(pb))

                CVPixelBufferLockBaseAddress(pb, [])
                defer { CVPixelBufferUnlockBaseAddress(pb, []) }
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pb))
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
                let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
                let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
                let ctx = try XCTUnwrap(CGContext(
                    data: base,
                    width: width,
                    height: viewport,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: info
                ))
                let slice = try XCTUnwrap(document.cropping(to: CGRect(x: 0, y: scrollY, width: width, height: viewport)))
                ctx.draw(slice, in: CGRect(x: 0, y: 0, width: width, height: viewport))

                var vtImage: CGImage?
                let vtStatus = VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &vtImage)
                XCTAssertEqual(vtStatus, noErr)
                let frame = try XCTUnwrap(vtImage)

                if step == 0 {
                    XCTAssertEqual(stitcher.adoptStreamBaseFrame(frame), .initial(width: width, height: viewport))
                } else {
                    XCTAssertEqual(stitcher.append(frame), .appended(deltaPixels: 50, totalHeight: viewport + scrollY))
                }
            }
            XCTAssertNil(trackedBuffers.last?.object, "第 \(step) 帧的 CVPixelBuffer 必须在当次回调结束时立即释放回缓冲池")
        }

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.height, docHeight)
        XCTAssertLessThan(try meanAbsDiff(stitched, document), 0.5)
    }

    /// 复刻真机 1860×1250 暗色宽屏终端（仅左侧稀疏短文本 + 底部固定状态栏），确认零 mismatch 且像素精准衔接。
    func testRetinaWideDarkTerminalWithSparseShortTextStitchesAccurately() throws {
        let width = 1860
        let docHeight = 2600
        let viewport = 1250
        let footer = 56
        let dynamicHeight = viewport - footer
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: docHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        // 深色终端底色 #16161E，模拟宽屏右侧大片空白。
        ctx.setFillColor(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 30.0 / 255.0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: docHeight))

        // 仅在左侧绘制稀疏短文本行与一条粉红进度条，高度间隔较大。
        var yTop = 36
        var rowIdx = 0
        while yTop + 28 < docHeight {
            let cgY = docHeight - yTop - 16
            if rowIdx % 9 == 4 {
                // 模拟高对比进度条。
                ctx.setFillColor(red: 229.0 / 255.0, green: 162.0 / 255.0, blue: 175.0 / 255.0, alpha: 1)
                ctx.fill(CGRect(x: 38, y: cgY, width: 1520, height: 18))
            } else {
                // 模拟左侧短单词/提示文字，每行长度与列起止各异。
                let lineW = 140 + (rowIdx * 73) % 340
                let bright = 0.55 + CGFloat((rowIdx * 17) % 35) / 100.0
                ctx.setFillColor(red: bright, green: bright * 0.96, blue: min(1, bright * 1.05), alpha: 1)
                ctx.fill(CGRect(x: 38 + (rowIdx % 3) * 16, y: cgY, width: lineW, height: 6))
                if rowIdx % 3 == 0 {
                    ctx.fill(CGRect(x: 38 + lineW + 24, y: cgY, width: 64 + (rowIdx * 11) % 80, height: 6))
                }
            }
            yTop += 68 + (rowIdx % 4) * 18
            rowIdx += 1
        }
        let terminalDoc = try XCTUnwrap(ctx.makeImage())

        let stitcher = ScrollStitcher()
        let offsets = [0, 180, 420, 690, 960, 1210, 1406]
        for (idx, y) in offsets.enumerated() {
            let frame = try makeViewportFrame(
                from: terminalDoc,
                scrollY: y,
                viewportHeight: viewport,
                headerHeight: 0,
                footerHeight: footer
            )
            let result = stitcher.append(frame)
            if idx == 0 {
                XCTAssertEqual(result, .initial(width: width, height: viewport))
            } else {
                XCTAssertEqual(result, .appended(deltaPixels: y - offsets[idx - 1], totalHeight: dynamicHeight + y + footer))
            }
        }

        let stitched = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(stitched.height, docHeight + footer)
        let stitchedBody = try XCTUnwrap(stitched.cropping(to: CGRect(x: 0, y: 0, width: width, height: docHeight)))
        XCTAssertLessThan(try meanAbsDiff(stitchedBody, terminalDoc), 0.5)
    }

    /// 模拟带左侧固定侧边栏、36% 高度大底部输入框以及滚动途中的鼠标悬停高亮行，确认仍能零失配无缝拼接。
    func testFixedLeftSidebarLargeFooterAndHoverHighlightRowStitchReliably() throws {
        let width = 480
        let sidebarWidth = 132
        let viewport = 400
        let header = 36
        let footer = 144 // 占视口高度 36%，验证突破 30% 旧限制后的微信大输入框兼容
        let dynamicHeight = viewport - header - footer
        let docHeight = 1100
        let contentWidth = width - sidebarWidth
        let baseDoc = try makeDocumentCanvas(width: contentWidth, height: docHeight)
        let stitcher = ScrollStitcher()
        let offsets = [0, 80, 175, 290, 410, 540]

        for (idx, y) in offsets.enumerated() {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            let ctx = try XCTUnwrap(CGContext(
                data: nil, width: width, height: viewport,
                bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo
            ))
            let slice = try XCTUnwrap(baseDoc.cropping(to: CGRect(x: 0, y: y, width: contentWidth, height: dynamicHeight)))
            ctx.draw(slice, in: CGRect(x: sidebarWidth, y: footer, width: contentWidth, height: dynamicHeight))

            // 左侧静止会话列表侧边栏（全程纹丝不动）。
            ctx.setFillColor(red: 0.91, green: 0.92, blue: 0.94, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: sidebarWidth, height: viewport))
            for item in 0..<7 {
                ctx.setFillColor(red: 0.30, green: 0.35, blue: 0.42, alpha: 1)
                ctx.fill(CGRect(x: 14, y: viewport - 48 - item * 48, width: sidebarWidth - 28, height: 14))
            }

            // 选区中部固定坐标模拟鼠标悬停引发的单行浅色高亮变化。
            if idx % 2 == 1 {
                ctx.setFillColor(red: 0.20, green: 0.65, blue: 0.48, alpha: 0.18)
                ctx.fill(CGRect(x: sidebarWidth + 6, y: footer + dynamicHeight / 2 - 12, width: width - sidebarWidth - 16, height: 24))
            }

            // 顶部标题栏与 36% 大底部输入框。
            ctx.setFillColor(red: 0.95, green: 0.95, blue: 0.96, alpha: 1)
            ctx.fill(CGRect(x: sidebarWidth, y: viewport - header, width: width - sidebarWidth, height: header))
            ctx.setFillColor(red: 0.97, green: 0.97, blue: 0.98, alpha: 1)
            ctx.fill(CGRect(x: sidebarWidth, y: 0, width: width - sidebarWidth, height: footer))
            ctx.setFillColor(red: 0.78, green: 0.80, blue: 0.82, alpha: 1)
            ctx.fill(CGRect(x: sidebarWidth, y: footer - 2, width: width - sidebarWidth, height: 2))

            let frame = try XCTUnwrap(ctx.makeImage())
            let result = stitcher.append(frame)
            if idx == 0 {
                XCTAssertEqual(result, .initial(width: width, height: viewport))
            } else {
                let delta = y - offsets[idx - 1]
                XCTAssertEqual(result, .appended(deltaPixels: delta, totalHeight: header + dynamicHeight + y + footer))
            }
        }

        let continuousEvent = try XCTUnwrap(ScrollCaptureSession.makeSyntheticScrollEvent(deltaPixels: 18, direction: .down, phase: 2, discreteLineUnits: false))
        XCTAssertEqual(continuousEvent.getIntegerValueField(.scrollWheelEventIsContinuous), 1)
        XCTAssertEqual(continuousEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -18)
        XCTAssertEqual(continuousEvent.getIntegerValueField(.scrollWheelEventScrollPhase), 2)
    }

    /// 验证长截图浮动操作栏与预览卡具备真实非零尺寸、置顶可见，且无需激活窗口即可通过鼠标单击「完成」或「取消」结束会话。
    @MainActor
    func testControlsAndPreviewPanelsRenderNonZeroFramesAndFinishOnMouseClick() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("当前测试环境无可用显示器。")
        }
        let initial = try makeDocumentCanvas(width: 360, height: 280)
        let visible = screen.visibleFrame
        let selection = CGRect(
            x: visible.minX + 120,
            y: visible.minY + 180,
            width: min(480, visible.width - 360),
            height: min(320, visible.height - 260)
        )

        func sendLeftClick(at point: CGPoint, to panel: NSPanel) throws {
            let down = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 1.0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1.0
            ))
            let up = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 1.04,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.0
            ))
            panel.sendEvent(down)
            panel.sendEvent(up)
        }

        // 1. 验证主操作栏非零尺寸、置顶层级，并鼠标点击右侧「完成」按钮直接输出长图。
        var finishOutcome: ScrollCaptureOutputAction?
        let finishSession = ScrollCaptureSession(screen: screen, selection: selection, initialImage: initial) { action in
            finishOutcome = action
        }
        finishSession.start(startStream: false)
        defer { finishSession.cancel() }

        let controlsPanel = try XCTUnwrap(finishSession.activeControlsPanel, "长截图应创建浮动操作栏面板")
        XCTAssertTrue(controlsPanel.isVisible, "浮动操作栏必须处于可见状态")
        XCTAssertFalse(controlsPanel.ignoresMouseEvents, "浮动操作栏必须接收鼠标点击事件")
        XCTAssertGreaterThan(controlsPanel.frame.width, 460, "浮动操作栏宽度不能退化为零或窄条")
        XCTAssertGreaterThanOrEqual(controlsPanel.frame.height, 38, "浮动操作栏高度不能退化为零")
        XCTAssertGreaterThan(controlsPanel.level.rawValue, NSWindow.Level.floating.rawValue, "操作栏层级应高于普通置顶悬浮窗")

        controlsPanel.contentView?.layoutSubtreeIfNeeded()
        // 主操作栏最右侧为「完成」主按钮（距右边缘约 32pt，垂直居中）。
        let finishButtonPoint = CGPoint(x: controlsPanel.frame.width - 32, y: controlsPanel.frame.height / 2)
        try sendLeftClick(at: finishButtonPoint, to: controlsPanel)

        guard case .copy(let copiedImage)? = finishOutcome else {
            XCTFail("鼠标单击主操作栏「完成」按钮应立即完成并输出图像")
            return
        }
        XCTAssertEqual(copiedImage.width, 360)
        XCTAssertEqual(copiedImage.height, 280)
        XCTAssertNil(finishSession.activeControlsPanel, "完成后应干净销毁所有悬浮面板")

        // 2. 验证侧边预览卡片同样可见且支持鼠标点击底部「完成」与主操作栏「取消」结束会话。
        var cancelOutcome: ScrollCaptureOutputAction?
        let cancelSession = ScrollCaptureSession(screen: screen, selection: selection, initialImage: initial) { action in
            cancelOutcome = action
        }
        cancelSession.start(startStream: false)
        defer { cancelSession.cancel() }

        let previewPanel = try XCTUnwrap(cancelSession.activePreviewPanel, "空间充足时应显示侧边实时预览卡片")
        XCTAssertTrue(previewPanel.isVisible)
        XCTAssertFalse(previewPanel.ignoresMouseEvents)
        previewPanel.contentView?.layoutSubtreeIfNeeded()
        // 预览卡片底部左侧为「取消」按钮（x 约 46pt，y 约 20pt）。
        try sendLeftClick(at: CGPoint(x: 46, y: 20), to: previewPanel)

        guard case .cancel? = cancelOutcome else {
            XCTFail("鼠标单击预览卡片「取消」按钮应立即取消并关闭长截图")
            return
        }
        XCTAssertNil(cancelSession.activePreviewPanel)
    }
}
