import AppKit
import XCTest
@testable import Shoubian

/// Two independent, unordered native windows. Their content is rendered from synthetic input only.
final class CaptureHostTests: XCTestCase {
    @MainActor
    func testOriginalRegionOnlyScrollAndDismissal() async throws {
        _ = NSApplication.shared
        let hostFrame = CGRect(x:220,y:180,width:440,height:260)
        let host = NSWindow(contentRect:hostFrame,styleMask:.borderless,backing:.buffered,defer:true)
        host.isReleasedWhenClosed = false
        defer { host.close() }
        let background = SyntheticPaper(frame:CGRect(origin:.zero,size:hostFrame.size))
        host.contentView = background; host.setFrame(hostFrame,display:false)
        let paper = try bitmap(background)
        let selection = CGRect(x:62,y:52,width:242,height:133)
        let global = selection.offsetBy(dx:host.frame.minX,dy:host.frame.minY)
        let controller = CaptureController()
        let source = try XCTUnwrap(paper.cgImage)
        let pixels = CaptureGeometry.pixelRect(selection, displaySize: hostFrame.size,
                                               imageSize: CGSize(width: source.width, height: source.height))
        let crop = try XCTUnwrap(source.cropping(to: pixels))
        let local = DesktopTranslation(image: crop)
        let long = (1...40).map { "第\($0)行  潮水从海边慢慢退去。" }.joined(separator:"\n")
        local.translation.run([OCRBlock(text:long,rect:CGRect(x:0.03,y:0.015,width:0.94,height:0.9))],
                              source:.chinese,target:.chinese)
        let panel = controller.presentTranslation(local,in:global,orderFront:false)
        defer { controller.shutdown() }
        XCTAssertEqual(panel.frame,global); XCTAssertFalse(panel.hasShadow); XCTAssertFalse(panel.isOpaque)
        let container = try XCTUnwrap(panel.contentView)
        container.layoutSubtreeIfNeeded()
        var scroller: NSScrollView?
        for _ in 0..<60 {
            scroller = descendants(of:container).compactMap { $0 as? NSScrollView }.first
            if scroller?.documentView?.bounds.height ?? 0 > selection.height { break }
            try await Task.sleep(for:.milliseconds(20)); container.layoutSubtreeIfNeeded()
        }
        let scroll = try XCTUnwrap(scroller)
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).bounds.height,selection.height*3)
        XCTAssertLessThan(abs(scroll.contentView.bounds.minY),1)
        let overlay = try bitmap(container)
        let before = try composite(paper:paper,overlay:nil,at:selection,host:hostFrame.size)
        let open = try composite(paper:paper,overlay:overlay,at:selection,host:hostFrame.size)
        scroll.contentView.scroll(to:CGPoint(x:0,y:150))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY,100)
        XCTAssertEqual(panel.frame,global)
        let scrolled = try composite(paper:paper,overlay:bitmap(container),at:selection,host:hostFrame.size)
        let delta = try differences(before,open,area:selection)
        let afterScroll = try differences(open,scrolled,area:selection)
        XCTAssertEqual(delta.outside,0); XCTAssertGreaterThan(delta.inside,Int(selection.width*selection.height*0.8))
        XCTAssertEqual(afterScroll.outside,0); XCTAssertGreaterThan(afterScroll.inside,100)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with:type,location:CGPoint(x:2,y:36),modifierFlags:[],
                timestamp:1,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)))
        }
        XCTAssertNil(panel.contentView); XCTAssertTrue(local.translation.output.isEmpty)
        let closed = try composite(paper:bitmap(background),overlay:nil,at:selection,host:hostFrame.size)
        let restored = try differences(before,closed,area:selection)
        XCTAssertEqual(restored.inside+restored.outside,0)
        let second = controller.presentTranslation(DesktopTranslation(image: crop),in:global,orderFront:false)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:2,
            windowNumber:second.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        XCTAssertTrue(second.performKeyEquivalent(with:escape))
        XCTAssertNil(second.contentView)
        for (name,image) in [("01-original",before),("02-overlay",open),("03-scrolled",scrolled),("04-dismissed",closed)] {
            if let output = try evidenceDirectory() {
                try XCTUnwrap(image.representation(using:.png,properties:[:])).write(to:output.appendingPathComponent(name+".png"))
            }
        }
        let report: [String:Any] = ["host":"离屏 AppKit 窗口与原生面板，合成输入，按生产坐标合成窗口图像",
            "source":"40 行中文排版样本", "viewport":"242 × 133 pt","hostSize":"440 × 260 pt",
            "differentOutside":delta.outside,"differentInside":delta.inside,"differentAfterScrollInside":afterScroll.inside,
            "differentAfterClose":restored.outside+restored.inside,"dismiss":["原生面板点击事件","Esc 按键事件"]]
        try saveReport(report,"overlay.json")
    }

    @MainActor private func descendants(of view:NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of:$0) }
    }
    @MainActor private func bitmap(_ view:NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds,to:rep); return rep
    }
    @MainActor private func composite(paper:NSBitmapImageRep,overlay:NSBitmapImageRep?,at rect:CGRect,host:CGSize) throws -> NSBitmapImageRep {
        let context = try XCTUnwrap(CGContext(data:nil,width:Int(host.width),height:Int(host.height),bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try XCTUnwrap(paper.cgImage),in:CGRect(origin:.zero,size:host))
        if let overlay { context.draw(try XCTUnwrap(overlay.cgImage),in:rect) }
        return NSBitmapImageRep(cgImage:try XCTUnwrap(context.makeImage()))
    }
    private func differences(_ a:NSBitmapImageRep,_ b:NSBitmapImageRep,area:CGRect) throws -> (inside:Int,outside:Int) {
        let left = try XCTUnwrap(a.bitmapData), right = try XCTUnwrap(b.bitmapData)
        let bytes = a.bitsPerPixel / 8
        var inside = 0, outside = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                let i = y*a.bytesPerRow+x*bytes, j = y*b.bytesPerRow+x*bytes
                if (0..<bytes).contains(where:{ left[i+$0] != right[j+$0] }) {
                    if area.contains(CGPoint(x:CGFloat(x)+0.5,y:CGFloat(a.pixelsHigh-y)-0.5)) { inside += 1 }
                    else { outside += 1 }
                }
            }
        }
        return (inside,outside)
    }
    private func evidenceDirectory() throws -> URL? {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_EVIDENCE"] else { return nil }
        let url = URL(fileURLWithPath:path,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true); return url
    }
    private func saveReport(_ values:[String:Any],_ name:String) throws {
        if let output = try evidenceDirectory() {
            try JSONSerialization.data(withJSONObject:values,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent(name))
        }
    }
}
final class SyntheticPaper: NSView {
    static func blankImage() throws -> CGImage {
        let image = NSImage(size: CGSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill(); return true
        }
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(calibratedRed:0.91,green:0.94,blue:0.87,alpha:1).setFill(); bounds.fill()
        ("海岸观察" as NSString).draw(at:CGPoint(x:40,y:207),withAttributes:[.font:NSFont.boldSystemFont(ofSize:24),.foregroundColor:NSColor.black])
        for i in 0..<8 {
            ("A quiet garden overlooks the shore." as NSString).draw(at:CGPoint(x:42,y:181-20*i),
                withAttributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:NSColor.darkGray])
        }
    }
}
