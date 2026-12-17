import AppKit
import Combine

private final class BlackoutWindow: NSPanel {
    var restore: (() -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { restore?(); return }
        super.sendEvent(event)
    }
}

@MainActor
final class BrightnessRow: ObservableObject, Identifiable {
    private static let softwareCutoff = 0.20
    private var restoreLevel = 0.5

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
    private var rangeKey: String? { uuid.map { "brightness.extended.\($0)" } }
    var canChangeRange: Bool { supportsExtendedRange && mode == .hardware && write == nil }

    func setExtendedRange(_ enabled: Bool) {
        guard canChangeRange, enabled != extendsHardwareRange, let control else { return }
        extendsHardwareRange = enabled
        if let rangeKey { UserDefaults.standard.set(enabled, forKey: rangeKey) }
        configure((control, confirmedHardwareBrightness))
    }
    private var control: BrightnessHardware.Control?
    private var shade: BlackoutWindow?
    private let softwareFrame: @MainActor (CGDirectDisplayID) -> CGRect?
    private var pending: Double?
    private var write: (id: UUID, work: DispatchWorkItem)?
    private var confirmedHardwareBrightness = 1.0
    private var hardwareAtMinimum = false
    private(set) var retryValue: Double?
    private(set) var revision = 0
    var usesSoftwareShade: Bool { shade != nil }
    var isBlackedOut: Bool { shade?.isOpaque == true }

    func restoreFromBlackout() {
        guard isBlackedOut else { return }
        removeShade()
        set(restoreLevel)
    }

    func needsAdjustment(_ target: Double) -> Bool {
        value != target || failed || (target == 0 && allowsSoftwareDimming && !isBlackedOut)
    }

    init(id: CGDirectDisplayID, uuid: String?, name: String, isExternal: Bool = false, allowsSoftwareDimming: Bool = true,
         softwareFrame: @escaping @MainActor (CGDirectDisplayID) -> CGRect? = { id in
             guard CGDisplayIsInMirrorSet(id) == 0 else { return nil }
             return NSScreen.screens.first { $0.captureDisplayID == id }?.frame
         }) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.allowsSoftwareDimming = allowsSoftwareDimming
        self.supportsExtendedRange = isExternal && allowsSoftwareDimming
        self.softwareFrame = softwareFrame
        if supportsExtendedRange, let rangeKey {
            extendsHardwareRange = UserDefaults.standard.bool(forKey: rangeKey)
        }
    }

    func configure(_ hardware: (BrightnessHardware.Control, Double)?) {
        guard write == nil else { return }
        failed = false
        retryValue = nil
        if let (control, fraction) = hardware, (0...1).contains(fraction) {
            self.control = control
            hardwareAtMinimum = extendsHardwareRange
                && (fraction == 0 || (hardwareAtMinimum && fraction == confirmedHardwareBrightness))
            let preserveBlackout = isBlackedOut && confirmedHardwareBrightness == fraction
            confirmedHardwareBrightness = fraction
            mode = .hardware
            if preserveBlackout {
                value = 0
            } else if hardwareAtMinimum, let softwareBrightness {
                value = Self.softwareCutoff * softwareBrightness
            } else {
                removeShade()
                value = sliderValue(forHardware: hardwareAtMinimum ? 0 : fraction)
            }
        } else {
            control = nil
            hardwareAtMinimum = false
            mode = allowsSoftwareDimming ? .software : .unavailable
            value = softwareBrightness ?? 1
        }
    }

    func set(_ fraction: Double) {
        guard fraction.isFinite else { return }
        let target = min(1, max(0, fraction))
        guard adjustmentRange != nil else { return }
        if target == 0 && value > 0 { restoreLevel = max(value, 0.25) }
        if target > 0 && isBlackedOut { removeShade() }
        revision += 1
        retryValue = nil
        failed = false
        switch mode {
        case .hardware:
            if target >= Self.softwareCutoff { removeShade() }
            value = target
            pending = target
            flush()
        case .software:
            guard setShade(target) else { markFailed(target); return }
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

    private func setShade(_ fraction: Double) -> Bool {
        if fraction >= 1 { removeShade(); return true }
        guard let frame = softwareFrame(id), !frame.isEmpty, !frame.isInfinite else { return false }
        let window: BlackoutWindow
        if let shade {
            window = shade
        } else {
            window = BlackoutWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.canHide = false
            window.hidesOnDeactivate = false
            window.restore = { [weak self] in self?.restoreFromBlackout() }
            window.hasShadow = false
            window.backgroundColor = .black
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.sharingType = .none
            window.setAccessibilityElement(false)
            shade = window
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
        // 仅在用户主动拉到零时覆盖菜单栏与工具箱。点击黑屏即可恢复，避免误点底下的窗口。
        let blackout = fraction <= 0
        window.ignoresMouseEvents = !blackout
        window.isOpaque = blackout
        window.level = NSWindow.Level(rawValue: blackout ? NSWindow.Level.screenSaver.rawValue + 1 : NSWindow.Level.popUpMenu.rawValue - 1)
        window.alphaValue = 1 - fraction
        if !window.isVisible { window.orderFrontRegardless() }
        return true
    }

    private func sliderValue(forHardware fraction: Double) -> Double {
        guard extendsHardwareRange else { return fraction }
        return Self.softwareCutoff + fraction * (1 - Self.softwareCutoff)
    }

    // 只有确认背光已降至下限，才允许额外压暗画面。
    private func applyLowRange(_ next: Double) {
        guard setShade(next / Self.softwareCutoff) else {
            removeShade()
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
        // 外接屏先把背光降到底，再用滑块底部 20% 调暗画面。
        let target = extendsHardwareRange ? max(0, (next - Self.softwareCutoff) / (1 - Self.softwareCutoff)) : next
        if extendsHardwareRange && target == 0 && hardwareAtMinimum {
            applyLowRange(next)
            return
        }
        let id = UUID()
        let work = DispatchWorkItem { [weak self] in
            let actual = control.apply(target).flatMap { (0...1).contains($0) ? $0 : nil }
            DispatchQueue.main.async {
                guard let self, self.write?.id == id else { return }
                self.write = nil
                if let actual { self.confirmedHardwareBrightness = actual }
                self.hardwareAtMinimum = self.extendsHardwareRange && target == 0 && (actual ?? 1) <= 0.015
                if self.pending != nil {
                    self.flush()
                } else if next == 0, self.allowsSoftwareDimming, self.setShade(0) {
                    // 即使读回失败或背光有下限，明确选择零仍应全黑，同时保留硬件失败状态。
                    self.value = 0
                    if (actual ?? 1) > 0.015 { self.markFailed(next) }
                } else if self.hardwareAtMinimum {
                    self.applyLowRange(next)
                } else {
                    self.removeShade()
                    if next == 0 && self.allowsSoftwareDimming { self.markFailed(next) }
                    self.value = self.sliderValue(forHardware: self.confirmedHardwareBrightness)
                    if self.retryValue == nil && (actual == nil || abs(self.confirmedHardwareBrightness - target) > 0.015) {
                        self.markFailed(next)
                    }
                }
            }
        }
        write = (id, work)
        BrightnessHardware.queue.async(execute: work)
    }

    func updateShadeFrame(_ frame: CGRect) { shade?.setFrame(frame, display: true) }
    private func removeShade() { shade?.close(); shade = nil }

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
        removeShade()
    }
}

@MainActor
final class DisplayBrightness: ObservableObject {
    @Published private(set) var rows: [BrightnessRow] = []
    @Published private(set) var isRefreshing = false
    @Published var syncEnabled = false
    private var generation = 0
    private var subscriptions = Set<AnyCancellable>()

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
    }

    func set(_ fraction: Double, for row: BrightnessRow) {
        guard rows.contains(where: { $0 === row }), row.adjustmentRange != nil else { return }
        if syncEnabled { setAll(fraction) }
        else if row.needsAdjustment(fraction) { row.set(fraction) }
    }

    init(rows: [BrightnessRow] = []) {
        self.rows = rows
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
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
            }
        }
    }

    func stop() {
        subscriptions.removeAll()
        generation += 1
        isRefreshing = false
        rows.forEach { $0.disconnect() }
        rows = []
    }
}
