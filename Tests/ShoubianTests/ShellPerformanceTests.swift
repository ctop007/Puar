import AppKit
import QuartzCore
import SwiftUI
import XCTest
@testable import Shoubian

/// Explicit performance probes. They open real panels and keep the process alive for recovery sampling.
@MainActor private final class NextRefresh: NSObject {
    private var link: CADisplayLink?
    private var completion: (() -> Void)?
    func wait(on screen:NSScreen) async {
        await withCheckedContinuation { c in
            completion = { c.resume() }
            let link = screen.displayLink(target:self,selector:#selector(fire))
            self.link = link; link.add(to:.main,forMode:.common)
        }
    }
    @objc private func fire() {
        link?.invalidate(); link = nil
        let done = completion; completion = nil; done?()
    }
}

final class ShellPerformanceTests: XCTestCase {
    private var enabled:Bool { ProcessInfo.processInfo.environment["SHOUBIAN_PERFORMANCE"] == "1" }
    private func footprint() throws -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.size)
        let words = Int(count)
        let status = withUnsafeMutablePointer(to:&info) { ptr in
            ptr.withMemoryRebound(to:integer_t.self,capacity:words) { task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count) }
        }
        guard status == KERN_SUCCESS else { throw CocoaError(.featureUnsupported) }
        return Double(info.phys_footprint)/1_048_576
    }
    private func summary(_ values:[Double]) -> [String:Any] {
        let sorted = values.sorted()
        return ["count":values.count,"medianMs":sorted[(values.count-1)/2],"p95Ms":sorted[Int(ceil(Double(values.count)*0.95))-1],"ms":values]
    }
    private func report(_ data:[String:Any],name:String) throws {
        guard let out = ProcessInfo.processInfo.environment["SHOUBIAN_PERFORMANCE_DIR"] else { return }
        let path = URL(fileURLWithPath:out,isDirectory:true)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:data,options:[.prettyPrinted,.sortedKeys]).write(to:path.appendingPathComponent(name+".json"))
    }
    @MainActor func testMenuVisibleFirstRefresh30Times() async throws {
        guard enabled else { throw XCTSkip("设置 SHOUBIAN_PERFORMANCE=1 运行可见窗口性能测试") }
        _ = NSApplication.shared
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        let app = AppDelegate(), menu = MenuPanel(); menu.app = app
        defer { menu.close(restore:false); app.shortcuts.shutdown() }
        let desk = OrganizerController(database:temp.appendingPathComponent("fixture.sqlite"))
        for i in 1...3 { XCTAssertTrue(desk.save(DeskItem(kind:.todo,title:"合成待办 " + String(i)))) }
        let refresh = NextRefresh()
        var latency = [Double](), commit = [Double]()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var resolution = "", scale:CGFloat = 0, maximumFPS = 0
        for i in 0...30 {
            let start = CACurrentMediaTime()
            menu.toggle(nil,deskSource:desk)
            let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? ToolboxPanel }.first(where:{ $0.isVisible }))
            panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded(); CATransaction.flush()
            let flushed = (CACurrentMediaTime()-start)*1000
            let screen = try XCTUnwrap(panel.screen)
            await refresh.wait(on:screen)
            let elapsed = (CACurrentMediaTime()-start)*1000
            XCTAssertTrue(panel.isVisible); XCTAssertFalse(panel.isKeyWindow)
            menu.close(restore:false)
            if i > 0 { latency.append(elapsed); commit.append(flushed) }
            resolution = "\(Int(screen.frame.width)) × \(Int(screen.frame.height)) pt"
            scale = screen.backingScaleFactor; maximumFPS = screen.maximumFramesPerSecond
            try await Task.sleep(for:.milliseconds(70))
        }
        try report(["system":ProcessInfo.processInfo.operatingSystemVersionString,"scale":scale,"display":resolution,"maximumFPS":maximumFPS,
            "fixture":"Release 优化的 XCTest 宿主。9 个工具、3 项隔离待办。一次预热，再打开/关闭 30 次。",
            "measurement":"菜单 toggle 开始至首次布局提交后 NSScreen.displayLink 的下一次回调。以屏幕刷新为界，未拍摄硬件面板。",
            "frontmostUnchanged":NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
            "layoutCommit":summary(commit),"nextDisplayRefresh":summary(latency)],name:"menu-performance")
    }
    @MainActor func testSelectionFromReadySnapshotToFirstInteractiveFrame30Times() async throws {
        guard enabled else { throw XCTSkip("设置 SHOUBIAN_PERFORMANCE=1 运行合成桌面选区性能测试") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main), refresh = NextRefresh()
        let area = screen.visibleFrame
        let frame = CGRect(x:area.midX-480,y:area.midY-270,width:960,height:540)
        let cg = try XCTUnwrap(CGContext(data:nil,width:1920,height:1080,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(CGColor(red:0.29,green:0.36,blue:0.4,alpha:1)); cg.fill(CGRect(x:0,y:0,width:1920,height:1080))
        for i in 0..<12 {
            cg.setFillColor(CGColor(gray:0.8,alpha:1))
            let lineY = CGFloat(900 - 50 * i)
            let lineWidth = CGFloat(420 + 90 * (i % 3))
            cg.fill(CGRect(x: 80, y: lineY, width: lineWidth, height: 4))
        }
        let image = try XCTUnwrap(cg.makeImage())
        let frozen = NSImage(cgImage:image,size:frame.size)
        // Keep the fixture visible between measurements. No desktop pixels are read.
        let stable = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        stable.isReleasedWhenClosed = false; stable.hasShadow = false; stable.level = .floating; stable.hidesOnDeactivate = false
        stable.contentView = RegionSelector(frame:CGRect(origin:.zero,size:frame.size),backdrop:frozen,scale:2,direct:false)
        stable.orderFrontRegardless()
        let controller = CaptureController(); defer { controller.shutdown(); stable.close() }
        var times = [Double](), commits = [Double]()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for i in 0...30 {
            let start = CACurrentMediaTime()
            let p = controller.showSelector(on:screen,frame:frame,image:image,direct:false)
            p.contentView?.layoutSubtreeIfNeeded(); p.displayIfNeeded(); CATransaction.flush()
            let commit = (CACurrentMediaTime()-start)*1000
            await refresh.wait(on:screen)
            let elapsed = (CACurrentMediaTime()-start)*1000
            XCTAssertTrue(p.isVisible); XCTAssertTrue(p.firstResponder is RegionSelector)
            let result = try XCTUnwrap(p.contentView as? RegionSelector)
            result.escape(); XCTAssertNil(p.contentView)
            if i>0 { commits.append(commit); times.append(elapsed) }
            try await Task.sleep(for:.milliseconds(50))
        }
        try report(["system":ProcessInfo.processInfo.operatingSystemVersionString,
            "fixture":"独立 960 × 540 pt 合成桌面及 1920 × 1080 像素输入。Release XCTest，1 次预热，30 次原生 NSPanel 出窗。",
            "measurement":"快照已就绪，调用生产 showSelector 起算；面板拥有 RegionSelector 首响应者，提交布局后的下一次 NSScreen.displayLink 回调止。未计入快捷键分派、屏幕授权或 SCK 抓帧。",
            "screenSize":"\(Int(screen.frame.width)) × \(Int(screen.frame.height)) pt","scale":screen.backingScaleFactor,"maximumFPS":screen.maximumFramesPerSecond,
            "frontmostUnchanged":NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
            "commit":summary(commits),"nextInteractiveRefresh":summary(times)],name:"capture-selector-performance")
    }
    @MainActor func test1080pOCRAndOverlayFootprintAfter60Seconds() async throws {
        guard enabled else { throw XCTSkip("设置 SHOUBIAN_PERFORMANCE=1 运行 30 轮 OCR 与 60 秒回落测试") }
        _ = NSApplication.shared
        let w = 1920, h = 1080
        let cg = try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(CGColor(gray:1,alpha:1)); cg.fill(CGRect(x:0,y:0,width:w,height:h))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext:cg,flipped:false)
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:29),.foregroundColor:NSColor.black]
        for i in 0..<7 {
            ("Coastal notes \(i+1): the garden after rain." as NSString).draw(at:CGPoint(x:80,y:900-i*99),withAttributes:attrs)
            ("潮池观察 \(i+1)  海水退去后，岸边的小鱼露出来了。" as NSString).draw(at:CGPoint(x:965,y:900-i*99),withAttributes:attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = try XCTUnwrap(cg.makeImage())
        let ctrl = CaptureController(); defer { ctrl.shutdown() }
        var times = [Double](), physical = [Double](), states = [String:Int]()
        var baseline:Double = 0, warmup:Double = 0, cold:Double = 0
        for i in 0...30 {
            let start = CACurrentMediaTime()
            let blocks = try await CaptureOCR.recognize(image)
            let ms = (CACurrentMediaTime()-start)*1000
            XCTAssertTrue(blocks.contains(where:{ $0.text.localizedCaseInsensitiveContains("garden") }))
            XCTAssertTrue(blocks.contains(where: { $0.text.replacingOccurrences(of: " ", with: "").contains("潮池观察") }))
            let session = DesktopTranslation(image: image)
            let panel = ctrl.presentTranslation(session,in:CGRect(x:0,y:0,width:960,height:540),orderFront:false)
            // Measure local OCR and overlay rendering without billing a translation service.
            session.translation.run(blocks,source:.english,target:.english)
            let phase = session.translation.phase
            states[String(describing:phase),default:0] += 1
            panel.contentView?.layoutSubtreeIfNeeded(); panel.contentView?.displayIfNeeded()
            panel.escape?()
            XCTAssertNil(panel.contentView); XCTAssertTrue(session.translation.output.isEmpty)
            try await Task.sleep(for:.milliseconds(80))
            if i == 0 {
                cold = ms; warmup = try footprint()
                try await Task.sleep(for:.seconds(60))
                baseline = try footprint()
            } else { times.append(ms); physical.append(try footprint()) }
        }
        let atEnd = try footprint()
        try await Task.sleep(for:.seconds(60))
        let after = try footprint()
        try report(["system":ProcessInfo.processInfo.operatingSystemVersionString,
            "fixture":"Release 优化 XCTest 自身；1920 × 1080 的两栏、14 行中英合成图。真实 Vision OCR，原生翻译面板离屏创建与关闭，未截桌面。",
            "scope":"本测试进程首次 OCR 单列，系统模型缓存未清除。预热后和最后一次关闭后各等待 60 秒。系统 OCR 服务及 WindowServer 未计入本进程。",
            "postWarmupMiB":warmup,"coldOCRMs":cold,"warmOCR":summary(times),"languageStatesIncludingWarmup":states,
            "baselineMiB":baseline,"eachCycleMiB":physical,"endMiB":atEnd,"after60sMiB":after,"delta60sMiB":after-baseline],
            name:"capture-performance")
    }
}
