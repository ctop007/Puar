import AppKit
import Darwin
import Foundation
import IOKit

// ── 状态栏可展示的 8 项实时硬件指标枚举 ──

/// 状态栏可勾选展示的 8 项硬件与系统指标。
enum StatusBarMetricKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case logo = "logo"
    case cpuUsage = "cpuUsage"
    case gpuUsage = "gpuUsage"
    case memoryUsage = "memoryUsage"
    case diskUsage = "diskUsage"
    case cpuTemperature = "cpuTemperature"
    case fanSpeed = "fanSpeed"
    case networkSpeed = "networkSpeed"

    var id: String { rawValue }

    /// 设置页与无障碍中文全称。
    var title: String {
        switch self {
        case .logo: "Logo"
        case .cpuUsage: "CPU 占用"
        case .gpuUsage: "GPU 占用"
        case .memoryUsage: "内存占用"
        case .diskUsage: "磁盘占用"
        case .cpuTemperature: "CPU 温度"
        case .fanSpeed: "风扇转速"
        case .networkSpeed: "网速"
        }
    }

    /// 菜单栏双行紧凑排版使用的下标缩写标签。
    var shortLabel: String {
        switch self {
        case .logo: ""
        case .cpuUsage: "CPU"
        case .gpuUsage: "GPU"
        case .memoryUsage: "MEM"
        case .diskUsage: "SSD"
        case .cpuTemperature: "SEN"
        case .fanSpeed: "RPM"
        case .networkSpeed: ""
        }
    }

    /// 对应的 SF Symbols 图标名。
    var symbol: String {
        switch self {
        case .logo: "paperplane.fill"
        case .cpuUsage: "cpu"
        case .gpuUsage: "square.stack.3d.up"
        case .memoryUsage: "memorychip"
        case .diskUsage: "internaldrive"
        case .cpuTemperature: "thermometer.medium"
        case .fanSpeed: "fanblades"
        case .networkSpeed: "arrow.up.arrow.down"
        }
    }

    /// 首帧尚未采样完成时的温和示例/占位主读数。
    var samplePrimaryText: String {
        switch self {
        case .logo: ""
        case .cpuUsage: "12%"
        case .gpuUsage: "8%"
        case .memoryUsage: "56%"
        case .diskUsage: "62%"
        case .cpuTemperature: "45°C"
        case .fanSpeed: "0"
        case .networkSpeed: "↑ 0 B/s"
        }
    }

    /// 首帧尚未采样完成时的次行标签或下行网速占位文本。
    var sampleSecondaryText: String {
        switch self {
        case .networkSpeed: "↓ 0 B/s"
        default: shortLabel
        }
    }

    /// 偏好设置页 8 宫格推荐展示顺序。
    static let preferenceGridOrder: [StatusBarMetricKind] = [
        .logo,
        .memoryUsage,
        .diskUsage,
        .cpuTemperature,
        .fanSpeed,
        .networkSpeed,
        .cpuUsage,
        .gpuUsage
    ]
}

/// 状态栏采样周期预设档位。
enum MetricsSampleCadence: Double, CaseIterable, Identifiable, Sendable {
    case agile = 1.0
    case balanced = 2.0
    case powerSave = 5.0

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .agile: "敏捷 1秒"
        case .balanced: "均衡 2秒（推荐）"
        case .powerSave: "省电 5秒"
        }
    }

    static func nearest(to interval: Double) -> MetricsSampleCadence {
        if interval <= 1.3 { return .agile }
        if interval >= 3.5 { return .powerSave }
        return .balanced
    }
}

// ── 实时硬件原始采样快照与显示级量化快照 ──

/// 单次按需采集得到的原始系统指标读数。
struct SystemLiveMetrics: Equatable, Sendable {
    var cpuUsagePercent: Int?
    var gpuUsagePercent: Int?
    var memoryUsagePercent: Int?
    var memoryUsedBytes: UInt64?
    var memoryTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    var diskUsagePercent: Int?
    var diskUsedBytes: Int64?
    var diskTotalBytes: Int64?
    var cpuTemperatureCelsius: Double?
    var primaryFanRPM: Int?
    var fans: [FanHardwareUnit] = []
    var uploadBytesPerSec: Double?
    var downloadBytesPerSec: Double?

    /// 将指定指标格式化为显示级量化块，微小抖动在量化为整数后不会触发重复渲染。
    func formattedItem(for kind: StatusBarMetricKind) -> StatusBarMetricItemSnapshot {
        switch kind {
        case .logo:
            return StatusBarMetricItemSnapshot(
                kind: .logo,
                primaryText: "",
                secondaryText: "",
                accessibilityText: PuarBrand.name
            )

        case .cpuUsage:
            let text = cpuUsagePercent.map { "\($0)%" } ?? "--%"
            return StatusBarMetricItemSnapshot(
                kind: .cpuUsage,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: "CPU 占用 \(text)"
            )

        case .gpuUsage:
            let text = gpuUsagePercent.map { "\($0)%" } ?? "--%"
            return StatusBarMetricItemSnapshot(
                kind: .gpuUsage,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: "GPU 占用 \(text)"
            )

        case .memoryUsage:
            let text = memoryUsagePercent.map { "\($0)%" } ?? "--%"
            return StatusBarMetricItemSnapshot(
                kind: .memoryUsage,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: "内存占用 \(text)"
            )

        case .diskUsage:
            let text = diskUsagePercent.map { "\($0)%" } ?? "--%"
            return StatusBarMetricItemSnapshot(
                kind: .diskUsage,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: "磁盘占用 \(text)"
            )

        case .cpuTemperature:
            let text: String
            if let temp = cpuTemperatureCelsius, temp.isFinite {
                text = "\(Int(temp.rounded()))°C"
            } else {
                text = "--°C"
            }
            return StatusBarMetricItemSnapshot(
                kind: .cpuTemperature,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: "CPU 温度 \(text)"
            )

        case .fanSpeed:
            let text: String
            if let rpm = primaryFanRPM {
                text = "\(max(0, rpm))"
            } else if !fans.isEmpty {
                text = "\(max(0, fans.map(\.currentRPM).max() ?? 0))"
            } else {
                text = "--"
            }
            return StatusBarMetricItemSnapshot(
                kind: .fanSpeed,
                primaryText: text,
                secondaryText: kind.shortLabel,
                accessibilityText: text == "--" ? "无风扇静音" : "风扇转速 \(text) 转每分"
            )

        case .networkSpeed:
            let rates = MenuBarRates(
                upload: uploadBytesPerSec ?? 0,
                download: downloadBytesPerSec ?? 0
            )
            let upText = "↑ \(rates.upload)"
            let downText = "↓ \(rates.download)"
            return StatusBarMetricItemSnapshot(
                kind: .networkSpeed,
                primaryText: upText,
                secondaryText: downText,
                accessibilityText: "上传 \(rates.upload)，下载 \(rates.download)"
            )
        }
    }
}

/// 单个状态栏展示项的已格式化文本快照。
struct StatusBarMetricItemSnapshot: Equatable, Identifiable, Sendable {
    let kind: StatusBarMetricKind
    var id: StatusBarMetricKind { kind }
    let primaryText: String
    let secondaryText: String
    let accessibilityText: String
}

/// 状态栏显示级量化快照：仅当实际显示字符串或可见性变化时才不相等，从而彻底抑制无效重绘。
struct StatusBarRenderSnapshot: Equatable, Sendable {
    /// 状态栏项当前是否应当挂载显示。
    let isStatusItemVisible: Bool
    /// 按用户勾选顺序排列的已格式化展示块。
    let items: [StatusBarMetricItemSnapshot]

    /// 是否包含品牌 Logo。
    var showsLogo: Bool {
        items.contains { $0.kind == .logo }
    }

    /// 是否仅包含纯 Logo（无任何实时动态数值块）。
    var isLogoOnly: Bool {
        items.count == 1 && items.first?.kind == .logo
    }

    /// 无障碍朗读与悬浮提示汇总文案。
    var accessibilitySummary: String {
        let parts = items.filter { $0.kind != .logo }.map(\.accessibilityText)
        return parts.isEmpty ? PuarBrand.name : parts.joined(separator: " · ")
    }

    /// 将当前快照绘制为适配 macOS 浅色/深色菜单栏的高清模板图像（`isTemplate = true`）。
    @MainActor
    func renderStatusBarImage() -> NSImage {
        if items.isEmpty || isLogoOnly {
            return MenuBarIcon.paper
        }

        let primaryAttrs = SafeDrawingFont.attributes(
            font: SafeDrawingFont.monospacedDigitSystem(ofSize: 9.5, weight: .semibold),
            foregroundColor: .black
        )
        let labelAttrs = SafeDrawingFont.attributes(
            font: SafeDrawingFont.system(ofSize: 7.5, weight: .semibold),
            foregroundColor: NSColor.black.withAlphaComponent(0.78)
        )
        let rateAttrs = SafeDrawingFont.attributes(
            font: SafeDrawingFont.monospacedDigitSystem(ofSize: 9.0, weight: .medium),
            foregroundColor: .black
        )

        let rateArrowWidth = ceil("↑".size(withAttributes: rateAttrs).width)
        let rateValueMaxWidth = max(
            "99.9 M/s".size(withAttributes: rateAttrs).width,
            ">999 G/s".size(withAttributes: rateAttrs).width
        )
        let fixedNetworkWidth = rateArrowWidth + 3 + ceil(rateValueMaxWidth)

        enum Segment {
            case logo(width: CGFloat)
            case dualLine(primary: String, secondary: String, width: CGFloat)
            case network(upValue: String, downValue: String, width: CGFloat)
        }

        var segments: [Segment] = []
        segments.reserveCapacity(items.count)

        for item in items {
            switch item.kind {
            case .logo:
                segments.append(.logo(width: MenuBarIcon.paper.size.width))

            case .networkSpeed:
                let upVal = item.primaryText.hasPrefix("↑ ")
                    ? String(item.primaryText.dropFirst(2))
                    : item.primaryText
                let downVal = item.secondaryText.hasPrefix("↓ ")
                    ? String(item.secondaryText.dropFirst(2))
                    : item.secondaryText
                let actualUp = rateArrowWidth + 3 + ceil(upVal.size(withAttributes: rateAttrs).width)
                let actualDown = rateArrowWidth + 3 + ceil(downVal.size(withAttributes: rateAttrs).width)
                let width = max(fixedNetworkWidth, max(actualUp, actualDown))
                segments.append(.network(upValue: upVal, downValue: downVal, width: width))

            case .cpuUsage, .gpuUsage, .memoryUsage, .diskUsage:
                let minTemplate = "99%".size(withAttributes: primaryAttrs).width
                let pWidth = item.primaryText.size(withAttributes: primaryAttrs).width
                let sWidth = item.secondaryText.size(withAttributes: labelAttrs).width
                segments.append(.dualLine(
                    primary: item.primaryText,
                    secondary: item.secondaryText,
                    width: ceil(max(minTemplate, max(pWidth, sWidth))) + 2
                ))

            case .cpuTemperature:
                let minTemplate = "88°C".size(withAttributes: primaryAttrs).width
                let pWidth = item.primaryText.size(withAttributes: primaryAttrs).width
                let sWidth = item.secondaryText.size(withAttributes: labelAttrs).width
                segments.append(.dualLine(
                    primary: item.primaryText,
                    secondary: item.secondaryText,
                    width: ceil(max(minTemplate, max(pWidth, sWidth))) + 2
                ))

            case .fanSpeed:
                let minTemplate = "2999".size(withAttributes: primaryAttrs).width
                let pWidth = item.primaryText.size(withAttributes: primaryAttrs).width
                let sWidth = item.secondaryText.size(withAttributes: labelAttrs).width
                segments.append(.dualLine(
                    primary: item.primaryText,
                    secondary: item.secondaryText,
                    width: ceil(max(minTemplate, max(pWidth, sWidth))) + 2
                ))
            }
        }

        let itemGap: CGFloat = 5
        let dividerSpan: CGFloat = 9
        var totalWidth: CGFloat = 0
        for idx in segments.indices {
            switch segments[idx] {
            case let .logo(w), let .dualLine(_, _, w), let .network(_, _, w):
                totalWidth += w
            }
            if idx < segments.count - 1 {
                if case .logo = segments[idx] {
                    totalWidth += itemGap
                } else if case .logo = segments[idx + 1] {
                    totalWidth += itemGap
                } else {
                    totalWidth += dividerSpan
                }
            }
        }

        let canvasHeight: CGFloat = 18
        let image = NSImage(size: NSSize(width: max(18, ceil(totalWidth)), height: canvasHeight), flipped: false) { _ in
            var cursorX: CGFloat = 0
            for idx in segments.indices {
                switch segments[idx] {
                case let .logo(w):
                    MenuBarIcon.paper.draw(
                        in: NSRect(origin: NSPoint(x: cursorX, y: 1), size: MenuBarIcon.paper.size)
                    )
                    cursorX += w

                case let .dualLine(primary, secondary, w):
                    let pSize = primary.size(withAttributes: primaryAttrs)
                    let sSize = secondary.size(withAttributes: labelAttrs)
                    let px = cursorX + floor((w - pSize.width) / 2)
                    let sx = cursorX + floor((w - sSize.width) / 2)
                    primary.draw(at: NSPoint(x: px, y: 8.0), withAttributes: primaryAttrs)
                    secondary.draw(at: NSPoint(x: sx, y: -0.5), withAttributes: labelAttrs)
                    cursorX += w

                case let .network(upValue, downValue, w):
                    "↑".draw(at: NSPoint(x: cursorX, y: 8.5), withAttributes: rateAttrs)
                    let upWidth = upValue.size(withAttributes: rateAttrs).width
                    upValue.draw(at: NSPoint(x: cursorX + w - upWidth, y: 8.5), withAttributes: rateAttrs)

                    "↓".draw(at: NSPoint(x: cursorX, y: -0.5), withAttributes: rateAttrs)
                    let downWidth = downValue.size(withAttributes: rateAttrs).width
                    downValue.draw(at: NSPoint(x: cursorX + w - downWidth, y: -0.5), withAttributes: rateAttrs)
                    cursorX += w
                }

                if idx < segments.count - 1 {
                    let leftIsLogo: Bool = {
                        if case .logo = segments[idx] { return true }
                        return false
                    }()
                    let rightIsLogo: Bool = {
                        if case .logo = segments[idx + 1] { return true }
                        return false
                    }()
                    if leftIsLogo || rightIsLogo {
                        cursorX += itemGap
                    } else {
                        let lineX = cursorX + floor(dividerSpan / 2)
                        NSColor.black.withAlphaComponent(0.24).setFill()
                        NSBezierPath.fill(NSRect(x: lineX, y: 3.0, width: 1.0, height: 12.0))
                        cursorX += dividerSpan
                    }
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilitySummary
        return image
    }
}

// ── 零子进程底层 Mach / IOKit / BSD 内核采集引擎 ──

/// 在串行后台队列上执行按需采样的纯内核采集器，隔离差值基线与 30 秒磁盘缓存。
private final class KernelMetricsCollector: @unchecked Sendable {
    private struct InterfaceByteCounter {
        var inBytes: UInt32
        var outBytes: UInt32
    }

    private var previousCPUBusyTicks: UInt64 = 0
    private var previousCPUTotalTicks: UInt64 = 0
    private var hasCPUBaseline = false

    private var previousInterfaceCounters: [String: InterfaceByteCounter] = [:]
    private var previousNetworkTimestamp: TimeInterval?

    private var cachedDiskResult: (percent: Int, used: Int64, total: Int64)?
    private var lastDiskSampleTimestamp: TimeInterval = -1000

    private static let diskCacheTTL: TimeInterval = 30.0
    private static let skippedInterfacePrefixes = [
        "lo", "utun", "awdl", "llw", "gif", "stf", "anpi", "bridge"
    ]

    /// 休眠唤醒后重置瞬时差分基线，避免跨休眠间隔产生失真峰值。
    func resetDeltaBaselines() {
        hasCPUBaseline = false
        previousCPUBusyTicks = 0
        previousCPUTotalTicks = 0
        previousInterfaceCounters.removeAll()
        previousNetworkTimestamp = nil
    }

    /// 仅针对 `requestedKinds` 中包含的指标发起底层内核调用，未请求项保持上一轮值或零开销跳过。
    func collect(requestedKinds: Set<StatusBarMetricKind>, previous: SystemLiveMetrics) -> SystemLiveMetrics {
        var next = previous
        next.memoryTotalBytes = ProcessInfo.processInfo.physicalMemory

        if requestedKinds.contains(.cpuUsage) {
            if let cpu = sampleCPUUsagePercent() {
                next.cpuUsagePercent = cpu
            }
        }

        if requestedKinds.contains(.gpuUsage) {
            if let gpu = Self.sampleGPUUsagePercent() {
                next.gpuUsagePercent = gpu
            } else if next.gpuUsagePercent == nil {
                next.gpuUsagePercent = 0
            }
        }

        if requestedKinds.contains(.memoryUsage) {
            if let mem = Self.sampleMemoryUsage() {
                next.memoryUsagePercent = mem.percent
                next.memoryUsedBytes = mem.usedBytes
            }
        }

        if requestedKinds.contains(.diskUsage) {
            if let disk = sampleDiskUsageCached() {
                next.diskUsagePercent = disk.percent
                next.diskUsedBytes = disk.used
                next.diskTotalBytes = disk.total
            }
        }

        if requestedKinds.contains(.cpuTemperature) {
            next.cpuTemperatureCelsius = AppleSMC.shared.readCPUTemperature()
        }

        if requestedKinds.contains(.fanSpeed) {
            let fans = AppleSMC.shared.readFans()
            next.fans = fans
            next.primaryFanRPM = fans.map(\.currentRPM).max()
        }

        if requestedKinds.contains(.networkSpeed) {
            let rates = sampleNetworkSpeed()
            next.uploadBytesPerSec = rates.upload
            next.downloadBytesPerSec = rates.download
        }

        return next
    }

    // ── 1. CPU 占用：host_processor_info + vm_deallocate 零泄漏实现 ──

    private func sampleCPUUsagePercent() -> Int? {
        guard let first = Self.readRawCPUTicks() else { return nil }
        if !hasCPUBaseline {
            previousCPUBusyTicks = first.busy
            previousCPUTotalTicks = first.total
            hasCPUBaseline = true
            // 首帧尚未建立差分基线时做一次 45 毫秒微差分，确保首次打开界面立即显示真实负载而非空值。
            usleep(45_000)
            guard let second = Self.readRawCPUTicks() else {
                guard first.total > 0 else { return 0 }
                return min(100, max(0, Int((Double(first.busy) / Double(first.total) * 100.0).rounded())))
            }
            let deltaBusy = second.busy >= first.busy ? second.busy - first.busy : 0
            let deltaTotal = second.total >= first.total ? second.total - first.total : 0
            previousCPUBusyTicks = second.busy
            previousCPUTotalTicks = second.total
            guard deltaTotal > 0 else { return 0 }
            return min(100, max(0, Int((Double(deltaBusy) / Double(deltaTotal) * 100.0).rounded())))
        }

        let deltaBusy = first.busy >= previousCPUBusyTicks ? first.busy - previousCPUBusyTicks : 0
        let deltaTotal = first.total >= previousCPUTotalTicks ? first.total - previousCPUTotalTicks : 0
        previousCPUBusyTicks = first.busy
        previousCPUTotalTicks = first.total

        guard deltaTotal > 0 else { return nil }
        let percent = (Double(deltaBusy) / Double(deltaTotal)) * 100.0
        return min(100, max(0, Int(percent.rounded())))
    }

    private static func readRawCPUTicks() -> (busy: UInt64, total: UInt64)? {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return nil }
        defer {
            // 每次调用必须立即通过 vm_deallocate 归还 Mach 内核分配的虚拟内存页，杜绝内存泄漏。
            let byteCount = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteCount)
        }

        var busySum: UInt64 = 0
        var totalSum: UInt64 = 0
        let strideCount = Int(CPU_STATE_MAX)
        for core in 0..<Int(numCPUs) {
            let base = core * strideCount
            let user = UInt64(max(0, info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(max(0, info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(max(0, info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(max(0, info[base + Int(CPU_STATE_IDLE)]))
            let coreBusy = user + system + nice
            busySum += coreBusy
            totalSum += coreBusy + idle
        }
        return (busySum, totalSum)
    }

    // ── 2. GPU 占用：IOAccelerator PerformanceStatistics 读取 ──

    private static func sampleGPUUsagePercent() -> Int? {
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        )
        guard kr == KERN_SUCCESS, iterator != 0 else { return nil }
        defer { IOObjectRelease(iterator) }

        var maxUtilization: Int?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var unmanagedProps: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &unmanagedProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = unmanagedProps?.takeRetainedValue() as? [String: Any],
                  let perf = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }

            let device = numericInt(perf["Device Utilization %"])
            let renderer = numericInt(perf["Renderer Utilization %"])
            let tiler = numericInt(perf["Tiler Utilization %"])

            let candidate: Int? = if let device {
                device
            } else if let renderer, let tiler {
                max(renderer, tiler)
            } else {
                renderer ?? tiler
            }

            if let candidate {
                let clamped = min(100, max(0, candidate))
                maxUtilization = max(maxUtilization ?? 0, clamped)
            }
        }
        return maxUtilization
    }

    private static func numericInt(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let num = value as? NSNumber { return Int(num.doubleValue.rounded()) }
        if let dbl = value as? Double, dbl.isFinite { return Int(dbl.rounded()) }
        return nil
    }

    // ── 3. 内存占用：host_statistics64 HOST_VM_INFO64 ──

    private static func sampleMemoryUsage() -> (percent: Int, usedBytes: UInt64)? {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        var kernelPageSize: vm_size_t = 0
        let pageSize: UInt64
        if host_page_size(mach_host_self(), &kernelPageSize) == KERN_SUCCESS, kernelPageSize > 0 {
            pageSize = UInt64(kernelPageSize)
        } else {
            pageSize = UInt64(max(4096, Int(getpagesize())))
        }
        let usedPages = UInt64(vmStats.active_count)
            + UInt64(vmStats.wire_count)
            + UInt64(vmStats.compressor_page_count)
        let usedBytes = usedPages * pageSize
        let totalBytes = max(1, ProcessInfo.processInfo.physicalMemory)
        let percent = min(100, max(0, Int((Double(usedBytes) / Double(totalBytes) * 100.0).rounded())))
        return (percent, min(usedBytes, totalBytes))
    }

    // ── 4. 磁盘占用：APFS 容量属性优先 + statfs 兜底（30 秒低频缓存） ──

    private func sampleDiskUsageCached() -> (percent: Int, used: Int64, total: Int64)? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedDiskResult, (now - lastDiskSampleTimestamp) < Self.diskCacheTTL {
            return cached
        }

        if let measured = Self.measureRootVolumeUsage() {
            cachedDiskResult = measured
            lastDiskSampleTimestamp = now
            return measured
        }
        return cachedDiskResult
    }

    private static func measureRootVolumeUsage() -> (percent: Int, used: Int64, total: Int64)? {
        let rootURL = URL(fileURLWithPath: "/")
        if let values = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]),
           let totalCap = values.volumeTotalCapacity,
           totalCap > 0 {
            let total = Int64(totalCap)
            let available: Int64
            if let importantAvail = values.volumeAvailableCapacityForImportantUsage, importantAvail > 0 {
                available = importantAvail
            } else if let basicAvail = values.volumeAvailableCapacity {
                available = Int64(basicAvail)
            } else {
                available = 0
            }
            let used = max(0, min(total, total - available))
            let percent = min(100, max(0, Int((Double(used) / Double(total) * 100.0).rounded())))
            return (percent, used, total)
        }

        var fs = statfs()
        guard statfs("/", &fs) == 0, fs.f_blocks > 0 else { return nil }
        let blockSize = Int64(fs.f_bsize)
        let total = Int64(fs.f_blocks) * blockSize
        let available = Int64(fs.f_bavail) * blockSize
        guard total > 0 else { return nil }
        let used = max(0, min(total, total - available))
        let percent = min(100, max(0, Int((Double(used) / Double(total) * 100.0).rounded())))
        return (percent, used, total)
    }

    // ── 5. 网速：getifaddrs 活跃物理接口 + 32 位计数器回绕保护 + 单调时钟 ──

    private func sampleNetworkSpeed() -> (upload: Double, download: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return (0, 0)
        }
        defer { freeifaddrs(firstAddr) }

        var currentCounters: [String: InterfaceByteCounter] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let addr = cursor {
            let entry = addr.pointee
            cursor = entry.ifa_next

            guard let sockAddr = entry.ifa_addr,
                  Int32(sockAddr.pointee.sa_family) == AF_LINK,
                  let rawData = entry.ifa_data else {
                continue
            }

            let flags = Int32(entry.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0 else {
                continue
            }

            let name = String(cString: entry.ifa_name)
            if Self.shouldSkipInterface(name) {
                continue
            }

            let linkData = rawData.assumingMemoryBound(to: if_data.self).pointee
            if let existing = currentCounters[name] {
                currentCounters[name] = InterfaceByteCounter(
                    inBytes: existing.inBytes &+ linkData.ifi_ibytes,
                    outBytes: existing.outBytes &+ linkData.ifi_obytes
                )
            } else {
                currentCounters[name] = InterfaceByteCounter(
                    inBytes: linkData.ifi_ibytes,
                    outBytes: linkData.ifi_obytes
                )
            }
        }

        defer {
            previousInterfaceCounters = currentCounters
            previousNetworkTimestamp = now
        }

        guard let prevTime = previousNetworkTimestamp else {
            return (0, 0)
        }
        let elapsed = now - prevTime
        guard elapsed > 0.05 else {
            return (0, 0)
        }

        var deltaIn: UInt64 = 0
        var deltaOut: UInt64 = 0
        for (name, current) in currentCounters {
            guard let previous = previousInterfaceCounters[name] else { continue }
            deltaIn += UInt64(current.inBytes &- previous.inBytes)
            deltaOut += UInt64(current.outBytes &- previous.outBytes)
        }

        return (
            upload: Double(deltaOut) / elapsed,
            download: Double(deltaIn) / elapsed
        )
    }

    private static func shouldSkipInterface(_ name: String) -> Bool {
        let lower = name.lowercased()
        return skippedInterfacePrefixes.contains { lower.hasPrefix($0) }
    }
}

// ── 状态栏偏好配置与极致低功耗按需采样总控制器 ──

/// 管理状态栏展示偏好、按需合并采样定时器、休眠/锁屏零唤醒保护及显示快照发布的控制器。
@MainActor
final class SystemMetricsController: ObservableObject {
    static let shared = SystemMetricsController()

    /// 「启用状态栏」总开关（默认 `true`）。
    @Published var enabled: Bool {
        didSet {
            guard !suppressPersistence, enabled != oldValue else { return }
            defaults.set(enabled, forKey: keyPrefix + "enabled")
            evaluateScheduleAndPublish()
        }
    }

    /// 「打开主界面时显示状态栏」（默认 `true`；设为 `false` 时主工作台窗口可见则隐藏状态栏）。
    @Published var showWhenMainOpen: Bool {
        didSet {
            guard !suppressPersistence, showWhenMainOpen != oldValue else { return }
            defaults.set(showWhenMainOpen, forKey: keyPrefix + "showWhenMainOpen")
            evaluateScheduleAndPublish()
        }
    }

    /// 「开机时显示状态栏」（默认 `true`）。
    @Published var showAtLaunch: Bool {
        didSet {
            guard !suppressPersistence, showAtLaunch != oldValue else { return }
            defaults.set(showAtLaunch, forKey: keyPrefix + "showAtLaunch")
        }
    }

    /// 用户按顺序勾选的状态栏展示项列表（默认仅 `[.logo]`，零后台采样唤醒）。
    @Published var selectedMetrics: [StatusBarMetricKind] {
        didSet {
            guard !suppressPersistence else { return }
            let normalized = Self.normalizeSelectedMetrics(selectedMetrics)
            if normalized != selectedMetrics {
                suppressPersistence = true
                selectedMetrics = normalized
                suppressPersistence = false
            }
            guard selectedMetrics != oldValue else { return }
            defaults.set(selectedMetrics.map(\.rawValue), forKey: keyPrefix + "selectedMetrics")
            evaluateScheduleAndPublish(triggerImmediateSampleIfNeeded: true)
        }
    }

    /// 采样间隔秒数（敏捷 `1.0` 秒 / 均衡 `2.0` 秒默认 / 省电 `5.0` 秒）。
    @Published var sampleInterval: Double {
        didSet {
            guard !suppressPersistence else { return }
            let clamped = min(10.0, max(0.5, sampleInterval))
            if abs(clamped - sampleInterval) > 0.001 {
                suppressPersistence = true
                sampleInterval = clamped
                suppressPersistence = false
            }
            guard abs(sampleInterval - oldValue) > 0.001 else { return }
            defaults.set(sampleInterval, forKey: keyPrefix + "sampleInterval")
            if samplingTimer != nil {
                restartTimer()
            }
        }
    }

    /// 最新采集到的系统硬件原始读数（供设置预览页与工作台风扇页实时消费）。
    @Published private(set) var liveMetrics = SystemLiveMetrics()

    /// 最新显示级量化快照。
    @Published private(set) var renderSnapshot: StatusBarRenderSnapshot

    /// 主工作台窗口当前是否处于可见且非最小化状态。
    @Published private(set) var isMainWindowVisible: Bool = false

    /// 系统当前是否处于休眠、息屏或锁屏节电暂停状态。
    @Published private(set) var isSystemSleeping: Bool = false

    /// 当前活跃的前台交互预览订阅数（如状态栏偏好设置页或工作台散热页打开时 > 0）。
    @Published private(set) var activeSubscribers: Int = 0

    /// 仅当 `StatusBarRenderSnapshot` 发生实质可见变化时触发的回调，供主控刷新 `NSStatusItem`。
    var onSnapshotChanged: ((StatusBarRenderSnapshot) -> Void)?

    /// 后台合并采样定时器当前是否处于激活运行态（默认仅 `[.logo]` 时严格为 `false`）。
    var isSamplingTimerActive: Bool {
        samplingTimer != nil
    }

    /// 状态栏项在综合开关与主窗口策略后是否应当显示。
    var isStatusItemEffectivelyVisible: Bool {
        enabled && (showWhenMainOpen || !isMainWindowVisible)
    }

    /// 当前勾选列表中是否包含除 `.logo` 以外的任何动态实时指标。
    var hasRealtimeSelectedMetrics: Bool {
        selectedMetrics.contains { $0 != .logo }
    }

    private let defaults: UserDefaults
    private let keyPrefix: String
    private var suppressPersistence = false

    private let samplerQueue = DispatchQueue(
        label: "com.tiwei.puar.system-metrics-sampler",
        qos: .utility
    )
    private let collector = KernelMetricsCollector()
    private var samplingTimer: DispatchSourceTimer?
    private var sampleGeneration: UInt64 = 0
    private var isSampleInFlight = false

    private var systemSleepFlag = false
    private var screenSleepFlag = false
    private var screenLockFlag = false
    private var manualSleepFlag = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "monitor.statusBar.",
        autoObserveSystemPower: Bool = true
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix

        let savedShowAtLaunch = defaults.object(forKey: keyPrefix + "showAtLaunch") as? Bool ?? true
        let savedEnabled: Bool
        if let explicitEnabled = defaults.object(forKey: keyPrefix + "enabled") as? Bool {
            savedEnabled = explicitEnabled
        } else {
            savedEnabled = savedShowAtLaunch
        }
        let savedShowWhenMainOpen = defaults.object(forKey: keyPrefix + "showWhenMainOpen") as? Bool ?? true

        let savedMetrics: [StatusBarMetricKind] = {
            guard let rawList = defaults.stringArray(forKey: keyPrefix + "selectedMetrics") else {
                return [.logo]
            }
            let parsed = rawList.compactMap(StatusBarMetricKind.init(rawValue:))
            return Self.normalizeSelectedMetrics(parsed)
        }()

        let savedInterval: Double = {
            let raw = defaults.double(forKey: keyPrefix + "sampleInterval")
            return raw >= 0.5 ? min(10.0, raw) : 2.0
        }()

        self.enabled = savedEnabled
        self.showWhenMainOpen = savedShowWhenMainOpen
        self.showAtLaunch = savedShowAtLaunch
        self.selectedMetrics = savedMetrics
        self.sampleInterval = savedInterval

        let initialVisible = savedEnabled && savedShowWhenMainOpen
        let initialItems = savedMetrics.map { SystemLiveMetrics().formattedItem(for: $0) }
        self.renderSnapshot = StatusBarRenderSnapshot(
            isStatusItemVisible: initialVisible,
            items: initialItems
        )

        if autoObserveSystemPower {
            installPowerAndLockObservers()
        }

        // 冷启动低功耗铁律：默认仅勾选 [.logo] 时绝不启动定时器或发起任何采样，保持 0 次空载唤醒。
        if shouldRunSamplingTimer {
            startTimer(sampleImmediately: true)
        }
    }

    deinit {
        samplingTimer?.cancel()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        let distCenter = DistributedNotificationCenter.default()
        for token in distributedObservers {
            distCenter.removeObserver(token)
        }
    }

    // ── 外部生命周期与订阅控制 ──

    /// 打开状态栏设置页或风扇散热页时调用，按需激活全指标实时预览采样。
    func beginInteractivePreview() {
        activeSubscribers += 1
        evaluateScheduleAndPublish(triggerImmediateSampleIfNeeded: true)
    }

    /// 关闭状态栏设置页或风扇散热页时调用，若无实时状态栏指标则立即停表回归零唤醒。
    func endInteractivePreview() {
        activeSubscribers = max(0, activeSubscribers - 1)
        evaluateScheduleAndPublish()
    }

    /// 由主窗口控制器同步主工作台窗口当前是否展开可见。
    func setMainWindowVisible(_ visible: Bool) {
        guard isMainWindowVisible != visible else { return }
        isMainWindowVisible = visible
        evaluateScheduleAndPublish(triggerImmediateSampleIfNeeded: visible == false)
    }

    /// 显式标记系统进入或退出休眠/息屏节电状态，休眠期立即冻结全部定时器。
    func setSystemSleeping(_ sleeping: Bool) {
        manualSleepFlag = sleeping
        refreshAggregatedSleepState()
    }

    /// 应用冷启动时根据「开机时显示状态栏」偏好校准启用状态。
    func applyLaunchPolicyIfNeeded() {
        if !showAtLaunch && enabled {
            enabled = false
        }
    }

    /// 手动请求立即刷新一次当前所需指标。
    func refreshNow() {
        let kinds = activeRequestedMetricKinds
        guard !kinds.isEmpty else { return }
        triggerAsyncSample(for: kinds)
    }

    // ── 指标勾选与顺序调整便捷方法 ──

    func isSelected(_ kind: StatusBarMetricKind) -> Bool {
        selectedMetrics.contains(kind)
    }

    /// 切换单项指标勾选状态；若用户取消最后一项则自动保底保留 `.logo`，避免菜单栏入口彻底丢失。
    func toggleMetric(_ kind: StatusBarMetricKind) {
        var updated = selectedMetrics
        if let index = updated.firstIndex(of: kind) {
            updated.remove(at: index)
            if updated.isEmpty {
                updated = [.logo]
            }
        } else {
            updated.append(kind)
        }
        selectedMetrics = updated
    }

    /// 微调已勾选指标在菜单栏上的先后显示顺序（`offset` 传 `-1` 左移，`+1` 右移）。
    func moveMetric(_ kind: StatusBarMetricKind, offset: Int) {
        guard let index = selectedMetrics.firstIndex(of: kind) else { return }
        let target = index + offset
        guard selectedMetrics.indices.contains(target) else { return }
        var updated = selectedMetrics
        updated.swapAt(index, target)
        selectedMetrics = updated
    }

    /// 恢复为最省电的纯 Logo 默认展示配置。
    func resetSelectedMetricsToDefault() {
        selectedMetrics = [.logo]
    }

    // ── 内部定时器调度与快照去重发布 ──

    private var shouldRunSamplingTimer: Bool {
        guard !isSystemSleeping else { return false }
        if activeSubscribers > 0 {
            return true
        }
        return isStatusItemEffectivelyVisible && hasRealtimeSelectedMetrics
    }

    private var activeRequestedMetricKinds: Set<StatusBarMetricKind> {
        if activeSubscribers > 0 {
            return Set(StatusBarMetricKind.allCases.filter { $0 != .logo })
        }
        guard isStatusItemEffectivelyVisible else { return [] }
        return Set(selectedMetrics.filter { $0 != .logo })
    }

    private static func normalizeSelectedMetrics(_ list: [StatusBarMetricKind]) -> [StatusBarMetricKind] {
        var seen = Set<StatusBarMetricKind>()
        var unique: [StatusBarMetricKind] = []
        for item in list where seen.insert(item).inserted {
            unique.append(item)
        }
        return unique.isEmpty ? [.logo] : unique
    }

    private func evaluateScheduleAndPublish(triggerImmediateSampleIfNeeded: Bool = false) {
        if shouldRunSamplingTimer {
            if samplingTimer == nil {
                startTimer(sampleImmediately: true)
            } else if triggerImmediateSampleIfNeeded {
                refreshNow()
            }
        } else {
            stopTimer()
        }
        publishRenderSnapshotIfNeeded()
    }

    private func startTimer(sampleImmediately: Bool) {
        stopTimer()
        let timer = DispatchSource.makeTimerSource(queue: samplerQueue)
        let interval = max(0.5, sampleInterval)
        let leewayMs = max(100, Int((interval * 150.0).rounded()))
        let firstDeadline: DispatchTime = sampleImmediately ? .now() : (.now() + interval)
        timer.schedule(
            deadline: firstDeadline,
            repeating: interval,
            leeway: .milliseconds(leewayMs)
        )
        let generation = sampleGeneration
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.sampleGeneration == generation else { return }
                self.handleTimerTick()
            }
        }
        samplingTimer = timer
        timer.resume()
    }

    private func restartTimer() {
        guard shouldRunSamplingTimer else {
            stopTimer()
            return
        }
        startTimer(sampleImmediately: false)
    }

    private func stopTimer() {
        sampleGeneration &+= 1
        samplingTimer?.cancel()
        samplingTimer = nil
        isSampleInFlight = false
    }

    private func handleTimerTick() {
        guard shouldRunSamplingTimer else {
            stopTimer()
            return
        }
        let kinds = activeRequestedMetricKinds
        guard !kinds.isEmpty else {
            stopTimer()
            return
        }
        triggerAsyncSample(for: kinds)
    }

    private func triggerAsyncSample(for kinds: Set<StatusBarMetricKind>) {
        guard !isSampleInFlight else { return }
        isSampleInFlight = true
        let snapshotBaseline = liveMetrics
        let generation = sampleGeneration
        let collectorRef = collector

        samplerQueue.async { [weak self] in
            let measured = collectorRef.collect(requestedKinds: kinds, previous: snapshotBaseline)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSampleInFlight = false
                guard self.sampleGeneration == generation, !self.isSystemSleeping else { return }
                if self.liveMetrics != measured {
                    self.liveMetrics = measured
                }
                self.publishRenderSnapshotIfNeeded()
            }
        }
    }

    private func publishRenderSnapshotIfNeeded() {
        let nextSnapshot = StatusBarRenderSnapshot(
            isStatusItemVisible: isStatusItemEffectivelyVisible,
            items: selectedMetrics.map { liveMetrics.formattedItem(for: $0) }
        )
        guard nextSnapshot != renderSnapshot else { return }
        renderSnapshot = nextSnapshot
        onSnapshotChanged?(nextSnapshot)
    }

    // ── 系统休眠 / 息屏 / 锁屏零唤醒监听 ──

    private func installPowerAndLockObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.systemSleepFlag = true
                    self?.refreshAggregatedSleepState()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.systemSleepFlag = false
                    self?.refreshAggregatedSleepState()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.screenSleepFlag = true
                    self?.refreshAggregatedSleepState()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.screenSleepFlag = false
                    self?.refreshAggregatedSleepState()
                }
            }
        )

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.screenLockFlag = true
                    self?.refreshAggregatedSleepState()
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.screenLockFlag = false
                    self?.refreshAggregatedSleepState()
                }
            }
        )
    }

    private func refreshAggregatedSleepState() {
        let sleeping = manualSleepFlag || systemSleepFlag || screenSleepFlag || screenLockFlag
        guard sleeping != isSystemSleeping else { return }
        isSystemSleeping = sleeping
        if sleeping {
            stopTimer()
        } else {
            let collectorRef = collector
            samplerQueue.async {
                collectorRef.resetDeltaBaselines()
            }
            evaluateScheduleAndPublish(triggerImmediateSampleIfNeeded: true)
        }
    }
}
