import XCTest
import AppKit
import Translation
@testable import Shoubian

final class CaptureTests: XCTestCase {
    func testOnlyTrulyUniformSelectionsSkipRecognition() throws {
        let width = 201, height = 80, stride = 832
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            memset(bytes + y * stride, 255, width * 4)
            bytes[y * stride + width * 4] = UInt8(y)
        }
        XCTAssertTrue(CaptureOCR.isSolidBitmap(try XCTUnwrap(context.makeImage())))
        // 首行、中间及末尾任一像素只有一个通道差一级，也必须保留文字识别。
        for offset in [0, 4, stride * 37 + 19 * 4, stride * (height - 1) + (width - 1) * 4] {
            bytes[offset] = 254
            XCTAssertFalse(CaptureOCR.isSolidBitmap(try XCTUnwrap(context.makeImage())))
            bytes[offset] = 255
        }
    }

    func testReverseDragAndRetinaCropOnOffsetDisplays() throws {
        let displays = [
            CGRect(x: -1512, y: 90, width: 1512, height: 982),
            CGRect(x: 247, y: -982, width: 1512, height: 982)
        ]
        for display in displays {
            let global = CaptureGeometry.box(CGPoint(x:display.minX+280,y:display.minY+322),
                                             CGPoint(x:display.minX+120,y:display.minY+247))
            let local = global.offsetBy(dx:-display.minX,dy:-display.minY)
            XCTAssertEqual(local.size,CGSize(width:160,height:75))
            XCTAssertEqual(CaptureGeometry.pixelRect(local,displaySize:display.size,
                imageSize:CGSize(width:3024,height:1964)),CGRect(x:240,y:1320,width:320,height:150))
            XCTAssertEqual(CaptureGeometry.pixelRect(local,displaySize:display.size,imageSize:display.size),
                           CGRect(x:120,y:660,width:160,height:75))
        }
    }

    func testOCRParagraphsRespectGutterAndWrap() {
        let lines = [
            OCRBlock(text:"RIGHT column",rect:CGRect(x:0.55,y:0.1,width:0.39,height:0.05)),
            OCRBlock(text:"LEFT column",rect:CGRect(x:0.02,y:0.1,width:0.38,height:0.05)),
            OCRBlock(text:"next left",rect:CGRect(x:0.02,y:0.16,width:0.31,height:0.05)),
            OCRBlock(text:"next right",rect:CGRect(x:0.55,y:0.16,width:0.32,height:0.05))
        ]
        let blocks = CaptureOCR.paragraphs(lines)
        XCTAssertEqual(Set(blocks.map(\.text)),["LEFT column next left","RIGHT column next right"])
        let long = blocks.map { OCRBlock(text:String(repeating:$0.text+" ",count:28),rect:$0.rect) }
        let places = OverlayLayout.place(long,in:CGSize(width:400,height:100)).sorted{ $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(places.count,2)
        XCTAssertLessThan(places[0].frame.maxX,places[1].frame.minX)
        XCTAssertEqual(places[0].frame.minY,10,accuracy:0.001)
        XCTAssertLessThanOrEqual(places[1].frame.maxX,400)
        XCTAssertGreaterThan(places[0].frame.maxY,100)
    }
    func testShortLabelDoesNotOverlapNextTranslatedParagraph() throws {
        let blocks = [OCRBlock(text:String(repeating:"需要换行。",count:40),rect:CGRect(x:0.05,y:0.05,width:0.5,height:0.08)),
                      OCRBlock(text:"第二段",rect:CGRect(x:0.05,y:0.3,width:0.5,height:0.08))]
        let placed = OverlayLayout.place(blocks,in:CGSize(width:320,height:220))
        XCTAssertGreaterThan(placed[1].frame.minY,placed[0].frame.maxY)
    }
    func testWideParagraphKeepsItsShortFinalLineWithoutAbsorbingColumns() {
        let first = OCRBlock(text: "Before adding new devices, update", rect: CGRect(x: 0.09, y: 0.40, width: 0.89, height: 0.15))
        let tail = OCRBlock(text: "your list.", rect: CGRect(x: 0.09, y: 0.60, width: 0.16, height: 0.13))
        let paragraph = CaptureOCR.paragraphs([tail, first])
        XCTAssertEqual(paragraph.map(\.text), [first.text + " " + tail.text])
        XCTAssertEqual(paragraph.first?.rect, first.rect.union(tail.rect))
        let rightColumn = OCRBlock(text: "Date", rect: CGRect(x: 0.69, y: 0.60, width: 0.15, height: 0.13))
        XCTAssertEqual(CaptureOCR.paragraphs([first, tail, rightColumn]).count, 3)
    }
    @MainActor
    func testAnnotationPNGAndUndoRedoWithReverseDrag() async throws {
        _ = NSApplication.shared
        let image = try Self.fixtureImage()
        let frame = CGRect(x:0,y:0,width:image.width,height:image.height)
        let canvas = MarkCanvas(RegionSnapshot(image:image,frame:frame))
        let window = NSWindow(contentRect:frame.insetBy(dx:-12,dy:-12),styleMask:.borderless,backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false; window.contentView = canvas
        canvas.frame = CGRect(origin:.zero,size:frame.insetBy(dx:-12,dy:-12).size)
        func event(_ type: NSEvent.EventType,_ x:Int,_ y:Int) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:CGPoint(x:x+12,y:y+12),modifierFlags:[],timestamp:1,
                windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        canvas.tool = .box
        canvas.mouseDown(with:try event(.leftMouseDown,155,85))
        canvas.mouseUp(with:try event(.leftMouseUp,65,50))
        XCTAssertEqual(canvas.marks.count,1); XCTAssertTrue(canvas.canUndo)
        let annotated = try XCTUnwrap(canvas.flattened())
        XCTAssertEqual(annotated.width,image.width)
        let raster = NSBitmapImageRep(cgImage:annotated)
        let red = try XCTUnwrap(raster.colorAt(x:65,y:image.height-66)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(red.redComponent-red.greenComponent,0.24)
        canvas.undoMark(); XCTAssertEqual(canvas.marks.count,0); XCTAssertTrue(canvas.canRedo)
        canvas.redoMark(); XCTAssertEqual(canvas.marks.count,1)
        let png = try XCTUnwrap(raster.representation(using:.png,properties:[:]))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data:png))
        XCTAssertEqual(decoded.pixelsWide,image.width)
        window.close()
    }

    @MainActor
    func testInlineMosaicSamplesSourceAndPreservesOutsidePixelsOnRetina() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 144, height: 90)
        let pixels = CGSize(width: 288, height: 180)
        let cg = try XCTUnwrap(CGContext(data: nil, width: 288, height: 180, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(CGColor(gray: 1, alpha: 1))
        cg.fill(CGRect(origin: .zero, size: pixels))
        cg.setFillColor(CGColor(gray: 0, alpha: 1))
        for x in stride(from: 0, to: 288, by: 4) { cg.fill(CGRect(x: x, y: 0, width: 2, height: 180)) }
        let original = try XCTUnwrap(cg.makeImage())
        let canvas = MarkCanvas(RegionSnapshot(image: original, frame: CGRect(origin: .zero, size: size)), inline: true)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        canvas.tool = .redact
        func drag(_ type: NSEvent.EventType, to point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        canvas.mouseDown(with: try drag(.leftMouseDown, to: CGPoint(x: 98, y: 72)))
        canvas.mouseUp(with: try drag(.leftMouseUp, to: CGPoint(x: 20, y: 38)))
        let result = NSBitmapImageRep(cgImage: try XCTUnwrap(canvas.flattened()))
        func red(_ x: Int, _ y: Int) throws -> CGFloat {
            try XCTUnwrap(result.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)).redComponent
        }
        let mixed = try red(90, 68)
        XCTAssertTrue((0.2...0.85).contains(mixed))
        for x in 91..<104 { XCTAssertEqual(try red(x, 68), mixed, accuracy: 0.02) }
        for (x, y) in [(12, 68), (90, 140), (200, 68)] {
            XCTAssertEqual(try red(x, y), x % 4 < 2 ? 0 : 1, accuracy: 0.02)
        }
        XCTAssertEqual(result.pixelsWide, original.width)
        XCTAssertEqual(result.pixelsHigh, original.height)
    }

    @MainActor
    func testSelectorRoutesCopyAndEscapeWithoutPublishingImage() async throws {
        _ = NSApplication.shared
        let size = CGSize(width:480,height:320)
        let view = RegionSelector(frame:CGRect(origin:.zero,size:size),backdrop:nil,scale:2,direct:false)
        let window = NSWindow(contentRect:view.bounds,styleMask:.borderless,backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false; window.contentView = view
        var cancelled = 0, result: (CGRect,RegionAction?)?
        view.onSelect = { result = ($0,$1) }; view.onCancel = { cancelled += 1 }
        func event(_ t:NSEvent.EventType,_ p:CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:t,location:p,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,
                                             context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        view.mouseDown(with:try event(.leftMouseDown,CGPoint(x:240,y:220)))
        view.mouseUp(with:try event(.leftMouseUp,CGPoint(x:95,y:80)))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36))
        view.keyDown(with:enter)
        XCTAssertEqual(result?.0,CGRect(x:95,y:80,width:145,height:140))
        XCTAssertEqual(result?.1,.copy)
        view.escape(); XCTAssertEqual(cancelled,0)
        view.escape(); XCTAssertEqual(cancelled,1)
        window.close()
    }

    @MainActor
    func testCancelTranslationInvalidatesPendingRequestAndEditing() async throws {
        let editor = TextTranslator(text:"Hello",notice:"",client: { throw TranslationError.missingKey })
        editor.run()
        editor.input = "A new draft"
        XCTAssertEqual(editor.model.phase,.idle)
        editor.model.run([OCRBlock(text:"First",rect:.zero)],source:.english,target:.english)
        XCTAssertEqual(editor.model.output.first?.text,"First")
        editor.target = .arabic
        XCTAssertTrue(editor.model.output.isEmpty)
        editor.input = String(repeating:"文",count:TextTranslator.limit+1)
        XCTAssertFalse(editor.valid); editor.run(); XCTAssertEqual(editor.model.phase,.idle)
        await Task.yield()
        XCTAssertEqual(editor.model.phase, .idle)
    }

    @MainActor
    func testColdRecognitionCompletesThroughTranslationModel() async throws {
        let model = TranslationModel()
        defer { model.stop() }
        var words = ""
        model.recognize(try Self.fixtureImage()) { blocks, _ in
            words = blocks.map(\.text).joined(separator: " ").uppercased()
        }
        let end = ContinuousClock.now + .seconds(65)
        while model.phase == .recognizing && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(words.contains("GREEN") && words.contains("GARDEN"), words)
        XCTAssertTrue(words.replacingOccurrences(of: " ", with: "").contains("屏幕录制"), words)
    }

    @MainActor
    func testVisionRecognizesTightSmallAndKoreanImages() async throws {
        func renderTight(_ text: String, fontSize: CGFloat, dark: Bool) throws -> CGImage {
            let font = NSFont.systemFont(ofSize: fontSize)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: dark ? NSColor.white : NSColor.black]
            let size = (text as NSString).size(withAttributes: attrs)
            let width = max(8, Int(ceil(size.width)))
            let height = max(8, Int(ceil(size.height)))
            let cg = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 1, alpha: 1))
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            (text as NSString).draw(at: .zero, withAttributes: attrs)
            NSGraphicsContext.current = previous
            return try XCTUnwrap(cg.makeImage())
        }
        let smallDark = try renderTight("Settings", fontSize: 11, dark: true)
        let smallBlocks = try await CaptureOCR.recognize(smallDark)
        XCTAssertTrue(smallBlocks.map(\.text).joined(separator: " ").localizedCaseInsensitiveContains("settings"))
        for block in smallBlocks {
            XCTAssertGreaterThanOrEqual(block.rect.minX, 0)
            XCTAssertGreaterThanOrEqual(block.rect.minY, 0)
            XCTAssertLessThanOrEqual(block.rect.maxX, 1)
            XCTAssertLessThanOrEqual(block.rect.maxY, 1)
        }
        let korean = try renderTight("한국어 번역 테스트", fontSize: 18, dark: false)
        let koreanBlocks = try await CaptureOCR.recognize(korean)
        XCTAssertTrue(koreanBlocks.map(\.text).joined().contains("한국어"))
    }

    @MainActor
    func testVisionRecognizesGeneratedImage() async throws {
        let image = try Self.fixtureImage()
        let blocks = try await CaptureOCR.recognize(image)
        let words = blocks.map(\.text).joined(separator:" ").uppercased()
        XCTAssertTrue(words.contains("GREEN") && words.contains("GARDEN"),words)
        XCTAssertTrue(words.replacingOccurrences(of: " ", with: "").contains("屏幕录制"), words)
        let box = try XCTUnwrap(blocks.first?.rect)
        XCTAssertGreaterThanOrEqual(box.minX,0); XCTAssertLessThanOrEqual(box.maxY,1)
    }

    @MainActor
    private static func fixtureImage() throws -> CGImage {
        let cg = try XCTUnwrap(CGContext(data:nil,width:640,height:180,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(CGColor(gray:1,alpha:1)); cg.fill(CGRect(x:0,y:0,width:640,height:180))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:cg,flipped:false)
        ("THE GREEN GARDEN" as NSString).draw(at:CGPoint(x:20,y:96),withAttributes:[.font:NSFont.systemFont(ofSize:38),.foregroundColor:NSColor.black])
        ("需要屏幕录制权限" as NSString).draw(at:CGPoint(x:20,y:30),withAttributes:[.font:NSFont.systemFont(ofSize:36),.foregroundColor:NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(cg.makeImage())
    }
}
