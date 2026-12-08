import AppKit
import XCTest
@testable import Shoubian

final class ClipboardPointerPlacementTests: XCTestCase {
    private func fallbackFrame(at point: CGPoint, on screen: CGRect) throws -> CGRect {
        let display = ClipScreen(frame: screen, visible: screen, quartz: screen)
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: point, screens: [display]))
        let panel = anchor.panelFrame(height: 320)
        let arrow = CGRect(x: point.x, y: point.y - 22, width: 17, height: 22)
        XCTAssertTrue(screen.contains(panel))
        XCTAssertFalse(panel.intersects(arrow))
        return panel
    }

    func testDefaultArrowStaysVisibleOnBothSides() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let middle = CGPoint(x: 940, y: 540)
        let nearRight = CGPoint(x: 1400, y: 540)
        let right = try fallbackFrame(at: middle, on: screen)
        let left = try fallbackFrame(at: nearRight, on: screen)
        XCTAssertGreaterThan(right.minX, middle.x)
        XCTAssertLessThan(left.maxX, nearRight.x)
    }

    func testNarrowDisplayClearsArrowBelowAndFlipsAtBottom() throws {
        let screen = CGRect(x: -300, y: 100, width: 300, height: 700)
        let middle = CGPoint(x: -150, y: 500)
        let nearBottom = CGPoint(x: -150, y: 140)
        let below = try fallbackFrame(at: middle, on: screen)
        let above = try fallbackFrame(at: nearBottom, on: screen)
        XCTAssertLessThan(below.maxY, middle.y)
        XCTAssertGreaterThan(above.minY, nearBottom.y)
    }
}
