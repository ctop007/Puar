import AppKit
import Darwin
import Foundation

// ── 风扇三档温控预设与特权命令契约 ──

/// 散热风扇三档预设控制模式。
enum FanPresetMode: String, CaseIterable, Codable, Identifiable, Sendable {
    /// 安静模式：释放手动控制，交还 macOS 硬件原生静音基准调度。
    case quiet = "quiet"
    /// 智能模式：在中低温区间沿平滑 S 曲线积极提前提速带走积热，高温由系统最高优保护。
    case smart = "smart"
    /// 狂暴模式：直接拉满全部风扇硬件最高安全转速，释放极限持续性能。
    case turbo = "turbo"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quiet: "安静模式"
        case .smart: "智能模式"
        case .turbo: "狂暴模式"
        }
    }

    /// 供菜单栏紧凑胶囊使用的双字短标题。
    var shortTitle: String {
        switch self {
        case .quiet: "安静"
        case .smart: "智能"
        case .turbo: "狂暴"
        }
    }

    var subtitle: String {
        switch self {
        case .quiet: "交还系统静音温控基准，日常轻办公零风噪打扰"
        case .smart: "35°C~78°C 平滑提前拉升转速，抑制积热降频且高温自动满速保护"
        case .turbo: "拉满硬件 100% 最高安全转速，适合重度编译、渲染与本地推理"
        }
    }

    var symbol: String {
        switch self {
        case .quiet: "leaf"
        case .smart: "cpu"
        case .turbo: "flame.fill"
        }
    }
}

/// 发送给特权守护进程执行的风扇硬件控制指令。
struct FanPrivilegedCommand: Codable, Equatable, Sendable {
    var manual: Bool
    var targetRPMByIndex: [Int: Int]

    init(manual: Bool, targetRPMByIndex: [Int: Int] = [:]) {
        self.manual = manual
        self.targetRPMByIndex = targetRPMByIndex
    }
}

// ── 风扇智能温控与安全护栏总管理器 ──

/// 管理本机风扇实时状态、三档温控预设、低温性能释放曲线及 88°C 高温系统优先保护的控制器。
@MainActor
final class FanControlManager: ObservableObject {
    static let shared = FanControlManager()

    /// 触发高温系统调度最高优接管的进入阈值（°C）。
    nonisolated static let highTempOverrideEnterCelsius: Double = 88.0
    /// 解除高温接管状态的回落阈值（°C，含 8°C 迟滞防抖区间）。
    nonisolated static let highTempOverrideExitCelsius: Double = 80.0
    /// 智能模式提前主动散热曲线起点温度（°C）。
    nonisolated static let smartCurveStartCelsius: Double = 35.0
    /// 智能模式拉满最高安全转速的满载温度（°C）。
    nonisolated static let smartCurveFullCelsius: Double = 78.0

    /// 注入的特权写入执行器（由主控连接 `RelayHelperClient` 或在测试中注入 Mock）。
    var privilegedExecutor: (@Sendable (FanPrivilegedCommand) async throws -> Void)?

    /// 查询免密特权服务是否已安装并就绪的钩子。
    var isPrivilegedHelperReady: (() -> Bool)?

    /// 一键安装或唤醒免密特权服务的异步钩子。
    var installPrivilegedHelper: (() async throws -> Void)?

    /// 可选的硬件状态读取钩子（默认直连 `AppleSMC.shared`，方便单元测试注入模拟温度与风扇数据）。
    var hardwareSnapshotProvider: (@Sendable () -> (temperature: Double?, fans: [FanHardwareUnit]))?

    /// 本机各风扇实时转速与边界状态。
    @Published private(set) var fans: [FanHardwareUnit] = []

    /// 当前代表性 CPU 核心温度（°C）。
    @Published private(set) var cpuTemperature: Double?

    /// 当前激活的风扇温控档位（默认 `.quiet` 安静模式）。
    @Published var mode: FanPresetMode = .quiet {
        didSet {
            guard !suppressModeObserver, mode != oldValue else { return }
            handleModeChanged(from: oldValue, to: mode)
        }
    }

    /// 智能模式下的低温最低提速目标百分比（有效范围 `25%...100%`，默认 `45%`）。
    @Published var smartMinimumBoostPercent: Double {
        didSet {
            let clamped = min(100.0, max(25.0, smartMinimumBoostPercent))
            if abs(clamped - smartMinimumBoostPercent) > 0.001 {
                smartMinimumBoostPercent = clamped
                return
            }
            guard abs(smartMinimumBoostPercent - oldValue) > 0.001 else { return }
            defaults.set(smartMinimumBoostPercent, forKey: keyPrefix + "smartMinimumBoostPercent")
            if mode == .smart {
                scheduleImmediateEvaluation(forceSend: false)
            }
        }
    }

    /// 当前是否处于 ≥ 88°C 高温保护接管状态。
    @Published private(set) var thermalOverrideActive = false

    /// 当前是否正在与 macOS `thermalmonitord` 进行 `Ftst` 解锁握手（M3/M4 机型切换至手动调速时约需 2~8 秒）。
    @Published private(set) var isUnlockingThermalControl = false

    /// 当前主动调速模式下各风扇对应的计算目标转速（供界面直观显示目标 RPM）。
    @Published private(set) var currentTargetRPMs: [Int: Int] = [:]

    /// 最近一次特权调速或服务安装错误信息（空字符串代表正常）。
    @Published var errorMessage: String = ""

    /// 当前是否正在执行特权切换或安装服务。
    @Published private(set) var applying = false

    /// 当前机型是否拥有可控物理散热风扇。
    var hasFans: Bool { !fans.isEmpty }

    /// 当前免密特权散热控制服务是否可直接无弹窗调用。
    var helperReady: Bool {
        if let check = isPrivilegedHelperReady {
            return check()
        }
        if privilegedExecutor != nil {
            return true
        }
        return geteuid() == 0
    }

    private let defaults: UserDefaults
    private let keyPrefix: String
    private var suppressModeObserver = false
    private var controlLoopTimer: Timer?
    private var handshakeRetryTask: Task<Void, Never>?
    private var lastAppliedCommand: FanPrivilegedCommand?
    private var lifecycleObservers: [NSObjectProtocol] = []

    init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "monitor.fan.",
        autoObserveLifecycle: Bool = true
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix

        let savedBoost = defaults.double(forKey: keyPrefix + "smartMinimumBoostPercent")
        if savedBoost >= 25.0 && savedBoost <= 100.0 {
            self.smartMinimumBoostPercent = savedBoost
        } else {
            self.smartMinimumBoostPercent = 45.0
        }

        if autoObserveLifecycle {
            installLifecycleObservers()
        }
    }

    deinit {
        controlLoopTimer?.invalidate()
        let wsCenter = NSWorkspace.shared.notificationCenter
        let appCenter = NotificationCenter.default
        for token in lifecycleObservers {
            wsCenter.removeObserver(token)
            appCenter.removeObserver(token)
        }
    }

    // ── 纯函数化核心智能温控与安全保护算法（支持无隔离单元测试直接验证） ──

    /// 根据目标模式、风扇硬件边界、实时 CPU 温度及低温增强下限，纯函数计算应当下发的风扇命令与高温接管标志。
    nonisolated static func computeCommand(
        mode: FanPresetMode,
        fans: [FanHardwareUnit],
        cpuTemperature: Double?,
        smartMinimumBoostPercent: Double = 45.0,
        previousThermalOverride: Bool = false
    ) -> (command: FanPrivilegedCommand, thermalOverride: Bool) {
        // 1. 计算带 8°C 迟滞防抖的高温保护状态（≥ 88°C 触发，< 80°C 解除）。
        let nextThermalOverride: Bool
        if let temp = cpuTemperature, temp.isFinite {
            if temp >= highTempOverrideEnterCelsius {
                nextThermalOverride = true
            } else if temp < highTempOverrideExitCelsius {
                nextThermalOverride = false
            } else {
                nextThermalOverride = previousThermalOverride
            }
        } else {
            nextThermalOverride = false
        }

        guard !fans.isEmpty else {
            return (FanPrivilegedCommand(manual: false, targetRPMByIndex: [:]), nextThermalOverride)
        }

        // 2. 高温系统调度优先保护：绝不允许压低转速。
        // 若用户处于安静模式且无任何手动干预，保持 manual: false 由系统硬件最高优自动控温；
        // 若处于智能或狂暴模式，直接将全部风扇推至 100% 硬件最高安全转速全力排热。
        if nextThermalOverride {
            if mode == .quiet && !fans.contains(where: \.manualMode) {
                return (FanPrivilegedCommand(manual: false, targetRPMByIndex: [:]), true)
            }
            var maxTargets: [Int: Int] = [:]
            for fan in fans {
                let safeMin = max(0, fan.minRPM)
                let safeMax = max(safeMin, fan.maxRPM)
                maxTargets[fan.index] = safeMax
            }
            return (FanPrivilegedCommand(manual: true, targetRPMByIndex: maxTargets), true)
        }

        // 3. 常规温度区间的三档模式计算。
        switch mode {
        case .quiet:
            return (FanPrivilegedCommand(manual: false, targetRPMByIndex: [:]), false)

        case .turbo:
            var turboTargets: [Int: Int] = [:]
            for fan in fans {
                let safeMin = max(0, fan.minRPM)
                let safeMax = max(safeMin, fan.maxRPM)
                turboTargets[fan.index] = safeMax
            }
            return (FanPrivilegedCommand(manual: true, targetRPMByIndex: turboTargets), false)

        case .smart:
            let clampedBoost = min(100.0, max(25.0, smartMinimumBoostPercent))
            let minRatio = clampedBoost / 100.0
            let curveRatio = smartTargetRatio(
                cpuTemperature: cpuTemperature,
                minimumRatio: minRatio
            )

            var smartTargets: [Int: Int] = [:]
            for fan in fans {
                let safeMin = max(0, fan.minRPM)
                let safeMax = max(safeMin, fan.maxRPM)
                let span = Double(safeMax - safeMin)

                let curveRPM = Int((Double(safeMin) + span * curveRatio).rounded())
                let floorRPM = Int((Double(safeMin) + span * minRatio).rounded())
                var targetRPM = max(curveRPM, floorRPM)

                // 只升不降保护：若当前系统原生调度的实际转速已高于计算值，则保持更高转速，绝不压低风扇转速。
                if !fan.manualMode && fan.currentRPM > targetRPM {
                    targetRPM = fan.currentRPM
                }

                smartTargets[fan.index] = min(max(targetRPM, safeMin), safeMax)
            }
            return (FanPrivilegedCommand(manual: true, targetRPMByIndex: smartTargets), false)
        }
    }

    /// 计算智能模式在 `35°C...78°C` 区间的三次 Hermite 平滑 S 曲线目标比例。
    nonisolated static func smartTargetRatio(cpuTemperature: Double?, minimumRatio: Double) -> Double {
        let floorRatio = min(1.0, max(0.25, minimumRatio))
        guard let temp = cpuTemperature, temp.isFinite else {
            return floorRatio
        }
        if temp <= smartCurveStartCelsius {
            return floorRatio
        }
        if temp >= smartCurveFullCelsius {
            return 1.0
        }
        let normalized = (temp - smartCurveStartCelsius) / (smartCurveFullCelsius - smartCurveStartCelsius)
        let smooth = normalized * normalized * (3.0 - 2.0 * normalized)
        return min(1.0, max(floorRatio, floorRatio + (1.0 - floorRatio) * smooth))
    }

    /// 识别 M3/M4 等 Apple Silicon 机型在 `Ftst=1` 刚写入后等待 `thermalmonitord` 释放 Mode 3 独占锁期间产生的瞬态 130 (`0x82`) 状态。
    nonisolated static func isTransientSMCModeLockError(_ error: Error) -> Bool {
        if AppleSMC.isThermalModeLockedError(error) {
            return true
        }
        let text = error.localizedDescription
        let mentionsFanKey = text.contains("F0Md") || text.contains("F1Md") || text.contains("F0Tg") || text.contains("F1Tg")
        let mentionsLockCode = text.contains("130") || text.lowercased().contains("0x82")
        return mentionsFanKey && mentionsLockCode
    }

    // ── 硬件状态刷新与外部指标同步 ──

    /// 主动从 `AppleSMC`（或注入的读取器）刷新一次当前温度与风扇硬件读数。
    func refreshHardwareState() {
        let provider = hardwareSnapshotProvider
        let snapshot: (temperature: Double?, fans: [FanHardwareUnit])
        if let provider {
            snapshot = provider()
        } else {
            snapshot = (
                temperature: AppleSMC.shared.readCPUTemperature(),
                fans: AppleSMC.shared.readFans()
            )
        }
        ingestMetrics(temperature: snapshot.temperature, fans: snapshot.fans)
    }

    /// 接收由 `SystemMetricsController` 采集好的最新温度与风扇列表，避免重复访问 SMC。
    func ingestMetrics(temperature: Double?, fans latestFans: [FanHardwareUnit]) {
        if cpuTemperature != temperature {
            cpuTemperature = temperature
        }
        if fans != latestFans {
            fans = latestFans
        }
        if isUnlockingThermalControl,
           mode != .quiet,
           !latestFans.isEmpty,
           latestFans.allSatisfy(\.manualMode) {
            isUnlockingThermalControl = false
        }
        // 即便处于安静模式也同步更新高温状态指示，方便 UI 准确呈现芯片温区。
        let (_, overrideState) = Self.computeCommand(
            mode: mode,
            fans: fans,
            cpuTemperature: cpuTemperature,
            smartMinimumBoostPercent: smartMinimumBoostPercent,
            previousThermalOverride: thermalOverrideActive
        )
        if mode == .quiet && thermalOverrideActive != overrideState {
            thermalOverrideActive = overrideState
        }
    }

    /// 用户在 UI 上点击切换预设档位。
    func selectMode(_ targetMode: FanPresetMode) {
        if fans.isEmpty {
            refreshHardwareState()
        }
        if targetMode != .quiet && fans.isEmpty {
            errorMessage = "当前 Mac 采用无风扇静音被动散热架构，无需手动调节风扇转速。"
            return
        }
        errorMessage = ""
        if mode == targetMode {
            scheduleImmediateEvaluation(forceSend: true)
        } else {
            mode = targetMode
        }
    }

    /// 一键安装/启用免密特权服务并在成功后立即应用当前所选温控模式。
    func enablePrivilegedHelperAndApply() async {
        guard let installer = installPrivilegedHelper else {
            errorMessage = "暂未配置免密散热控制服务安装器。"
            return
        }
        applying = true
        errorMessage = ""
        do {
            try await installer()
            applying = false
            await evaluateAndApplyNow(forceSend: true)
        } catch {
            applying = false
            errorMessage = error.localizedDescription
            AppLog.warn("Monitor", "启用免密散热控制服务失败", metadata: ["error": error.localizedDescription])
        }
    }

    /// 应用退出或系统进入休眠时恢复系统硬件原生自动温控。
    func shutdownRestoreSystemAuto() {
        stopControlLoop()
        cancelHandshakeRetry()
        let needsRestore = mode != .quiet || thermalOverrideActive || isUnlockingThermalControl || lastAppliedCommand?.manual == true || fans.contains(where: \.manualMode)
        suppressModeObserver = true
        mode = .quiet
        suppressModeObserver = false
        thermalOverrideActive = false
        isUnlockingThermalControl = false
        currentTargetRPMs = [:]
        lastAppliedCommand = nil

        guard needsRestore else { return }

        let resetCommand = FanPrivilegedCommand(manual: false, targetRPMByIndex: [:])
        if let executor = privilegedExecutor {
            Task {
                try? await executor(resetCommand)
            }
        } else if geteuid() == 0 {
            try? AppleSMC.applyFanTargetsAsRoot(manual: false, targetRPMByIndex: [:])
        }
        AppLog.info("Monitor", "退出或休眠前已触发恢复系统默认风扇温控")
    }

    /// 异步等待特权恢复指令执行完毕的版本（方便退出流程或单元测试精确等待）。
    func shutdownRestoreSystemAutoAsync() async {
        stopControlLoop()
        cancelHandshakeRetry()
        let needsRestore = mode != .quiet || thermalOverrideActive || isUnlockingThermalControl || lastAppliedCommand?.manual == true || fans.contains(where: \.manualMode)
        suppressModeObserver = true
        mode = .quiet
        suppressModeObserver = false
        thermalOverrideActive = false
        isUnlockingThermalControl = false
        currentTargetRPMs = [:]
        lastAppliedCommand = nil

        guard needsRestore else { return }
        let resetCommand = FanPrivilegedCommand(manual: false, targetRPMByIndex: [:])
        do {
            try await dispatchPrivilegedCommand(resetCommand)
        } catch {
            AppLog.warn("Monitor", "恢复系统默认风扇温控失败", metadata: ["error": error.localizedDescription])
        }
    }

    // ── 内部动态巡检循环与防抖下发 ──

    private func handleModeChanged(from oldMode: FanPresetMode, to newMode: FanPresetMode) {
        if fans.isEmpty {
            refreshHardwareState()
        }
        if newMode != .quiet && fans.isEmpty {
            suppressModeObserver = true
            mode = .quiet
            suppressModeObserver = false
            errorMessage = "当前 Mac 采用无风扇静音被动散热架构，无需手动调节风扇转速。"
            return
        }

        errorMessage = ""
        cancelHandshakeRetry()
        if newMode == .quiet {
            isUnlockingThermalControl = false
            currentTargetRPMs = [:]
            stopControlLoop()
            scheduleImmediateEvaluation(forceSend: true)
        } else {
            startControlLoopIfNeeded()
            scheduleImmediateEvaluation(forceSend: true)
        }
        AppLog.info("Monitor", "切换风扇散热模式", metadata: ["from": oldMode.rawValue, "to": newMode.rawValue])
    }

    private func startControlLoopIfNeeded() {
        guard controlLoopTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.mode != .quiet else { return }
                self.refreshHardwareState()
                await self.evaluateAndApplyNow(forceSend: false)
            }
        }
        timer.tolerance = 0.4
        controlLoopTimer = timer
    }

    private func stopControlLoop() {
        controlLoopTimer?.invalidate()
        controlLoopTimer = nil
    }

    private func cancelHandshakeRetry() {
        handshakeRetryTask?.cancel()
        handshakeRetryTask = nil
    }

    /// 当 M3/M4 机型正在等待 `thermalmonitord` 响应 `Ftst=1` 释放 Mode 3 锁时，以 0.6s 高频重试直至全部风扇成功进入手动调速。
    private func startThermalHandshakeRetryIfNeeded() {
        guard handshakeRetryTask == nil, mode != .quiet else { return }
        isUnlockingThermalControl = true
        handshakeRetryTask = Task { @MainActor [weak self] in
            defer { self?.handshakeRetryTask = nil }
            for attempt in 1...24 {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, self.mode != .quiet else { return }
                self.refreshHardwareState()
                let calc = Self.computeCommand(
                    mode: self.mode,
                    fans: self.fans,
                    cpuTemperature: self.cpuTemperature,
                    smartMinimumBoostPercent: self.smartMinimumBoostPercent,
                    previousThermalOverride: self.thermalOverrideActive
                )
                self.currentTargetRPMs = calc.command.targetRPMByIndex
                do {
                    try await self.dispatchPrivilegedCommand(calc.command)
                    self.refreshHardwareState()
                    if !self.fans.isEmpty && self.fans.allSatisfy(\.manualMode) {
                        self.lastAppliedCommand = calc.command
                        self.isUnlockingThermalControl = false
                        self.errorMessage = ""
                        AppLog.info("Monitor", "已完成系统温控解锁握手并接管风扇转速", metadata: ["attempts": String(attempt)])
                        return
                    }
                } catch {
                    if Self.isTransientSMCModeLockError(error) {
                        // 继续等待 thermalmonitord 在下一个周期放锁。
                        continue
                    } else {
                        self.isUnlockingThermalControl = false
                        self.errorMessage = error.localizedDescription
                        return
                    }
                }
            }
            if let self {
                self.refreshHardwareState()
                self.isUnlockingThermalControl = false
            }
        }
    }

    private func scheduleImmediateEvaluation(forceSend: Bool) {
        Task { @MainActor [weak self] in
            await self?.evaluateAndApplyNow(forceSend: forceSend)
        }
    }

    /// 执行一次完整的状态刷新、目标计算与带死区去重的特权指令下发。
    func evaluateAndApplyNow(forceSend: Bool = false) async {
        if fans.isEmpty {
            refreshHardwareState()
        }
        let result = Self.computeCommand(
            mode: mode,
            fans: fans,
            cpuTemperature: cpuTemperature,
            smartMinimumBoostPercent: smartMinimumBoostPercent,
            previousThermalOverride: thermalOverrideActive
        )
        if thermalOverrideActive != result.thermalOverride {
            thermalOverrideActive = result.thermalOverride
            if result.thermalOverride {
                AppLog.warn("Monitor", "检测到 CPU 高温 ≥ 88°C，已自动触发高温最高优散热保护")
            } else {
                AppLog.info("Monitor", "CPU 温度已回落至 80°C 以下，解除高温散热接管")
            }
        }

        guard !fans.isEmpty else { return }
        currentTargetRPMs = result.command.manual ? result.command.targetRPMByIndex : [:]

        if !forceSend && !shouldSendCommand(result.command) {
            return
        }

        // 若需要发送手动转速指令但免密服务未就绪（未安装或旧版本不支持风扇指令），提前引导用户一键启用/升级服务。
        if result.command.manual,
           let readyCheck = isPrivilegedHelperReady,
           !readyCheck(),
           geteuid() != 0 {
            isUnlockingThermalControl = false
            errorMessage = "尚未启用或需升级免密散热控制服务，请点击上方按钮一键授权后再应用主动调速。"
            return
        }

        applying = true
        do {
            try await dispatchPrivilegedCommand(result.command)
            applying = false
            errorMessage = ""
            refreshHardwareState()
            if result.command.manual && fans.contains(where: { !$0.manualMode }) {
                // 新版 Helper 已非阻塞置 Ftst=1，启动高频轮询及时刷新 UI 并确保接管到位。
                startThermalHandshakeRetryIfNeeded()
            } else {
                lastAppliedCommand = result.command
                isUnlockingThermalControl = false
            }
        } catch {
            applying = false
            if Self.isTransientSMCModeLockError(error) {
                if result.command.manual {
                    // 兼容已安装的旧版 PuarHelper：首次写入 Ftst=1 时 F0Md 仍处于 Mode 3 锁定期，自动进入无感握手重试。
                    errorMessage = ""
                    startThermalHandshakeRetryIfNeeded()
                } else {
                    // 恢复自动模式时返回 130 代表系统已锁定回 Mode 3 自动温控，视为成功。
                    refreshHardwareState()
                    if !fans.contains(where: \.manualMode) {
                        lastAppliedCommand = result.command
                        isUnlockingThermalControl = false
                        errorMessage = ""
                    } else {
                        errorMessage = error.localizedDescription
                    }
                }
            } else {
                isUnlockingThermalControl = false
                errorMessage = error.localizedDescription
                AppLog.warn("Monitor", "下发风扇转速指令失败", metadata: ["error": error.localizedDescription])
            }
        }
    }

    /// 判断新指令相对于上次已生效指令及真实硬件状态是否需要下发：既兼顾 80 RPM 死区防抖，又能在硬件未进入手动模式或被系统重置时自动自愈。
    func shouldSendCommand(_ next: FanPrivilegedCommand) -> Bool {
        if next.manual {
            // 只要硬件中仍有目标风扇未处于手动模式（例如刚解锁完或睡眠唤醒被系统抢回 Mode 3），必须立即重发接管。
            for index in next.targetRPMByIndex.keys {
                if let hwFan = fans.first(where: { $0.index == index }), !hwFan.manualMode {
                    return true
                }
            }
        }
        guard let previous = lastAppliedCommand else {
            if !next.manual && !fans.contains(where: \.manualMode) {
                return false
            }
            return true
        }
        if previous.manual != next.manual {
            return true
        }
        if !next.manual {
            return fans.contains(where: \.manualMode)
        }
        if previous.targetRPMByIndex.keys != next.targetRPMByIndex.keys {
            return true
        }
        for (index, targetRPM) in next.targetRPMByIndex {
            guard let oldRPM = previous.targetRPMByIndex[index] else { return true }
            let fanMax = fans.first(where: { $0.index == index })?.maxRPM ?? targetRPM
            // 满速档目标精确对齐，其余区间采用 80 RPM 平滑死区防抖。
            if targetRPM == fanMax && oldRPM != fanMax {
                return true
            }
            if abs(targetRPM - oldRPM) >= 80 {
                return true
            }
        }
        return false
    }

    private func dispatchPrivilegedCommand(_ command: FanPrivilegedCommand) async throws {
        if let executor = privilegedExecutor {
            try await executor(command)
            return
        }
        if geteuid() == 0 {
            try AppleSMC.applyFanTargetsAsRoot(
                manual: command.manual,
                targetRPMByIndex: command.targetRPMByIndex
            )
            return
        }
        throw AppleSMCError.privilegeRequired
    }

    private func installLifecycleObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        lifecycleObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.shutdownRestoreSystemAuto()
                }
            }
        )
        let appCenter = NotificationCenter.default
        lifecycleObservers.append(
            appCenter.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.shutdownRestoreSystemAuto()
                }
            }
        )
    }
}
