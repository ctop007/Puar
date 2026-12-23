import AppKit
import Combine

@MainActor
final class BrightnessRow: ObservableObject, Identifiable {
    /// 与 BetterDisplay 默认切换点一致：50% 以上调节物理背光，50% 以下保持背光最低并缩放显卡硬件 LUT。
    static let softwareCutoff = 0.50

    let id: CGDirectDisplayID
    let uuid: String?
    let allowsSoftwareDimming: Bool
    @Published var name: String
    @Published private(set) var value = 1.0
    @Published private(set) var mode = Mode.loading
    @Published private(set) var failed = false

    enum Mode { case loading, hardware, software, unavailable }
    var adjustmentRange: ClosedRange<Double>? {
        switch mode {
        case .hardware, .software: 0...1
        case .loading, .unavailable: nil
        }
    }
    let supportsExtendedRange: Bool
    @Published private(set) var extendsHardwareRange = false
    private var rangeKey: String? { uuid.map { "brightness.combined.\($0)" } }
    var canChangeRange: Bool { supportsExtendedRange && mode == .hardware && write == nil }

    func setExtendedRange(_ enabled: Bool) {
        guard canChangeRange, enabled != extendsHardwareRange, let control else { return }
        extendsHardwareRange = enabled
        if let rangeKey { UserDefaults.standard.set(enabled, forKey: rangeKey) }
        if !enabled { clearSubBacklight() }
        configure((control, confirmedHardwareBrightness))
    }

    private var control: BrightnessHardware.Control?
    private var shade: NSPanel?
    private let softwareFrame: @MainActor (CGDirectDisplayID) -> CGRect?
    private let colorTable: @MainActor (CGDirectDisplayID, Double) -> Bool
    private let restoreColorTable: @MainActor (CGDirectDisplayID) -> Void
    private var pending: Double?
    private var write: (id: UUID, work: DispatchWorkItem)?
    private var confirmedHardwareBrightness = 1.0
    private var hardwareAtMinimum = false
    private(set) var appliedColorTableGain: Double?
    private(set) var retryValue: Double?
    private(set) var revision = 0

    var usesColorTableDimming: Bool { appliedColorTableGain != nil }
    var usesSoftwareShade: Bool { shade != nil }
    var activeSubBacklightFactor: Double? { appliedColorTableGain ?? softwareBrightness }

    func needsAdjustment(_ target: Double) -> Bool {
        value != target || failed || (target == 0 && extendsHardwareRange && activeSubBacklightFactor != 0)
    }

    init(
        id: CGDirectDisplayID,
        uuid: String?,
        name: String,
        isExternal: Bool = false,
        allowsSoftwareDimming: Bool = true,
        colorTable: @escaping @MainActor (CGDirectDisplayID, Double) -> Bool = { id, gain in
            DisplayColorTable.shared.setGain(gain, for: id)
        },
        restoreColorTable: @escaping @MainActor (CGDirectDisplayID) -> Void = { id in
            DisplayColorTable.shared.restore(for: id)
        },
        softwareFrame: @escaping @MainActor (CGDirectDisplayID) -> CGRect? = { id in
            guard CGDisplayIsInMirrorSet(id) == 0 else { return nil }
            return NSScreen.screens.first { $0.captureDisplayID == id }?.frame
        }
    ) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.allowsSoftwareDimming = allowsSoftwareDimming
        self.supportsExtendedRange = isExternal && allowsSoftwareDimming
        self.colorTable = colorTable
        self.restoreColorTable = restoreColorTable
        self.softwareFrame = softwareFrame
        if supportsExtendedRange {
            extendsHardwareRange = rangeKey.flatMap { UserDefaults.standard.object(forKey: $0) as? Bool } ?? true
        }
    }

    func configure(_ hardware: (BrightnessHardware.Control, Double)?) {
        guard write == nil else { return }
        failed = false
        retryValue = nil
        if let (control, fraction) = hardware, (0...1).contains(fraction) {
            self.control = control
            hardwareAtMinimum = extendsHardwareRange
                && (fraction <= 0.02 || (hardwareAtMinimum && fraction == confirmedHardwareBrightness))
            confirmedHardwareBrightness = fraction
            mode = .hardware
            if hardwareAtMinimum, let sub = activeSubBacklightFactor {
                value = Self.softwareCutoff * sub
            } else {
                clearSubBacklight()
                value = sliderValue(forHardware: hardwareAtMinimum ? 0 : fraction)
            }
        } else {
            control = nil
            hardwareAtMinimum = false
            mode = allowsSoftwareDimming ? .software : .unavailable
            value = activeSubBacklightFactor ?? 1
        }
    }

    func set(_ fraction: Double) {
        guard fraction.isFinite else { return }
        let target = min(1, max(0, fraction))
        guard adjustmentRange != nil else { return }
        revision += 1
        retryValue = nil
        failed = false
        switch mode {
        case .hardware:
            if !extendsHardwareRange || target >= Self.softwareCutoff {
                clearSubBacklight()
            }
            value = target
            pending = target
            flush()
        case .software:
            guard setSubBacklight(target) else { markFailed(target); return }
            value = target
        case .loading, .unavailable: break
        }
    }

    private func markFailed(_ target: Double) {
        retryValue = target
        failed = true
    }

    func retry() {
        if let retryValue { set(retryValue) }
    }

    private var softwareBrightness: Double? {
        shade.map { 1 - $0.alphaValue }
    }

    private func setSubBacklight(_ fraction: Double) -> Bool {
        let clamped = min(1, max(0, fraction))
        if clamped >= 0.999 {
            clearSubBacklight()
            return true
        }
        if colorTable(id, clamped) {
            removeShade()
            appliedColorTableGain = clamped
            return true
        }
        guard setShade(clamped) else { return false }
        appliedColorTableGain = nil
        return true
    }

    private func clearSubBacklight() {
        if appliedColorTableGain != nil {
            restoreColorTable(id)
            appliedColorTableGain = nil
        }
        removeShade()
    }

    /// 仅在不支持显卡硬件 LUT 的虚拟屏或投屏设备上回退为透点半透明遮罩，绝不拦截鼠标点击。
    private func setShade(_ fraction: Double) -> Bool {
        if fraction >= 0.999 { removeShade(); return true }
        guard let frame = softwareFrame(id), !frame.isEmpty, !frame.isInfinite else { return false }
        let window: NSPanel
        if let shade {
            window = shade
        } else {
            window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.canHide = false
            window.hidesOnDeactivate = false
            window.hasShadow = false
            window.backgroundColor = .black
            window.ignoresMouseEvents = true
            window.isOpaque = false
            window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.sharingType = .none
            window.setAccessibilityElement(false)
            shade = window
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
        window.alphaValue = 1 - fraction
        if !window.isVisible { window.orderFrontRegardless() }
        return true
    }

    private func sliderValue(forHardware fraction: Double) -> Double {
        guard extendsHardwareRange else { return fraction }
        return Self.softwareCutoff + fraction * (1 - Self.softwareCutoff)
    }

    /// 确认物理背光已处于下限后，使用显卡硬件 LUT 平滑压暗画面直至全黑。
    private func applyLowRange(_ next: Double) {
        guard setSubBacklight(next / Self.softwareCutoff) else {
            clearSubBacklight()
            value = Self.softwareCutoff
            markFailed(next)
            return
        }
        value = next
        failed = false
    }

    private func flush() {
        guard write == nil, let next = pending, let control else { return }
        pending = nil
        let hwTarget = extendsHardwareRange ? max(0, (next - Self.softwareCutoff) / (1 - Self.softwareCutoff)) : next
        if extendsHardwareRange && hwTarget == 0 && hardwareAtMinimum {
            applyLowRange(next)
            return
        }
        let id = UUID()
        let work = DispatchWorkItem { [weak self] in
            let actual = control.apply(hwTarget).flatMap { (0...1).contains($0) ? $0 : nil }
            DispatchQueue.main.async {
                guard let self, self.write?.id == id else { return }
                self.write = nil
                if let actual { self.confirmedHardwareBrightness = actual }
                self.hardwareAtMinimum = self.extendsHardwareRange && hwTarget == 0 && (actual ?? 1) <= 0.02
                if self.pending != nil {
                    self.flush()
                } else if self.hardwareAtMinimum {
                    self.applyLowRange(next)
                } else if next == 0, self.extendsHardwareRange, self.allowsSoftwareDimming, self.setSubBacklight(0) {
                    // 用户在联合深暗模式下明确拖到 0% 时，即使硬件回执未确认仍通过硬件 LUT 压至全黑并保留重试提示。
                    self.value = 0
                    self.markFailed(next)
                } else {
                    self.clearSubBacklight()
                    self.value = self.sliderValue(forHardware: self.confirmedHardwareBrightness)
                    if actual == nil || abs(self.confirmedHardwareBrightness - hwTarget) > 0.02 {
                        self.markFailed(next)
                    }
                }
            }
        }
        write = (id, work)
        BrightnessHardware.queue.async(execute: work)
    }

    func updateShadeFrame(_ frame: CGRect) { shade?.setFrame(frame, display: true) }
    private func removeShade() { shade?.orderOut(nil); shade?.close(); shade = nil }

    func disconnect() {
        revision += 1
        write?.work.cancel()
        write = nil
        pending = nil
        control = nil
        retryValue = nil
        failed = false
        hardwareAtMinimum = false
        mode = .unavailable
        clearSubBacklight()
    }
}

@MainActor
final class DisplayBrightness: ObservableObject {
    @Published private(set) var rows: [BrightnessRow] = []
    @Published private(set) var isRefreshing = false
    @Published var syncEnabled = false
    private var generation = 0
    private var subscriptions = Set<AnyCancellable>()
    private var rowValueSubscriptions = Set<AnyCancellable>()
    private var escapeMonitors: [Any] = []

    var controllableCount: Int { rows.filter { $0.adjustmentRange != nil }.count }

    var synchronizedRange: ClosedRange<Double> {
        (rows.compactMap { $0.adjustmentRange?.lowerBound }.max() ?? 0)...1
    }

    func setAll(_ fraction: Double) {
        guard fraction.isFinite else { return }
        let target = min(1, max(synchronizedRange.lowerBound, fraction))
        for row in rows where row.adjustmentRange != nil && row.needsAdjustment(target) {
            row.set(target)
        }
        syncEmergencyEscapeMonitor()
    }

    func set(_ fraction: Double, for row: BrightnessRow) {
        guard rows.contains(where: { $0 === row }), row.adjustmentRange != nil else { return }
        if syncEnabled { setAll(fraction) }
        else if row.needsAdjustment(fraction) { row.set(fraction) }
        syncEmergencyEscapeMonitor()
    }

    init(rows: [BrightnessRow] = []) {
        self.rows = rows
        observeRowValues()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
    }

    private func observeRowValues() {
        rowValueSubscriptions.removeAll()
        for row in rows {
            row.$value
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.syncEmergencyEscapeMonitor() }
                .store(in: &rowValueSubscriptions)
            row.$mode
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.syncEmergencyEscapeMonitor() }
                .store(in: &rowValueSubscriptions)
        }
        syncEmergencyEscapeMonitor()
    }

    /// 仅当全部可控显示器同时接近全黑（<= 2%）时监听 Esc 键，防止单屏或全屏同步调黑后无法盲操作恢复。
    private func syncEmergencyEscapeMonitor() {
        let controllable = rows.filter { $0.adjustmentRange != nil }
        let shouldMonitor = !controllable.isEmpty && controllable.allSatisfy { $0.value <= 0.02 }
        if shouldMonitor && escapeMonitors.isEmpty {
            if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { self?.restoreFromEmergencyBlackout() }
            }) {
                escapeMonitors.append(global)
            }
            if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
                guard event.keyCode == 53 else { return event }
                self?.restoreFromEmergencyBlackout()
                return nil
            }) {
                escapeMonitors.append(local)
            }
        } else if !shouldMonitor && !escapeMonitors.isEmpty {
            removeEmergencyEscapeMonitor()
        }
    }

    private func restoreFromEmergencyBlackout() {
        for row in rows where row.adjustmentRange != nil && row.value <= 0.02 {
            row.set(0.25)
        }
        syncEmergencyEscapeMonitor()
    }

    private func removeEmergencyEscapeMonitor() {
        escapeMonitors.forEach(NSEvent.removeMonitor)
        escapeMonitors.removeAll()
    }

    func refresh() {
        generation += 1
        isRefreshing = true
        let request = generation
        let screens = NSScreen.screens
        let names = Dictionary(grouping: screens, by: \.localizedName)
        var next: [BrightnessRow] = []
        for (index, screen) in screens.enumerated() {
            guard let id = screen.captureDisplayID else { continue }
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
            let name = names[screen.localizedName]?.count == 1 ? screen.localizedName : "\(screen.localizedName)（\(index + 1)）"
            let allowsSoftwareDimming = CGDisplayIsInMirrorSet(id) == 0
            let row = rows.first { $0.id == id && $0.uuid == uuid && $0.allowsSoftwareDimming == allowsSoftwareDimming }
                ?? BrightnessRow(id: id, uuid: uuid, name: name, isExternal: CGDisplayIsBuiltin(id) == 0,
                                 allowsSoftwareDimming: allowsSoftwareDimming)
            row.name = name
            row.updateShadeFrame(screen.frame)
            next.append(row)
        }
        for row in rows where !next.contains(where: { $0 === row }) { row.disconnect() }
        rows = next
        observeRowValues()
        let versions = next.map(\.revision)
        let ids = next.map(\.id)
        BrightnessHardware.queue.async { [weak self] in
            let hardware = BrightnessHardware.probe(ids)
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                for (row, version) in zip(self.rows, versions) where row.revision == version {
                    row.configure(hardware[row.id])
                }
                self.isRefreshing = false
                self.syncEmergencyEscapeMonitor()
            }
        }
    }

    func stop() {
        subscriptions.removeAll()
        rowValueSubscriptions.removeAll()
        removeEmergencyEscapeMonitor()
        generation += 1
        isRefreshing = false
        rows.forEach { $0.disconnect() }
        rows = []
        DisplayColorTable.shared.restoreAll()
    }
}
