import AppKit
import CoreGraphics
import Foundation
import IOKit

/// 硬件读写共用串行队列，部分显示器需约 50 毫秒才能响应 DDC 请求。
enum BrightnessHardware {
    static let queue = DispatchQueue(label: "com.tiwei.puar.brightness", qos: .userInitiated)

    private typealias NativeGet = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias NativeSet = @convention(c) (UInt32, Float) -> Int32
    private typealias CanChange = @convention(c) (UInt32) -> Bool
    private static let framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let read = symbol(framework, "DisplayServicesGetBrightness", NativeGet.self)
    private static let write = symbol(framework, "DisplayServicesSetBrightness", NativeSet.self)
    private static let canChange = symbol(framework, "DisplayServicesCanChangeBrightness", CanChange.self)

    fileprivate static func symbol<T>(_ library: UnsafeMutableRawPointer?, _ name: String, _ type: T.Type) -> T? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: T.self)
    }

    struct Control: Sendable {
        let apply: @Sendable (Double) -> Double?

        static func native(_ id: CGDirectDisplayID) -> Self {
            Self { fraction in
                guard write?(id, Float(fraction)) == 0 else { return nil }
                var value: Float = 0
                guard read?(id, &value) == 0, (0...1).contains(value) else { return nil }
                return Double(value)
            }
        }

        static func ddc(_ device: DDCBrightness, maximum: Int) -> Self {
            Self { fraction in
                let target = max(0, min(maximum, Int((fraction * Double(maximum)).rounded())))
                // 对齐 BetterDisplay / MonitorControl 策略：写入成功后直接返回目标值，避免写后回读阻塞并防止读到渐变中途旧值导致滑块回弹。
                guard device.set(target) else { return nil }
                return Double(target) / Double(maximum)
            }
        }
    }

    static func probe(_ ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: (Control, Double)] {
        var found: [CGDirectDisplayID: (Control, Double)] = [:]
        for id in ids {
            var value: Float = 0
            if canChange?(id) == true, write != nil, read?(id, &value) == 0, (0...1).contains(value) {
                found[id] = (.native(id), Double(value))
            }
        }
        #if arch(arm64)
        let external = ids.filter { CGDisplayIsBuiltin($0) == 0 }
        if external.contains(where: { found[$0] == nil }) {
            let devices = Dictionary(grouping: DDCBrightness.connected(), by: \.identity)
            let screens = Dictionary(grouping: external, by: DisplayIdentity.init)
            for (identity, matches) in screens {
                guard matches.count == 1, let id = matches.first, found[id] == nil,
                      let ports = devices[identity], ports.count == 1, let device = ports.first,
                      let level = device.readLevel() else { continue }
                found[id] = (.ddc(device, maximum: level.maximum), Double(level.current) / Double(level.maximum))
            }
        }
        #endif
        return found
    }
}

private struct DisplayIdentity: Hashable {
    let vendor, model, serial: UInt32

    init(_ id: CGDirectDisplayID) {
        vendor = CGDisplayVendorNumber(id)
        model = CGDisplayModelNumber(id)
        serial = CGDisplaySerialNumber(id)
    }

    init?(edid: [UInt8]) {
        guard edid.count == 128, edid.prefix(8).elementsEqual([0, 255, 255, 255, 255, 255, 255, 0]),
              edid.reduce(UInt8(0), &+) == 0 else { return nil }
        vendor = UInt32(edid[8]) << 8 | UInt32(edid[9])
        model = UInt32(edid[11]) << 8 | UInt32(edid[10])
        serial = (0..<4).reduce(0) { $0 | UInt32(edid[12 + $1]) << ($1 * 8) }
    }
}

/// 苹果芯片上的 I²C 通信参考 waydabber/m1ddc，仅使用亮度控制码 VCP 0x10。
final class DDCBrightness: @unchecked Sendable {
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private static let kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
    private static let create = BrightnessHardware.symbol(kit, "IOAVServiceCreateWithService", Create.self)
    private static let receive = BrightnessHardware.symbol(kit, "IOAVServiceReadI2C", Transfer.self)
    private static let send = BrightnessHardware.symbol(kit, "IOAVServiceWriteI2C", Transfer.self)

    fileprivate let identity: DisplayIdentity
    private let service: CFTypeRef
    private let address: UInt32

    private init?(proxy: io_service_t) {
        guard IORegistryEntryCreateCFProperty(proxy, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String == "External",
              let service = Self.create?(nil, proxy)?.takeRetainedValue() else { return nil }
        var edid = [UInt8](repeating: 0, count: 128)
        guard Self.receive?(service, 0x50, 0, &edid, 128) == kIOReturnSuccess,
              let identity = DisplayIdentity(edid: edid) else { return nil }
        self.identity = identity
        self.service = service
        var parent: io_registry_entry_t = 0
        var provider: String?
        if IORegistryEntryGetParentEntry(proxy, kIOServicePlane, &parent) == KERN_SUCCESS {
            provider = IORegistryEntryCreateCFProperty(parent, "EPICProviderClass" as CFString, nil, 0)?.takeRetainedValue() as? String
            IOObjectRelease(parent)
        }
        address = provider == "AppleDCPMCDP29XX" ? 0xb7 : 0x37
    }

    fileprivate static func connected() -> [DDCBrightness] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [DDCBrightness] = []
        while case let proxy = IOIteratorNext(iterator), proxy != 0 {
            if let device = DDCBrightness(proxy: proxy) { devices.append(device) }
            IOObjectRelease(proxy)
        }
        return devices
    }

    private func send(_ bytes: [UInt8]) -> Bool {
        var packet = bytes + [bytes.reduce(0x6e ^ 0x51, ^)]
        let length = UInt32(packet.count)
        return Self.send?(service, address, 0x51, &packet, length) == kIOReturnSuccess
    }

    static func parse(_ bytes: [UInt8]) -> (current: Int, maximum: Int)? {
        guard bytes.count >= 11, bytes.prefix(5).elementsEqual([0x6e, 0x88, 2, 0, 0x10]),
              bytes.prefix(11).reduce(0x50, ^) == 0 else { return nil }
        let maximum = Int(bytes[6]) << 8 | Int(bytes[7])
        let current = Int(bytes[8]) << 8 | Int(bytes[9])
        return maximum > 0 && current <= maximum ? (current, maximum) : nil
    }

    fileprivate func readLevel() -> (current: Int, maximum: Int)? {
        // 从地址 0x51 读取响应时，部分转接器会返回 DDC 空报文。
        for offset: UInt32 in [0, 0, 0x51] {
            usleep(10_000)
            _ = send([0x82, 1, 0x10])
            usleep(10_000)
            guard send([0x82, 1, 0x10]) else { continue }
            usleep(50_000)
            var bytes = [UInt8](repeating: 0, count: 11)
            if Self.receive?(service, address, offset, &bytes, 11) == kIOReturnSuccess,
               let level = Self.parse(bytes) { return level }
        }
        return nil
    }

    fileprivate func set(_ level: Int) -> Bool {
        let clamped = min(0xFFFF, max(0, level))
        let bytes: [UInt8] = [0x84, 3, 0x10, UInt8(clamped >> 8), UInt8(clamped & 255)]
        var anySucceeded = false
        for attempt in 0..<3 {
            usleep(10_000)
            let first = send(bytes)
            usleep(10_000)
            let second = send(bytes)
            if first && second { return true }
            if first || second { anySucceeded = true }
            if attempt < 2 { usleep(20_000) }
        }
        return anySucceeded
    }
}

/// 通过 CoreGraphics 显卡硬件色彩查找表（LUT）调节显示器输出信号增益，并配合 1×1 透明触发窗迫使 Apple Silicon DCP 立即提交硬件 LUT。
@MainActor
final class DisplayColorTable {
    static let shared = DisplayColorTable()

    private static let tableCapacity: UInt32 = 256

    private struct Baseline {
        let count: UInt32
        let red: [CGGammaValue]
        let green: [CGGammaValue]
        let blue: [CGGammaValue]
    }

    private var baselines: [CGDirectDisplayID: Baseline] = [:]
    private var gains: [CGDirectDisplayID: Double] = [:]
    private var enforcers: [CGDirectDisplayID: NSWindow] = [:]
    private var toggleState = false

    private init() {}

    func isSupported(_ id: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsInMirrorSet(id) == 0 else { return false }
        var red = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var green = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var blue = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var count: UInt32 = 0
        let status = CGGetDisplayTransferByTable(id, Self.tableCapacity, &red, &green, &blue, &count)
        return status == .success && count >= 2
    }

    func currentGain(for id: CGDirectDisplayID) -> Double? {
        gains[id]
    }

    private func captureBaseline(for id: CGDirectDisplayID) -> Baseline? {
        guard CGDisplayIsInMirrorSet(id) == 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var green = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var blue = [CGGammaValue](repeating: 0, count: Int(Self.tableCapacity))
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, Self.tableCapacity, &red, &green, &blue, &count) == .success,
              count >= 2 else {
            return nil
        }
        let sampleCount = Int(min(count, Self.tableCapacity))
        let rSlice = Array(red.prefix(sampleCount))
        let gSlice = Array(green.prefix(sampleCount))
        let bSlice = Array(blue.prefix(sampleCount))
        let peak = max(rSlice.max() ?? 0, gSlice.max() ?? 0, bSlice.max() ?? 0)
        if peak >= 0.98 {
            return Baseline(count: UInt32(sampleCount), red: rSlice, green: gSlice, blue: bSlice)
        }
        if peak > 0.05 {
            // 采样时若屏幕已被压暗，按峰值归一化还原满亮度基准曲线，避免下次恢复后亮度永久偏暗。
            let inv = 1 / peak
            return Baseline(
                count: UInt32(sampleCount),
                red: rSlice.map { min(1, $0 * inv) },
                green: gSlice.map { min(1, $0 * inv) },
                blue: bSlice.map { min(1, $0 * inv) }
            )
        }
        // 当前查找表接近全零时，使用线性基准曲线兜底。
        let denominator = CGGammaValue(max(1, sampleCount - 1))
        let linear = (0..<sampleCount).map { CGGammaValue($0) / denominator }
        return Baseline(count: UInt32(sampleCount), red: linear, green: linear, blue: linear)
    }

    func setGain(_ gain: Double, for id: CGDirectDisplayID) -> Bool {
        let clamped = min(1, max(0, gain))
        if clamped >= 0.999 {
            if let base = baselines[id] {
                var r = base.red
                var g = base.green
                var b = base.blue
                _ = CGSetDisplayTransferByTable(id, base.count, &r, &g, &b)
                nudgeEnforcer(for: id)
                closeEnforcer(for: id)
                baselines.removeValue(forKey: id)
                gains.removeValue(forKey: id)
                return true
            }
            if gains.removeValue(forKey: id) != nil {
                closeEnforcer(for: id)
                return true
            }
            return isSupported(id)
        }
        guard let base = baselines[id] ?? captureBaseline(for: id) else { return false }
        if baselines[id] == nil {
            baselines[id] = base
        }
        let factor = CGGammaValue(clamped)
        var scaledR = base.red.map { $0 * factor }
        var scaledG = base.green.map { $0 * factor }
        var scaledB = base.blue.map { $0 * factor }
        guard CGSetDisplayTransferByTable(id, base.count, &scaledR, &scaledG, &scaledB) == .success else {
            return false
        }
        gains[id] = clamped
        nudgeEnforcer(for: id)
        return true
    }

    func restore(for id: CGDirectDisplayID) {
        guard baselines[id] != nil || gains[id] != nil || enforcers[id] != nil else { return }
        if let base = baselines.removeValue(forKey: id) {
            var r = base.red
            var g = base.green
            var b = base.blue
            _ = CGSetDisplayTransferByTable(id, base.count, &r, &g, &b)
            nudgeEnforcer(for: id)
        }
        gains.removeValue(forKey: id)
        closeEnforcer(for: id)
    }

    func restoreAll() {
        let ids = Set(baselines.keys).union(gains.keys).union(enforcers.keys)
        for id in ids {
            restore(for: id)
        }
    }

    private func nudgeEnforcer(for id: CGDirectDisplayID) {
        guard let screen = NSScreen.screens.first(where: { $0.captureDisplayID == id }) else { return }
        let frame = CGRect(origin: screen.frame.origin, size: CGSize(width: 1, height: 1))
        let window: NSWindow
        if let existing = enforcers[id] {
            window = existing
            if window.frame != frame {
                window.setFrame(frame, display: false)
            }
        } else {
            let created = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            created.isReleasedWhenClosed = false
            created.isOpaque = false
            created.hasShadow = false
            created.ignoresMouseEvents = true
            created.canHide = false
            created.hidesOnDeactivate = false
            created.sharingType = .none
            created.backgroundColor = .black
            created.level = .screenSaver
            created.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            created.setAccessibilityElement(false)
            enforcers[id] = created
            window = created
        }
        // 在极低透明度之间切换触发合成器重绘，促使 Apple Silicon 显示控制器在静态桌面下也立即锁存新 LUT。
        toggleState.toggle()
        window.alphaValue = toggleState ? 0.01 : 0.02
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    private func closeEnforcer(for id: CGDirectDisplayID) {
        guard let window = enforcers.removeValue(forKey: id) else { return }
        window.orderOut(nil)
        window.close()
    }
}
