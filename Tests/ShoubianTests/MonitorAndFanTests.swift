import AppKit
import XCTest
@testable import Shoubian

final class MonitorAndFanTests: XCTestCase {

    // MARK: - AppleSMC 编码解码与代表温度聚合测试

    func testSMCFourCCAndNumericCodecRoundTrip() {
        let keyCode = SMCKeyData.fourCC("F0Ac")
        XCTAssertEqual(SMCKeyData.fourCCString(keyCode), "F0Ac")
        XCTAssertEqual(MemoryLayout<SMCKeyData>.size, 80, "AppleSMC 内核结构体必须严格保持 80 字节 ABI 对齐")

        // 验证 fpe2（Intel 14.2 无符号定点风扇转速）编解码。
        let fpe2Type = SMCKeyData.fourCC("fpe2")
        if let encodedFpe2 = SMCKeyData.encodeNumericValue(2450.0, dataType: fpe2Type, dataSize: 2),
           let decodedFpe2 = SMCKeyData.decodeNumericValue(dataType: fpe2Type, dataSize: 2, bytes: encodedFpe2) {
            XCTAssertEqual(decodedFpe2, 2450.0, accuracy: 0.5)
        } else {
            XCTFail("fpe2 定点数编解码失败")
        }

        // 验证 flt（Apple Silicon IEEE 754 小端单精度浮点转速）编解码。
        let fltType = SMCKeyData.fourCC("flt ")
        if let encodedFlt = SMCKeyData.encodeNumericValue(3120.0, dataType: fltType, dataSize: 4),
           let decodedFlt = SMCKeyData.decodeNumericValue(dataType: fltType, dataSize: 4, bytes: encodedFlt) {
            XCTAssertEqual(decodedFlt, 3120.0, accuracy: 0.1)
        } else {
            XCTFail("flt 浮点数编解码失败")
        }

        // 验证异常温度读数过滤与代表值计算。
        XCTAssertNil(AppleSMC.representativeTemperature(from: [-5.0, 0.0, 180.0]))
        let rep = AppleSMC.representativeTemperature(from: [42.0, 46.0, 50.0, 52.0])
        XCTAssertNotNil(rep)
        if let rep {
            XCTAssertTrue((42.0...52.0).contains(rep))
        }
    }

    // MARK: - 状态栏低功耗默认零唤醒与按需指标切换测试

    @MainActor
    func testStatusBarMetricsDefaultZeroTimerAndOnDemandRendering() {
        let suiteName = "StatusBarMetricsTest." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = SystemMetricsController(defaults: defaults, autoObserveSystemPower: false)
        XCTAssertTrue(controller.enabled)
        XCTAssertEqual(controller.selectedMetrics, [.logo], "默认仅启用 Logo，保持零后台采样定时器")
        XCTAssertFalse(controller.isSamplingTimerActive, "未勾选实时硬件指标时不应启动后台定时器")

        // 勾选 CPU 占用、内存占用与网速后，应按需激活定时器并生成双行渲染图。
        controller.toggleMetric(.cpuUsage)
        controller.toggleMetric(.memoryUsage)
        controller.toggleMetric(.networkSpeed)
        XCTAssertTrue(controller.hasRealtimeSelectedMetrics)
        XCTAssertTrue(controller.isSamplingTimerActive)

        // 验证系统进入休眠/息屏时立即挂起采样定时器（零唤醒）。
        controller.setSystemSleeping(true)
        XCTAssertFalse(controller.isSamplingTimerActive, "息屏或系统休眠期间必须立即挂起定时器实现零唤醒")
        controller.setSystemSleeping(false)
        XCTAssertTrue(controller.isSamplingTimerActive, "唤醒后自动恢复按需采样")

        // 验证「打开主界面时显示状态栏」策略联动。
        controller.showWhenMainOpen = false
        controller.setMainWindowVisible(true)
        XCTAssertFalse(controller.isStatusItemEffectivelyVisible)
        XCTAssertFalse(controller.isSamplingTimerActive, "状态栏隐藏期间亦自动暂停后台采样")
        controller.setMainWindowVisible(false)
        XCTAssertTrue(controller.isStatusItemEffectivelyVisible)

        let image = controller.renderSnapshot.renderStatusBarImage()
        XCTAssertGreaterThan(image.size.width, 60)
        XCTAssertTrue(image.isTemplate)
    }

    // MARK: - 风扇三档预设与高温系统调度优先保护测试

    func testFanControlModesLowTempBoostAndHighTempSystemPriorityOverride() {
        let sampleFans = [
            FanHardwareUnit(index: 0, currentRPM: 1300, minRPM: 1200, maxRPM: 5200, manualMode: false),
            FanHardwareUnit(index: 1, currentRPM: 1350, minRPM: 1200, maxRPM: 5400, manualMode: false)
        ]

        // 1. 安静模式：释放手动控制，交由系统原生静音基准。
        let quietResult = FanControlManager.computeCommand(
            mode: .quiet,
            fans: sampleFans,
            cpuTemperature: 46.0,
            smartMinimumBoostPercent: 50
        )
        XCTAssertFalse(quietResult.thermalOverride)
        XCTAssertFalse(quietResult.command.manual)

        // 2. 智能模式（低温 44°C，风扇原转速较低）：允许按用户增强比例积极提速带走热量以释放性能。
        let smartLowResult = FanControlManager.computeCommand(
            mode: .smart,
            fans: sampleFans,
            cpuTemperature: 44.0,
            smartMinimumBoostPercent: 50
        )
        XCTAssertFalse(smartLowResult.thermalOverride)
        XCTAssertTrue(smartLowResult.command.manual)
        let fan0SmartRPM = smartLowResult.command.targetRPMByIndex[0] ?? 0
        XCTAssertGreaterThanOrEqual(fan0SmartRPM, 3000, "智能模式在 50% 低温提速下应将风扇转速抬升至中段")
        XCTAssertLessThanOrEqual(fan0SmartRPM, 5200)

        // 3. 只升不降保护：若系统当前风扇实际转速已高达 4800 RPM，智能模式绝不压低转速。
        let alreadyFastFans = [
            FanHardwareUnit(index: 0, currentRPM: 4800, minRPM: 1200, maxRPM: 5200, manualMode: false)
        ]
        let noThrottleResult = FanControlManager.computeCommand(
            mode: .smart,
            fans: alreadyFastFans,
            cpuTemperature: 44.0,
            smartMinimumBoostPercent: 35
        )
        XCTAssertGreaterThanOrEqual(noThrottleResult.command.targetRPMByIndex[0] ?? 0, 4800)

        // 4. 狂暴模式：直接拉满所有风扇硬件最高安全转速。
        let turboResult = FanControlManager.computeCommand(
            mode: .turbo,
            fans: sampleFans,
            cpuTemperature: 50.0
        )
        XCTAssertTrue(turboResult.command.manual)
        XCTAssertEqual(turboResult.command.targetRPMByIndex[0], 5200)
        XCTAssertEqual(turboResult.command.targetRPMByIndex[1], 5400)

        // 5. 高温系统调度优先保护（>= 88°C 触发，回落至 < 80°C 之前保持保护迟滞）。
        let hotResult = FanControlManager.computeCommand(
            mode: .smart,
            fans: sampleFans,
            cpuTemperature: 89.5,
            smartMinimumBoostPercent: 40,
            previousThermalOverride: false
        )
        XCTAssertTrue(hotResult.thermalOverride, "CPU >= 88°C 时必须触发高温保护")

        let hysteresisHold = FanControlManager.computeCommand(
            mode: .smart,
            fans: sampleFans,
            cpuTemperature: 83.0,
            smartMinimumBoostPercent: 40,
            previousThermalOverride: true
        )
        XCTAssertTrue(hysteresisHold.thermalOverride, "温度尚未降到 80°C 以下时应维持高温保护防抖")

        let cooledResult = FanControlManager.computeCommand(
            mode: .smart,
            fans: sampleFans,
            cpuTemperature: 76.0,
            smartMinimumBoostPercent: 40,
            previousThermalOverride: true
        )
        XCTAssertFalse(cooledResult.thermalOverride, "温度降至 80°C 以下后平稳解除高温保护")
    }
}
