import AppKit
import ApplicationServices
import Foundation
import os
import SwiftUI

/// 滚轮事件的关键字段快照，便于在不依赖真实硬件的环境下做精确判定与单元测试。
struct ScrollWheelEventSample: Equatable, Sendable {
    var isContinuous: Int64 = 0
    var scrollPhase: Int64 = 0
    var momentumPhase: Int64 = 0
    var userData: Int64 = 0
    var deltaAxis1: Int64 = 0
    var pointDeltaAxis1: Int64 = 0
    var fixedPtDeltaAxis1: Int64 = 0
    var deltaAxis2: Int64 = 0
    var pointDeltaAxis2: Int64 = 0
    var fixedPtDeltaAxis2: Int64 = 0
}

/// 独立线程上的全局滚轮拦截器，避免主线程偶发繁忙导致系统超时停用事件钩子。
private final class ScrollTapRunner: @unchecked Sendable {
    private final class CallbackContext {
        let reverseHorizontal: OSAllocatedUnfairLock<Bool>
        var tap: CFMachPort?

        init(reverseHorizontal: Bool) {
            self.reverseHorizontal = OSAllocatedUnfairLock(initialState: reverseHorizontal)
        }
    }

    private let context: CallbackContext
    private let runLoopLock = OSAllocatedUnfairLock<CFRunLoop?>(initialState: nil)
    private var thread: Thread?

    init(reverseHorizontal: Bool) {
        self.context = CallbackContext(reverseHorizontal: reverseHorizontal)
    }

    func setReverseHorizontal(_ enabled: Bool) {
        context.reverseHorizontal.withLock { $0 = enabled }
    }

    func start() -> Bool {
        if thread != nil { return true }
        let ready = DispatchSemaphore(value: 0)
        let started = OSAllocatedUnfairLock(initialState: false)
        let runnerThread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
            let userInfo = Unmanaged.passUnretained(self.context).toOpaque()
            // 优先在硬件输入层拦截，若权限范围受限则回退到当前会话层。
            let tap = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.callback,
                userInfo: userInfo
            ) ?? CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.callback,
                userInfo: userInfo
            )
            guard let tap, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                ready.signal()
                return
            }
            let loop = CFRunLoopGetCurrent()
            self.context.tap = tap
            self.runLoopLock.withLock { $0 = loop }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            started.withLock { $0 = true }
            ready.signal()

            CFRunLoopRun()

            CFRunLoopRemoveSource(loop, source, .commonModes)
            CFRunLoopSourceInvalidate(source)
            CFMachPortInvalidate(tap)
            self.context.tap = nil
            self.runLoopLock.withLock { $0 = nil }
        }
        runnerThread.name = "com.tiwei.puar.mouse-scroll-reverser"
        runnerThread.qualityOfService = .userInteractive
        thread = runnerThread
        runnerThread.start()
        _ = ready.wait(timeout: .now() + .seconds(2))
        let ok = started.withLock { $0 }
        if !ok { thread = nil }
        return ok
    }

    func stop() {
        let loop = runLoopLock.withLock { $0 }
        if let loop {
            CFRunLoopStop(loop)
        }
        thread = nil
    }

    deinit {
        stop()
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let context = Unmanaged<CallbackContext>.fromOpaque(userInfo).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = context.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        if type == .scrollWheel {
            let horizontal = context.reverseHorizontal.withLock { $0 }
            _ = MouseScrollReverser.apply(to: event, reverseHorizontal: horizontal)
        }
        return Unmanaged.passUnretained(event)
    }
}

/// 仅反转外接离散滚轮鼠标的滚动方向，保持触控板与连续手势滚动方向不变。
@MainActor
final class MouseScrollReverser: ObservableObject {
    /// 供长截图自动滚动等内部合成滚轮事件标记，避免被自身反转器再次取反。
    nonisolated static let syntheticEventMarker: Int64 = 0x5055_4152_5343_524C

    static let enabledKey = "input.mouseScrollReverse"
    static let horizontalKey = "input.mouseScrollReverseHorizontal"

    private let defaults: UserDefaults
    private let checkTrusted: () -> Bool
    private let allowSystemTap: Bool
    private var runner: ScrollTapRunner?

    @Published var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            defaults.set(enabled, forKey: Self.enabledKey)
            syncTap()
        }
    }

    @Published var reverseHorizontal: Bool {
        didSet {
            guard oldValue != reverseHorizontal else { return }
            defaults.set(reverseHorizontal, forKey: Self.horizontalKey)
            runner?.setReverseHorizontal(reverseHorizontal)
        }
    }

    @Published private(set) var accessibilityTrusted: Bool
    @Published private(set) var isTapActive = false

    var needsAccessibilityPermission: Bool {
        enabled && !accessibilityTrusted
    }

    init(
        defaults: UserDefaults = .standard,
        isTrusted: (() -> Bool)? = nil,
        allowSystemTap: Bool? = nil
    ) {
        self.defaults = defaults
        let trustCheck = isTrusted ?? { AXIsProcessTrusted() }
        self.checkTrusted = trustCheck
        let runningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.allowSystemTap = allowSystemTap ?? !runningTests
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.reverseHorizontal = defaults.bool(forKey: Self.horizontalKey)
        self.accessibilityTrusted = trustCheck()
        syncTap()
    }

    /// 在应用重新激活、休眠唤醒或权限变化时核对辅助功能授权并按需重建事件钩子。
    func refresh(rebuild: Bool = false) {
        accessibilityTrusted = checkTrusted()
        if rebuild {
            stopTap()
        }
        syncTap()
    }

    func reset() {
        enabled = false
        reverseHorizontal = false
    }

    func shutdown() {
        stopTap()
    }

    private func syncTap() {
        accessibilityTrusted = checkTrusted()
        guard enabled else {
            stopTap()
            return
        }
        guard accessibilityTrusted else {
            stopTap()
            return
        }
        guard allowSystemTap else {
            isTapActive = true
            return
        }
        if let runner {
            runner.setReverseHorizontal(reverseHorizontal)
            isTapActive = true
            return
        }
        let next = ScrollTapRunner(reverseHorizontal: reverseHorizontal)
        if next.start() {
            runner = next
            isTapActive = true
            AppLog.info("Input", "已启动外接鼠标滚轮反转", metadata: ["horizontal": String(reverseHorizontal)])
        } else {
            isTapActive = false
            AppLog.warn("Input", "未能创建鼠标滚轮事件钩子，请检查辅助功能权限")
        }
    }

    private func stopTap() {
        if let runner {
            runner.stop()
            self.runner = nil
            AppLog.info("Input", "已停止外接鼠标滚轮反转")
        }
        isTapActive = false
    }

    /// 仅对非本应用合成、且属于离散滚轮（非连续触控板/手势/惯性）的滚轮事件执行反转。
    nonisolated static func shouldReverse(_ sample: ScrollWheelEventSample) -> Bool {
        guard sample.userData != syntheticEventMarker else { return false }
        return sample.isContinuous == 0 && sample.scrollPhase == 0 && sample.momentumPhase == 0
    }

    nonisolated static func reversed(_ sample: ScrollWheelEventSample, reverseHorizontal: Bool) -> ScrollWheelEventSample {
        guard shouldReverse(sample) else { return sample }
        var output = sample
        output.deltaAxis1 = negateSafely(sample.deltaAxis1)
        output.pointDeltaAxis1 = negateSafely(sample.pointDeltaAxis1)
        output.fixedPtDeltaAxis1 = negateSafely(sample.fixedPtDeltaAxis1)
        if reverseHorizontal {
            output.deltaAxis2 = negateSafely(sample.deltaAxis2)
            output.pointDeltaAxis2 = negateSafely(sample.pointDeltaAxis2)
            output.fixedPtDeltaAxis2 = negateSafely(sample.fixedPtDeltaAxis2)
        }
        return output
    }

    /// 直接对底层 CGEvent 执行就地取反，供事件钩子回调零拷贝调用。
    @discardableResult
    nonisolated static func apply(to event: CGEvent, reverseHorizontal: Bool) -> Bool {
        let sample = ScrollWheelEventSample(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous),
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            userData: event.getIntegerValueField(.eventSourceUserData),
            deltaAxis1: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            pointDeltaAxis1: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            fixedPtDeltaAxis1: event.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1),
            deltaAxis2: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            pointDeltaAxis2: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
            fixedPtDeltaAxis2: event.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis2)
        )
        guard shouldReverse(sample) else { return false }
        let updated = reversed(sample, reverseHorizontal: reverseHorizontal)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: updated.deltaAxis1)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: updated.pointDeltaAxis1)
        event.setIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1, value: updated.fixedPtDeltaAxis1)
        if reverseHorizontal {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: updated.deltaAxis2)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: updated.pointDeltaAxis2)
            event.setIntegerValueField(.scrollWheelEventFixedPtDeltaAxis2, value: updated.fixedPtDeltaAxis2)
        }
        return true
    }

    nonisolated private static func negateSafely(_ value: Int64) -> Int64 {
        value == Int64.min ? Int64.max : -value
    }
}

/// 通用设置页中的“鼠标与滚动”卡片，开启后仅反转外接滚轮鼠标方向，不影响触控板。
struct MouseScrollSettingsCard: View {
    @ObservedObject var reverser: MouseScrollReverser
    let hostWindow: () -> NSWindow?

    var body: some View {
        PreferenceCard("鼠标与滚动") {
            PreferenceSwitch(
                title: "反转外接鼠标滚轮方向",
                detail: "仅反转普通滚轮鼠标的滚动方向，保持触控板自然滚动不变；如同时开启其他滚轮反转软件请先关闭以免抵消。",
                icon: "computermouse",
                enabled: $reverser.enabled
            )
            if reverser.enabled {
                PreferenceRule()
                PreferenceSwitch(
                    title: "同时反转水平滚轮",
                    detail: "适用于带横向滚轮或支持滚轮左右倾斜的鼠标。",
                    enabled: $reverser.reverseHorizontal
                )
            }
            if reverser.needsAccessibilityPermission {
                PreferenceRule()
                HStack(spacing: 8) {
                    Text("开启辅助功能权限后才能拦截并反转外接鼠标滚轮事件。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.warningInk)
                    Spacer()
                    Button("打开辅助功能设置") { PermissionState.openAccessibilitySettings() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .modifier(ObservePermissionChanges(window: hostWindow) {
            reverser.refresh()
        })
    }
}
