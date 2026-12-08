import AppKit
import SwiftUI
import XCTest
import Vision
@testable import Shoubian

final class OrganizerWorkflowTests: XCTestCase {
    @MainActor func testExpandIllustratedNoteThenFollowItsBacklinkInWorkspace() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desk = OrganizerController(database: root.appendingPathComponent("desk.sqlite"))
        let palette = NSImage(size: NSSize(width: 400, height: 90), flipped: false) { rect in
            let inks = [NSColor(red: 0.12, green: 0.34, blue: 0.30, alpha: 1),
                        NSColor(red: 0.55, green: 0.70, blue: 0.57, alpha: 1),
                        NSColor(red: 0.90, green: 0.85, blue: 0.69, alpha: 1),
                        NSColor(red: 0.79, green: 0.43, blue: 0.32, alpha: 1)]
            for (index, color) in inks.enumerated() {
                color.setFill()
                NSRect(x: CGFloat(index) * 100, y: 0, width: 100, height: rect.height).fill()
            }
            return true
        }
        var note = DeskItem(kind: .note, title: "春季刊 · 封面校样", tags: ["春季刊"])
        let bytes = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(palette.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let key = try DeskMarkdown.addImage(bytes, to: &note)
        note.body = "## 印前配色\n\n![四色校样](\(key))\n\n采用 **松绿** 做主色，砖红用于页码。\n\n- 检查小字号的反白效果\n- 留出 3 mm 出血"
        XCTAssertTrue(desk.save(note))
        let today = try XCTUnwrap(Calendar.current.date(bySettingHour: 10, minute: 30, second: 0, of: Date()))
        let task = DeskItem(kind: .todo, title: "确认春季刊封面", body: "和印厂核对最后一轮校样。", scheduled: today,
                            tags: ["编辑", "春季刊"], noteIDs: [note.id])
        for item in [task, DeskItem(kind: .todo, title: "校对目录和页码", scheduled: today.addingTimeInterval(7200), tags: ["编辑"]),
                     DeskItem(kind: .todo, title: "交付印刷文件", scheduled: Calendar.current.date(byAdding: .day, value: 1, to: today)),
                     DeskItem(kind: .todo, title: "整理下一期选题")] { XCTAssertTrue(desk.save(item)) }
        let app = AppDelegate(organizer: desk)
        XCTAssertTrue(app.navigate(to: .organizer))
        desk.selection = task.id
        let size = NSSize(width: 960, height: 600)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: WorkspaceView(app: app).environment(\.locale, Locale(identifier: "zh_CN")))
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(size)
        func settle() async throws {
            for _ in 0..<4 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(35)) }
        }
        // Click the text that the native window actually rendered. This also
        // catches clipped links and disclosure rows with an undersized hit area.
        func press(_ title: String) throws {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
            func normalized(_ value: String) -> String { value.filter { $0.isLetter || $0.isNumber } }
            let line = try XCTUnwrap(request.results?.first { line in
                let label = line.topCandidates(1).first?.string ?? ""
                return normalized(label).contains(normalized(title)) && line.boundingBox.midX > 0.5
            }, "找不到可见控件「" + title + "」")
            let point = NSPoint(x: line.boundingBox.midX * size.width, y: line.boundingBox.midY * size.height)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
        }
        func snapshot(_ name: String) throws {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let path = ProcessInfo.processInfo.environment["SHOUBIAN_ORGANIZER_IMAGES"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
            }
        }
        window.makeKeyAndOrderFront(nil)
        try await settle()
        try press(note.title)
        try await settle()
        try snapshot("待办时间轴")
        try press("打开笔记")
        try await settle()
        XCTAssertEqual(desk.section, "笔记")
        XCTAssertEqual(desk.selection, note.id)
        try snapshot("图文笔记")
        try press(task.title)
        try await settle()
        XCTAssertEqual(desk.section, "待办")
        XCTAssertEqual(desk.selection, task.id)
    }
}
