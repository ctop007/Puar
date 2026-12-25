import AppKit
import XCTest
@testable import Shoubian

@MainActor
final class MouseScrollReverserTests: XCTestCase {
    func testDiscreteMouseScrollReversesWithoutAffectingTrackpad() {
        let mouse = ScrollWheelEventSample(
            isContinuous: 0,
            scrollPhase: 0,
            momentumPhase: 0,
            userData: 0,
            deltaAxis1: 3,
            pointDeltaAxis1: 30,
            fixedPtDeltaAxis1: 196_608,
            deltaAxis2: -2,
            pointDeltaAxis2: -20,
            fixedPtDeltaAxis2: -131_072
        )
        XCTAssertTrue(MouseScrollReverser.shouldReverse(mouse))

        let verticalOnly = MouseScrollReverser.reversed(mouse, reverseHorizontal: false)
        XCTAssertEqual(verticalOnly.deltaAxis1, -3)
        XCTAssertEqual(verticalOnly.pointDeltaAxis1, -30)
        XCTAssertEqual(verticalOnly.fixedPtDeltaAxis1, -196_608)
        XCTAssertEqual(verticalOnly.deltaAxis2, -2)
        XCTAssertEqual(verticalOnly.pointDeltaAxis2, -20)
        XCTAssertEqual(verticalOnly.fixedPtDeltaAxis2, -131_072)

        let bothAxes = MouseScrollReverser.reversed(mouse, reverseHorizontal: true)
        XCTAssertEqual(bothAxes.deltaAxis1, -3)
        XCTAssertEqual(bothAxes.deltaAxis2, 2)
        XCTAssertEqual(bothAxes.pointDeltaAxis2, 20)
        XCTAssertEqual(bothAxes.fixedPtDeltaAxis2, 131_072)

        // 触控板连续滚动、手势滚动与惯性滚动必须保持原方向。
        let trackpadContinuous = ScrollWheelEventSample(isContinuous: 1, deltaAxis1: 5, pointDeltaAxis1: 12)
        XCTAssertFalse(MouseScrollReverser.shouldReverse(trackpadContinuous))
        XCTAssertEqual(MouseScrollReverser.reversed(trackpadContinuous, reverseHorizontal: true), trackpadContinuous)

        let trackpadPhase = ScrollWheelEventSample(isContinuous: 0, scrollPhase: 2, deltaAxis1: 4)
        XCTAssertFalse(MouseScrollReverser.shouldReverse(trackpadPhase))

        let trackpadMomentum = ScrollWheelEventSample(isContinuous: 0, momentumPhase: 2, deltaAxis1: 4)
        XCTAssertFalse(MouseScrollReverser.shouldReverse(trackpadMomentum))
    }

    func testSyntheticAutoScrollEventIsBypassedAndMinIntDoesNotOverflow() throws {
        let synthetic = try XCTUnwrap(ScrollCaptureSession.makeSyntheticScrollEvent(deltaPixels: 96))
        XCTAssertEqual(synthetic.getIntegerValueField(.eventSourceUserData), MouseScrollReverser.syntheticEventMarker)
        XCTAssertFalse(MouseScrollReverser.apply(to: synthetic, reverseHorizontal: true))
        XCTAssertEqual(synthetic.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -96)

        let extreme = ScrollWheelEventSample(
            isContinuous: 0,
            deltaAxis1: Int64.min,
            pointDeltaAxis1: Int64.min,
            fixedPtDeltaAxis1: Int64.min
        )
        let safe = MouseScrollReverser.reversed(extreme, reverseHorizontal: false)
        XCTAssertEqual(safe.deltaAxis1, Int64.max)
        XCTAssertEqual(safe.pointDeltaAxis1, Int64.max)
        XCTAssertEqual(safe.fixedPtDeltaAxis1, Int64.max)
    }

    func testRealCGEventScrollWheelMutation() throws {
        let source = try XCTUnwrap(CGEventSource(stateID: .privateState))
        let mouseEvent = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 2,
            wheel1: 4,
            wheel2: -1,
            wheel3: 0
        ))
        XCTAssertEqual(mouseEvent.getIntegerValueField(.scrollWheelEventIsContinuous), 0)
        XCTAssertTrue(MouseScrollReverser.apply(to: mouseEvent, reverseHorizontal: true))
        XCTAssertEqual(mouseEvent.getIntegerValueField(.scrollWheelEventDeltaAxis1), -4)
        XCTAssertEqual(mouseEvent.getIntegerValueField(.scrollWheelEventDeltaAxis2), 1)

        let trackpadEvent = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 1,
            wheel1: 18,
            wheel2: 0,
            wheel3: 0
        ))
        trackpadEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        XCTAssertFalse(MouseScrollReverser.apply(to: trackpadEvent, reverseHorizontal: true))
        XCTAssertEqual(trackpadEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 18)
    }

    func testPreferencesPersistencePermissionRefreshAndSearchKeywords() {
        let suiteName = "MouseScrollReverserTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var trusted = false
        let reverser = MouseScrollReverser(defaults: defaults, isTrusted: { trusted }, allowSystemTap: false)
        XCTAssertFalse(reverser.enabled)
        XCTAssertFalse(reverser.needsAccessibilityPermission)
        XCTAssertFalse(reverser.isTapActive)

        reverser.enabled = true
        XCTAssertTrue(defaults.bool(forKey: MouseScrollReverser.enabledKey))
        XCTAssertTrue(reverser.needsAccessibilityPermission)
        XCTAssertFalse(reverser.isTapActive)

        trusted = true
        reverser.refresh()
        XCTAssertFalse(reverser.needsAccessibilityPermission)
        XCTAssertTrue(reverser.isTapActive)

        reverser.reverseHorizontal = true
        XCTAssertTrue(defaults.bool(forKey: MouseScrollReverser.horizontalKey))

        // 重置偏好后关闭开关并停止事件钩子。
        reverser.reset()
        XCTAssertFalse(reverser.enabled)
        XCTAssertFalse(reverser.reverseHorizontal)
        XCTAssertFalse(reverser.isTapActive)

        // 设置页搜索能够定位到通用页。
        XCTAssertEqual(PreferencePage.matching("鼠标 滚轮 反转").first, .general)
        XCTAssertEqual(PreferencePage.matching("触控板 自然滚动").first, .general)
    }
}
