import AppKit
import XCTest
@testable import Shoubian

final class MonitorAndFanTests: XCTestCase {

    // ── AppleSMC 只读数值解码与代表温度聚合测试 ──

    func testSMCFourCCReadOnlyNumericDecodeAndTemperatureAggregation() {
        let keyCode = SMCKeyData.fourCC("F0Ac")
        XCTAssertEqual(SMCKeyData.fourCCString(keyCode), "F0Ac")
        XCTAssertEqual(MemoryLayout<SMCKeyData>.size, 80, "AppleSMC 内核结构体必须严格保持 80 字节 ABI 对齐")

        // 验证 fpe2（Intel 14.2 无符号定点风扇转速）只读解码。
        let fpe2Type = SMCKeyData.fourCC("fpe2")
        let rawFpe2Value = UInt16((2450.0 * 4.0).rounded())
        let fpe2Bytes: [UInt8] = [UInt8((rawFpe2Value >> 8) & 0xFF), UInt8(rawFpe2Value & 0xFF)]
        if let decodedFpe2 = SMCKeyData.decodeNumericValue(dataType: fpe2Type, dataSize: 2, bytes: fpe2Bytes) {
            XCTAssertEqual(decodedFpe2, 2450.0, accuracy: 0.5)
        } else {
            XCTFail("fpe2 定点数解码失败")
        }

        // 验证 flt（Apple Silicon IEEE 754 小端单精度浮点传感器/转速）只读解码。
        let fltType = SMCKeyData.fourCC("flt ")
        let fltBits = Float(3120.0).bitPattern
        let fltBytes: [UInt8] = [
            UInt8(fltBits & 0xFF),
            UInt8((fltBits >> 8) & 0xFF),
            UInt8((fltBits >> 16) & 0xFF),
            UInt8((fltBits >> 24) & 0xFF)
        ]
        if let decodedFlt = SMCKeyData.decodeNumericValue(dataType: fltType, dataSize: 4, bytes: fltBytes) {
            XCTAssertEqual(decodedFlt, 3120.0, accuracy: 0.1)
        } else {
            XCTFail("flt 浮点数解码失败")
        }

        // 验证异常温度读数过滤与全传感器算术均值计算（对齐 Lemon / Stats 口径）。
        XCTAssertNil(AppleSMC.representativeTemperature(from: [-5.0, 0.0, 20.0, 110.0, 180.0]))
        let rep = AppleSMC.representativeTemperature(from: [42.0, 46.0, 50.0, 52.0])
        XCTAssertNotNil(rep)
        if let rep {
            XCTAssertEqual(rep, 47.5, accuracy: 0.05)
        }

        // 验证各代芯片 SMC 温度键严格分代隔离，防止 M3 误命中 M1/M2 的 Tp05 / Tp0D 单点虚拟热点键。
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M1"), .m1Base)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M1 Max"), .m1ProMaxUltra)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M2 Pro"), .m2Family)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M3 Pro"), .m3Family)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M4 Max"), .m4Family)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M5"), .m5Family)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Intel(R) Core(TM) i9-9980HK"), .intel)
        XCTAssertEqual(AppleSMC.detectCPUThermalGeneration(fromBrandString: "Apple M6 Pro"), .otherAppleSilicon)

        let m3Keys = AppleSMC.smcTemperatureKeys(for: .m3Family)
        XCTAssertFalse(m3Keys.contains("Tp05"), "M3 代际不得混入 M1/M2 的 Tp05 单核虚拟峰值偏移键")
        XCTAssertFalse(m3Keys.contains("Tp0D"), "M3 代际不得混入 M1/M2 的 Tp0D 单核虚拟峰值偏移键")
        XCTAssertTrue(m3Keys.contains("Te05") && m3Keys.contains("Tf14"))

        if let hostTemp = AppleSMC.shared.readCPUTemperature() {
            XCTAssertTrue(hostTemp > 20.0 && hostTemp < 110.0)
        }
        if let hostFanRPM = AppleSMC.shared.readPrimaryFanRPM() {
            XCTAssertGreaterThanOrEqual(hostFanRPM, 0)
        }
    }

    // ── 状态栏 8 项指标完整保留与低功耗默认零唤醒测试 ──

    @MainActor
    func testStatusBarMetricsRetainsAllEightKindsAndDefaultZeroTimer() {
        XCTAssertEqual(
            Set(StatusBarMetricKind.allCases),
            [.logo, .cpuUsage, .gpuUsage, .memoryUsage, .diskUsage, .cpuTemperature, .fanSpeed, .networkSpeed],
            "状态栏 8 项实时指标（含温度与风扇只读转速）必须完整保留"
        )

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

        // 勾选 CPU 占用、CPU 温度、风扇转速与网速后，应按需激活定时器并生成双行渲染图。
        controller.toggleMetric(.cpuUsage)
        controller.toggleMetric(.cpuTemperature)
        controller.toggleMetric(.fanSpeed)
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
        XCTAssertGreaterThan(image.size.width, 80)
        XCTAssertTrue(image.isTemplate)
    }

    // ── 验证工作台与功能模块已彻底移除「风扇与散热」入口 ──

    @MainActor
    func testWorkspaceAndModulesDoNotExposeFanControlFeature() {
        let app = AppDelegate()
        defer { app.shortcuts.shutdown() }

        XCTAssertFalse(app.modules.contains("风扇与散热"), "模块列表中不应再包含风扇与散热")
        XCTAssertFalse(WorkspacePage.allCases.map(\.rawValue).contains("风扇与散热"), "工作台侧边栏不应再包含风扇与散热")
        XCTAssertFalse(ToolAction.allCases.map(\.rawValue).contains("fanControl"), "工具动作与快捷键列表中不应再包含 fanControl")
    }
}
