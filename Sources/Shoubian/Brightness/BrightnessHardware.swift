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
                let target = Int((fraction * Double(maximum)).rounded())
                guard device.set(target) else { return nil }
                // 部分屏幕应用亮度较慢，第一次可能读到上一次的值。
                var last: Double?
                for delay: useconds_t in [50_000, 120_000] {
                    usleep(delay)
                    guard let level = device.readLevel() else { continue }
                    last = Double(level.current) / Double(level.maximum)
                    if level.current == target { break }
                }
                return last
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
        let bytes: [UInt8] = [0x84, 3, 0x10, UInt8(level >> 8), UInt8(level & 255)]
        let first = send(bytes)
        usleep(10_000)
        return send(bytes) || first
    }
}
