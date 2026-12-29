import Darwin
import Foundation
import IOKit

// ── AppleSMC 内核选择器与指令常量 ──

/// AppleSMC 用户态客户端内核方法选择器。
let kSMCHandleYPCEvent: UInt32 = 2
/// 读取指定 SMC 键值。
let kSMCReadKey: UInt8 = 5
/// 写入指定 SMC 键值（需 root 权限）。
let kSMCWriteKey: UInt8 = 6
/// 按索引查询 SMC 键名。
let kSMCGetKeyFromIndex: UInt8 = 8
/// 查询指定 SMC 键的数据长度与数据类型描述。
let kSMCGetKeyInfo: UInt8 = 9

/// AppleSMC 交互与硬件温控错误定义。
enum AppleSMCError: LocalizedError, Equatable, Sendable {
    case serviceNotFound
    case connectionFailed(kern_return_t)
    case ioCallFailed(kern_return_t)
    case smcError(result: UInt8, key: String)
    case keyNotFound(String)
    case unsupportedDataType(key: String, dataType: String)
    case encodingFailed(key: String, dataType: String)
    case noFansAvailable
    case privilegeRequired

    var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "未找到 AppleSMC 硬件管理服务。"
        case let .connectionFailed(code):
            return "无法建立 AppleSMC 内核连接（错误码：\(code)）。"
        case let .ioCallFailed(code):
            return "AppleSMC 内核调用失败（错误码：\(code)）。"
        case let .smcError(result, key):
            return "SMC 键 \(key) 操作返回异常状态（代码：\(result)）。"
        case let .keyNotFound(key):
            return "当前机型不存在 SMC 键 \(key)。"
        case let .unsupportedDataType(key, dataType):
            return "SMC 键 \(key) 的数据类型 \(dataType) 暂不支持。"
        case let .encodingFailed(key, dataType):
            return "无法为 SMC 键 \(key) 编码 \(dataType) 类型数据。"
        case .noFansAvailable:
            return "当前 Mac 采用无风扇被动散热架构，无可调速风扇。"
        case .privilegeRequired:
            return "写入风扇转速需要管理员特权服务支持。"
        }
    }
}

/// 与 macOS x86_64 及 arm64 内核 `AppleSMC` 驱动 ABI 严格对齐的 80 字节参数结构体。
struct SMCKeyData: Sendable {
    struct Vers: Sendable, Equatable {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    struct PLimitData: Sendable, Equatable {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    struct KeyInfo: Sendable, Equatable {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        /// 显式补齐 C 结构体尾部 3 字节对齐填充，防止 Swift 尾随空间合并导致后续字段偏移错位。
        private var reserved0: UInt8 = 0
        private var reserved1: UInt16 = 0

        init(dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0) {
            self.dataSize = dataSize
            self.dataType = dataType
            self.dataAttributes = dataAttributes
        }
    }

    typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    var key: UInt32 = 0
    var vers: Vers = Vers()
    /// 显式补齐 2 字节对齐填充，确保 `pLimitData` 严格位于偏移量 12。
    private var versPadding: UInt16 = 0
    var pLimitData: PLimitData = PLimitData()
    var keyInfo: KeyInfo = KeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    /// 显式补齐 1 字节对齐填充，确保 `data32` 严格位于偏移量 44、`bytes` 位于偏移量 48。
    private var data8Padding: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    )

    /// 读取前 `count` 个缓冲字节。
    func byteArray(count: Int) -> [UInt8] {
        let clamped = min(max(0, count), 32)
        guard clamped > 0 else { return [] }
        return withUnsafeBytes(of: bytes) { raw in
            Array(raw.prefix(clamped))
        }
    }

    /// 将字节数组写入 32 字节固定缓冲区。
    mutating func setBytes(_ source: [UInt8]) {
        bytes = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
        let count = min(source.count, 32)
        guard count > 0 else { return }
        withUnsafeMutableBytes(of: &bytes) { dst in
            for idx in 0..<count {
                dst[idx] = source[idx]
            }
        }
    }

    // ── FourCC 与 SMC 数据类型编解码 ──

    /// 将 4 字符 SMC 键名或类型名转换为大端 32 位无符号整数。
    static func fourCC(_ text: String) -> UInt32 {
        var result: UInt32 = 0
        var count = 0
        for byte in text.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
            count += 1
        }
        while count < 4 {
            result = (result << 8) | 0x20
            count += 1
        }
        return result
    }

    /// 将 32 位 FourCC 还原为可读的 4 字符字符串。
    static func fourCCString(_ code: UInt32) -> String {
        let raw: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: raw, encoding: .ascii) ?? String(format: "%08X", code)
    }

    static let typeFLT = fourCC("flt ")
    static let typeFPE2 = fourCC("fpe2")
    static let typeSP78 = fourCC("sp78")
    static let typeUI8 = fourCC("ui8 ")
    static let typeUI16 = fourCC("ui16")
    static let typeUI32 = fourCC("ui32")
    static let typeSI8 = fourCC("si8 ")
    static let typeSI16 = fourCC("si16")
    static let typeFP88 = fourCC("fp88")
    static let typeFLAG = fourCC("flag")

    /// 自动识别并解码 SMC 常见数值格式（`flt `、`fpe2`、`sp78`、`ui8 `、`ui16`、`ui32` 等）。
    static func decodeNumericValue(dataType: UInt32, dataSize: UInt32, bytes: [UInt8]) -> Double? {
        let size = min(Int(dataSize), bytes.count)
        guard size > 0 else { return nil }

        switch dataType {
        case typeFLT:
            guard size >= 4 else { return nil }
            if bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0 {
                return 0.0
            }
            let leBits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let leFloat = Float(bitPattern: leBits)
            if leFloat.isFinite && abs(leFloat) >= 1e-3 && abs(leFloat) <= 1e6 {
                return Double(leFloat)
            }
            let beBits = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            let beFloat = Float(bitPattern: beBits)
            if beFloat.isFinite && abs(beFloat) >= 1e-3 && abs(beFloat) <= 1e6 {
                return Double(beFloat)
            }
            return leFloat.isFinite ? Double(leFloat) : nil

        case typeFPE2:
            guard size >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0

        case typeSP78:
            guard size >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0

        case typeFP88:
            guard size >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 256.0

        case typeUI8, typeFLAG:
            return Double(bytes[0])

        case typeSI8:
            return Double(Int8(bitPattern: bytes[0]))

        case typeUI16:
            guard size >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw)

        case typeSI16:
            guard size >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw)

        case typeUI32:
            guard size >= 4 else { return nil }
            let raw = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(raw)

        default:
            return nil
        }
    }

    /// 将目标浮点值按指定 SMC 数据类型编码为原始字节序列。
    static func encodeNumericValue(
        _ value: Double,
        dataType: UInt32,
        dataSize: UInt32,
        preferBigEndianFloat: Bool = false
    ) -> [UInt8]? {
        guard value.isFinite else { return nil }

        switch dataType {
        case typeFLT:
            guard dataSize >= 4 else { return nil }
            let bits = Float(value).bitPattern
            if preferBigEndianFloat {
                return [
                    UInt8((bits >> 24) & 0xFF),
                    UInt8((bits >> 16) & 0xFF),
                    UInt8((bits >> 8) & 0xFF),
                    UInt8(bits & 0xFF)
                ]
            } else {
                return [
                    UInt8(bits & 0xFF),
                    UInt8((bits >> 8) & 0xFF),
                    UInt8((bits >> 16) & 0xFF),
                    UInt8((bits >> 24) & 0xFF)
                ]
            }

        case typeFPE2:
            guard dataSize >= 2 else { return nil }
            let scaled = max(0.0, min(Double(UInt16.max), (value * 4.0).rounded()))
            let raw = UInt16(scaled)
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]

        case typeSP78:
            guard dataSize >= 2 else { return nil }
            let scaled = max(Double(Int16.min), min(Double(Int16.max), (value * 256.0).rounded()))
            let raw = UInt16(bitPattern: Int16(scaled))
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]

        case typeUI8, typeFLAG:
            guard dataSize >= 1 else { return nil }
            let clamped = max(0.0, min(Double(UInt8.max), value.rounded()))
            return [UInt8(clamped)]

        case typeUI16:
            guard dataSize >= 2 else { return nil }
            let clamped = max(0.0, min(Double(UInt16.max), value.rounded()))
            let raw = UInt16(clamped)
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]

        case typeUI32:
            guard dataSize >= 4 else { return nil }
            let clamped = max(0.0, min(Double(UInt32.max), value.rounded()))
            let raw = UInt32(clamped)
            return [
                UInt8((raw >> 24) & 0xFF),
                UInt8((raw >> 16) & 0xFF),
                UInt8((raw >> 8) & 0xFF),
                UInt8(raw & 0xFF)
            ]

        default:
            return nil
        }
    }
}

/// SMC 风扇目标应用结果：在 M3/M4 等机型上首次写入 `Ftst=1` 后需等待 `thermalmonitord` 周期性让出 Mode 3 独占锁。
enum SMCFanApplyStatus: Equatable, Sendable {
    /// 已全部写入 `F*Md=1` 及目标转速 `F*Tg`。
    case applied
    /// 已成功写入 `Ftst=1` 请求解锁，正等待 `thermalmonitord` 释放 Mode 3 独占锁（通常需 2~8 秒）。
    case awaitingThermalYield
}
/// 单颗散热风扇的硬件实时状态快照。
struct FanHardwareUnit: Equatable, Identifiable, Codable, Sendable {
    let index: Int
    var id: Int { index }
    let currentRPM: Int
    let minRPM: Int
    let maxRPM: Int
    let manualMode: Bool

    /// 当前转速相对于硬件最高转速的归一化负载比例（`0.0...1.0`）。
    var loadRatio: Double {
        guard maxRPM > 0 else { return 0 }
        return min(1.0, max(0.0, Double(currentRPM) / Double(maxRPM)))
    }

    /// 当前转速占最高安全转速的整数百分比（`0...100`）。
    var speedPercent: Int {
        Int((loadRatio * 100.0).rounded())
    }
}

// ── Apple Silicon IOHID 热传感器动态加载兜底读取器 ──

/// 通过动态符号解析读取 Apple Silicon PMU / ACC 核心热传感器温度，并缓存匹配的服务句柄。
private final class IOHIDTemperatureBridge {
    private typealias CreateClientFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private static let eventTypeTemperature: Int64 = 15
    private static let temperatureLevelField: Int32 = 15 << 16

    private var symbolsLoaded = false
    private var symbolsAvailable = false
    private var createClient: CreateClientFn?
    private var setMatching: SetMatchingFn?
    private var copyServices: CopyServicesFn?
    private var copyProperty: CopyPropertyFn?
    private var copyEvent: CopyEventFn?
    private var getFloatValue: GetFloatValueFn?

    private var cachedClient: AnyObject?
    private var cachedServices: [AnyObject] = []
    private var didAttemptDiscovery = false

    func readRepresentativeCPUTemperature() -> Double? {
        ensureSymbolsLoaded()
        guard symbolsAvailable else { return nil }

        if !didAttemptDiscovery || cachedServices.isEmpty {
            discoverServices()
        }
        guard !cachedServices.isEmpty, let copyEvent, let getFloatValue else { return nil }

        var validReadings = collectReadings(from: cachedServices, copyEvent: copyEvent, getFloatValue: getFloatValue)
        if validReadings.isEmpty {
            // 休眠唤醒后 HID 服务句柄可能重建，失效缓存后重新枚举一次。
            discoverServices()
            if !cachedServices.isEmpty {
                validReadings = collectReadings(from: cachedServices, copyEvent: copyEvent, getFloatValue: getFloatValue)
            }
        }
        return AppleSMC.representativeTemperature(from: validReadings)
    }

    private func collectReadings(
        from services: [AnyObject],
        copyEvent: CopyEventFn,
        getFloatValue: GetFloatValueFn
    ) -> [Double] {
        var values: [Double] = []
        values.reserveCapacity(services.count)
        for service in services {
            guard let event = copyEvent(service, Self.eventTypeTemperature, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let celsius = getFloatValue(event, Self.temperatureLevelField)
            if celsius.isFinite && celsius > 20.0 && celsius < 110.0 {
                values.append(celsius)
            }
        }
        return values
    }

    private func ensureSymbolsLoaded() {
        guard !symbolsLoaded else { return }
        symbolsLoaded = true

        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let symCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let symMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let symServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let symProperty = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let symEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let symFloat = dlsym(handle, "IOHIDEventGetFloatValue") else {
            symbolsAvailable = false
            return
        }

        createClient = unsafeBitCast(symCreate, to: CreateClientFn.self)
        setMatching = unsafeBitCast(symMatch, to: SetMatchingFn.self)
        copyServices = unsafeBitCast(symServices, to: CopyServicesFn.self)
        copyProperty = unsafeBitCast(symProperty, to: CopyPropertyFn.self)
        copyEvent = unsafeBitCast(symEvent, to: CopyEventFn.self)
        getFloatValue = unsafeBitCast(symFloat, to: GetFloatValueFn.self)
        symbolsAvailable = true
    }

    private func discoverServices() {
        didAttemptDiscovery = true
        cachedServices.removeAll()

        guard let createClient, let setMatching, let copyServices, let copyProperty else { return }
        let client: AnyObject
        if let existing = cachedClient {
            client = existing
        } else if let created = createClient(kCFAllocatorDefault)?.takeRetainedValue() {
            cachedClient = created
            client = created
        } else {
            return
        }

        let matching: [String: Int] = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 5
        ]
        setMatching(client, matching as CFDictionary)

        guard let rawServices = copyServices(client)?.takeRetainedValue() as? [AnyObject] else {
            return
        }

        var primaryMatches: [AnyObject] = []
        var fallbackMatches: [AnyObject] = []

        for service in rawServices {
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String else {
                continue
            }
            let lower = name.lowercased()
            if lower.hasPrefix("pmu tdie")
                || lower.contains("pacc mtr temp sensor")
                || lower.contains("eacc mtr temp sensor") {
                primaryMatches.append(service)
            } else if lower.contains("tdie") || lower.contains("cpu") || lower.contains("soc mtr temp") {
                fallbackMatches.append(service)
            }
        }

        cachedServices = primaryMatches.isEmpty ? fallbackMatches : primaryMatches
    }
}

// ── AppleSMC 原生内核通信客户端 ──

/// Mac 处理器代际分类（用于隔离不同代际 Apple Silicon 互不兼容的 SMC 温度键映射）。
enum AppleCPUThermalGeneration: Equatable, Sendable {
    case intel
    case m1Base
    case m1ProMaxUltra
    case m2Family
    case m3Family
    case m4Family
    case m5Family
    case otherAppleSilicon
}

/// 纯原生 IOKit `AppleSMC` 硬件传感器读取与风扇温控原语封装，零外部子进程开销。
final class AppleSMC: @unchecked Sendable {
    static let shared = AppleSMC()

    /// 读取并缓存本机处理器型号描述字符串（`machdep.cpu.brand_string`）。
    static let hostCPUBrandString: String = {
        var size: Int = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
            return ""
        }
        var buffer = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            return ""
        }
        let utf8Bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: utf8Bytes, as: UTF8.self)
    }()

    /// 当前宿主机的处理器代际（启动后仅判定一次）。
    static let hostCPUGeneration: AppleCPUThermalGeneration = detectCPUThermalGeneration(fromBrandString: hostCPUBrandString)

    /// 根据 `machdep.cpu.brand_string` 识别处理器温度传感器代际（纯函数，支持全代际单元测试）。
    static func detectCPUThermalGeneration(fromBrandString brand: String) -> AppleCPUThermalGeneration {
        let normalized = brand
            .lowercased()
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
        if normalized.contains("intel") {
            return .intel
        }
        if normalized.contains("m1") {
            if normalized.contains("pro") || normalized.contains("max") || normalized.contains("ultra") {
                return .m1ProMaxUltra
            }
            return .m1Base
        }
        if normalized.contains("m2") {
            return .m2Family
        }
        if normalized.contains("m3") {
            return .m3Family
        }
        if normalized.contains("m4") {
            return .m4Family
        }
        if normalized.contains("m5") {
            return .m5Family
        }
        #if arch(x86_64)
        if normalized.isEmpty {
            return .intel
        }
        #endif
        return .otherAppleSilicon
    }

    /// 返回指定处理器代际对应的权威 SMC CPU/SoC 温度键列表（对齐 `Tencent/lemon-cleaner` 与 `exelban/stats` 分代传感器矩阵）。
    /// 注意：Apple Silicon 不同代际会复用相同 FourCC（例如 M3 的 `Tp05`/`Tp0D` 为单核虚拟偏移峰值热点），严禁跨代混用。
    static func smcTemperatureKeys(for generation: AppleCPUThermalGeneration) -> [String] {
        switch generation {
        case .intel:
            return ["TC0P", "TC0D", "TC0H", "TC0E", "TC0F", "TCAD", "TC0C", "TC1C"]
        case .m1Base:
            return ["Tc0a", "Tc0b", "Tc0x", "Tc0z", "Tc7a", "Tc7b", "Tc7x", "Tc7z", "Tc8a", "Tc8b", "Tc9a", "Tc9b", "Tc9x", "Tc9z"]
        case .m1ProMaxUltra:
            return ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b", "Tg05", "Tg0D", "Tg0L", "Tg0T"]
        case .m2Family:
            return ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j", "Tg0f", "Tg0j"]
        case .m3Family:
            return [
                "Te05", "Te0L", "Te0P", "Te0S",
                "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E",
                "Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"
            ]
        case .m4Family:
            return ["Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        case .m5Family:
            return ["Te04", "Te08", "Te0C", "Te0R", "Tp00", "Tp04", "Tp0C", "Tp0G", "Tp0O", "Tp0R", "Tp0X", "Tp0a", "Tp0p", "Tp0u", "Tp0y"]
        case .otherAppleSilicon:
            // 未知或更新代际不盲猜复用 SMC FourCC，直接回退至 IOHID `PMU tdie` / `pACC` / `eACC` 核心硅片传感器均值。
            return []
        }
    }

    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var keyInfoCache: [UInt32: SMCKeyData.KeyInfo] = [:]
    private var missingKeysCache: Set<UInt32> = []
    private var cachedSMCTempKeys: [String]?
    private var cachedFanCount: Int?
    private let hidBridge = IOHIDTemperatureBridge()

    init() {
        assert(MemoryLayout<SMCKeyData>.size == 80, "SMCKeyData 内存布局必须精确等于 80 字节以对齐内核驱动 ABI")
    }

    deinit {
        lock.lock()
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
        lock.unlock()
    }

    // ── 公开只读硬件查询接口（无需 root） ──

    /// 读取代表当前 CPU 核心热负载的温度（单位：°C，过滤保留 `15.0...125.0` 有效范围）。
    func readCPUTemperature() -> Double? {
        lock.lock()
        defer { lock.unlock() }

        if let smcTemp = readSMCCPUTemperatureLocked() {
            return smcTemp
        }
        return hidBridge.readRepresentativeCPUTemperature()
    }

    /// 读取本机全部硬件散热风扇的实时转速与边界信息；无风扇机型（如 MacBook Air）返回 `[]`。
    func readFans() -> [FanHardwareUnit] {
        lock.lock()
        defer { lock.unlock() }
        return (try? readFansLocked()) ?? []
    }

    /// 快速判断本机是否配备物理散热风扇。
    func hasFans() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let cachedFanCount {
            return cachedFanCount > 0
        }
        guard let countVal = try? readNumericValueLocked(forKey: "FNum") else {
            return false
        }
        let count = max(0, min(8, Int(countVal.rounded())))
        cachedFanCount = count
        return count > 0
    }

    /// 读取代表性主风扇当前转速（多风扇机型取最高转速风扇，无风扇机型返回 `nil`）。
    func readPrimaryFanRPM() -> Int? {
        let fans = readFans()
        guard !fans.isEmpty else { return nil }
        return fans.map(\.currentRPM).max()
    }

    /// 读取任意单个 SMC 键的数值。
    func readValue(forKey key: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return try? readNumericValueLocked(forKey: key)
    }

    // ── 风扇写入原语（供 root 特权进程 RelayHelperDaemon 直接调用） ──

    /// 以 root 权限向 AppleSMC 写入手动/自动温控模式及各风扇目标转速。
    /// 参数说明：
    ///   - manual: `false` 时立即恢复系统原生硬件自动温控；`true` 时按 `targetRPMByIndex` 设定手动目标转速。
    ///   - targetRPMByIndex: 风扇索引到目标 RPM 的映射，内部强制限制在 `[minRPM, maxRPM]` 安全区间内。
    static func applyFanTargetsAsRoot(manual: Bool, targetRPMByIndex: [Int: Int]) throws {
        _ = try shared.applyFanTargetsLockedEntry(manual: manual, targetRPMByIndex: targetRPMByIndex)
    }

    /// 以 root 权限执行风扇控制并返回握手状态（区分立即生效与 M3/M4 等待 `thermalmonitord` 放锁）。
    static func applyFanTargetsWithStatusAsRoot(manual: Bool, targetRPMByIndex: [Int: Int]) throws -> SMCFanApplyStatus {
        try shared.applyFanTargetsLockedEntry(manual: manual, targetRPMByIndex: targetRPMByIndex)
    }

    /// 判断错误是否为 Apple Silicon `thermalmonitord` 持有 Mode 3 独占锁导致的瞬态写入拒绝（代码 130 / `0x82`）。
    static func isThermalModeLockedError(_ error: Error) -> Bool {
        if case let AppleSMCError.smcError(result, _) = error, result == 0x82 {
            return true
        }
        return false
    }

    // ── 内部温度聚合与读写实现 ──

    /// 从多颗有效传感器读数中计算整体代表温度（过滤保留 `20°C < T < 110°C` 物理有效区间并取算术均值，对齐 Lemon 与 Stats 标准口径）。
    static func representativeTemperature(from validReadings: [Double]) -> Double? {
        let filtered = validReadings.filter { $0.isFinite && $0 > 20.0 && $0 < 110.0 }
        guard !filtered.isEmpty else { return nil }
        let mean = filtered.reduce(0.0, +) / Double(filtered.count)
        return (mean * 10.0).rounded() / 10.0
    }

    private func readSMCCPUTemperatureLocked() -> Double? {
        let generation = Self.hostCPUGeneration
        let candidateKeys = Self.smcTemperatureKeys(for: generation)
        guard !candidateKeys.isEmpty else {
            return nil
        }

        // Intel 机型按优先级读取首个有效 CPU 核心/封装传感器（对齐 Lemon CmcGetCpuTemperature 行为）。
        if generation == .intel {
            if let cachedKey = cachedSMCTempKeys?.first,
               let val = try? readNumericValueLocked(forKey: cachedKey),
               val.isFinite && val > 20.0 && val < 110.0 {
                return (val * 10.0).rounded() / 10.0
            }
            for key in candidateKeys {
                if let val = try? readNumericValueLocked(forKey: key),
                   val.isFinite && val > 20.0 && val < 110.0 {
                    cachedSMCTempKeys = [key]
                    return (val * 10.0).rounded() / 10.0
                }
            }
            cachedSMCTempKeys = []
            return nil
        }

        if let cachedKeys = cachedSMCTempKeys {
            if cachedKeys.isEmpty {
                return nil
            }
            var readings: [Double] = []
            readings.reserveCapacity(cachedKeys.count)
            for key in cachedKeys {
                if let val = try? readNumericValueLocked(forKey: key),
                   val.isFinite && val > 20.0 && val < 110.0 {
                    readings.append(val)
                }
            }
            if let representative = Self.representativeTemperature(from: readings) {
                return representative
            }
            // 若原本有效的缓存键全部读出异常，允许重新探测一次。
            cachedSMCTempKeys = nil
        }

        var matchedKeys: [String] = []
        var readings: [Double] = []
        for key in candidateKeys {
            if let val = try? readNumericValueLocked(forKey: key),
               val.isFinite && val > 20.0 && val < 110.0 {
                matchedKeys.append(key)
                readings.append(val)
            }
        }
        cachedSMCTempKeys = matchedKeys
        return Self.representativeTemperature(from: readings)
    }

    private func readFansLocked() throws -> [FanHardwareUnit] {
        let fanCount: Int
        if let cached = cachedFanCount {
            fanCount = cached
        } else {
            guard let rawCount = try? readNumericValueLocked(forKey: "FNum") else {
                cachedFanCount = 0
                return []
            }
            let parsed = max(0, min(8, Int(rawCount.rounded())))
            cachedFanCount = parsed
            fanCount = parsed
        }

        guard fanCount > 0 else { return [] }

        let fsMask: Int = {
            if let rawMask = try? readNumericValueLocked(forKey: "FS! ") {
                return max(0, Int(rawMask.rounded()))
            }
            return 0
        }()

        var units: [FanHardwareUnit] = []
        units.reserveCapacity(fanCount)

        for index in 0..<fanCount {
            let current = max(0, Int(((try? readNumericValueLocked(forKey: "F\(index)Ac")) ?? 0).rounded()))
            let minVal = max(0, Int(((try? readNumericValueLocked(forKey: "F\(index)Mn")) ?? 1200).rounded()))
            let maxRaw = max(0, Int(((try? readNumericValueLocked(forKey: "F\(index)Mx")) ?? 6000).rounded()))
            let safeMax = max(minVal, maxRaw)

            // 在 Apple Silicon (M3/M4) 原生自动零转待机下 F0Md 常为 3，仅当显式为 1 或 FS! 对应位为 1 时才代表手动强制模式。
            let perFanManual: Bool = {
                if let md = try? readNumericValueLocked(forKey: "F\(index)Md") {
                    return Int(md.rounded()) == 1
                }
                return false
            }()
            let maskManual = (fsMask & (1 << index)) != 0

            units.append(FanHardwareUnit(
                index: index,
                currentRPM: current,
                minRPM: minVal,
                maxRPM: safeMax,
                manualMode: perFanManual || maskManual
            ))
        }

        return units
    }

    private func applyFanTargetsLockedEntry(manual: Bool, targetRPMByIndex: [Int: Int]) throws -> SMCFanApplyStatus {
        lock.lock()
        defer { lock.unlock() }

        let fans = try readFansLocked()
        if !manual {
            // 恢复系统原生自动温控：无风扇直接静默成功返回。
            guard !fans.isEmpty else { return .applied }

            var firstError: Error?
            // 先将处于手动模式（F*Md == 1）的风扇切回自动（0）；若已处于 0 或 3（系统锁死自动模式）则无需重复写，避免 130 报错。
            for fan in fans {
                let mdKey = "F\(fan.index)Md"
                if keyExistsLocked(mdKey) {
                    let currentMd = Int(((try? readNumericValueLocked(forKey: mdKey)) ?? 0).rounded())
                    guard currentMd == 1 else { continue }
                    do {
                        try writeNumericValueLocked(0, forKey: mdKey)
                    } catch {
                        if !Self.isThermalModeLockedError(error), firstError == nil {
                            firstError = error
                        }
                    }
                }
            }

            // 再将 Ftst 归零，交还 macOS thermalmonitord 系统保护模式。
            if keyExistsLocked("Ftst"),
               let ftst = try? readNumericValueLocked(forKey: "Ftst"),
               Int(ftst.rounded()) != 0 {
                try? writeNumericValueLocked(0, forKey: "Ftst")
            }

            if keyExistsLocked("FS! "),
               let rawMask = try? readNumericValueLocked(forKey: "FS! "),
               Int(rawMask.rounded()) != 0 {
                do {
                    try writeNumericValueLocked(0, forKey: "FS! ")
                } catch {
                    if !Self.isThermalModeLockedError(error), firstError == nil {
                        firstError = error
                    }
                }
            }

            if let firstError {
                throw firstError
            }
            AppLog.info("Monitor", "已恢复系统硬件原生自动风扇温控")
            return .applied
        }

        guard !fans.isEmpty else {
            throw AppleSMCError.noFansAvailable
        }

        let hasFSKey = keyExistsLocked("FS! ")
        let hasFtstKey = keyExistsLocked("Ftst")
        var fsMask: Int = {
            guard hasFSKey, let val = try? readNumericValueLocked(forKey: "FS! ") else { return 0 }
            return max(0, Int(val.rounded()))
        }()
        var needWriteFSMask = false
        var awaitingThermalYield = false

        // 在 M3/M4 等配备 Ftst 的 Apple Silicon 机型上，若检测到任意风扇处于 Mode 3（thermalmonitord 独占锁），先置 Ftst = 1 请求放锁。
        if hasFtstKey {
            let anySystemLocked = fans.contains { fan in
                let md = Int(((try? readNumericValueLocked(forKey: "F\(fan.index)Md")) ?? 0).rounded())
                return md == 3
            }
            if anySystemLocked {
                let currentFtst = Int(((try? readNumericValueLocked(forKey: "Ftst")) ?? 0).rounded())
                if currentFtst != 1 {
                    try? writeNumericValueLocked(1, forKey: "Ftst")
                }
            }
        }

        for fan in fans {
            let mdKey = "F\(fan.index)Md"
            let tgKey = "F\(fan.index)Tg"

            guard let requestedRPM = targetRPMByIndex[fan.index] else {
                // 未指定目标转速的风扇切回自动模式，避免残留旧目标。
                if keyExistsLocked(mdKey) {
                    let currentMd = Int(((try? readNumericValueLocked(forKey: mdKey)) ?? 0).rounded())
                    if currentMd == 1 {
                        try? writeNumericValueLocked(0, forKey: mdKey)
                    }
                } else if hasFSKey {
                    fsMask &= ~(1 << fan.index)
                    needWriteFSMask = true
                }
                continue
            }

            // 严格将目标转速限制在 [minRPM, maxRPM] 硬件安全区间内，绝不允许低于硬件最低转速。
            let safeMin = fan.minRPM > 0 ? fan.minRPM : 1200
            let safeMax = max(safeMin, fan.maxRPM > 0 ? fan.maxRPM : safeMin)
            let clampedRPM = min(max(requestedRPM, safeMin), safeMax)
            let preferBigEndianFloat = detectsBigEndianFloatLocked(forFanIndex: fan.index)

            var switchedToManual = false
            if keyExistsLocked(mdKey) {
                let currentMd = Int(((try? readNumericValueLocked(forKey: mdKey)) ?? 0).rounded())
                if currentMd == 1 {
                    switchedToManual = true
                } else {
                    do {
                        try writeNumericValueLocked(1, forKey: mdKey)
                        switchedToManual = true
                    } catch {
                        if hasFtstKey {
                            try? writeNumericValueLocked(1, forKey: "Ftst")
                            if (try? writeNumericValueLocked(1, forKey: mdKey)) != nil {
                                switchedToManual = true
                            }
                        }
                        if !switchedToManual {
                            if Self.isThermalModeLockedError(error) && hasFtstKey {
                                // M3/M4 刚写入 Ftst=1 后 thermalmonitord 需数秒才释放 Mode 3 锁，预写目标转速并进入非阻塞握手等待。
                                awaitingThermalYield = true
                                try? writeNumericValueLocked(
                                    Double(clampedRPM),
                                    forKey: tgKey,
                                    preferBigEndianFloat: preferBigEndianFloat
                                )
                                continue
                            } else if !hasFSKey {
                                throw error
                            }
                        }
                    }
                }
            }

            if !switchedToManual {
                guard hasFSKey else {
                    throw AppleSMCError.keyNotFound(mdKey)
                }
                fsMask |= (1 << fan.index)
                needWriteFSMask = true
            }

            do {
                try writeNumericValueLocked(
                    Double(clampedRPM),
                    forKey: tgKey,
                    preferBigEndianFloat: preferBigEndianFloat
                )
            } catch {
                if Self.isThermalModeLockedError(error) && hasFtstKey {
                    try? writeNumericValueLocked(1, forKey: "Ftst")
                    awaitingThermalYield = true
                } else {
                    throw error
                }
            }
        }

        if needWriteFSMask && hasFSKey {
            try writeNumericValueLocked(Double(fsMask), forKey: "FS! ")
        }
        return awaitingThermalYield ? .awaitingThermalYield : .applied
    }

    /// 根据同组风扇 `F\(i)Mn` 的原始浮点字节检测当前机型 `flt ` 是否采用大端序（绝大多数 Apple Silicon 与 T2 均为小端序）。
    private func detectsBigEndianFloatLocked(forFanIndex index: Int) -> Bool {
        let mnKey = "F\(index)Mn"
        let code = SMCKeyData.fourCC(mnKey)
        guard let info = try? getKeyInfoLocked(code, keyName: mnKey),
              info.dataType == SMCKeyData.typeFLT,
              info.dataSize >= 4,
              let raw = try? readRawBytesLocked(code, keyInfo: info, keyName: mnKey),
              raw.count >= 4 else {
            return false
        }
        let leBits = UInt32(raw[0]) | (UInt32(raw[1]) << 8) | (UInt32(raw[2]) << 16) | (UInt32(raw[3]) << 24)
        let leVal = Float(bitPattern: leBits)
        if leVal.isFinite && (200.0...15000.0).contains(leVal) {
            return false
        }
        let beBits = (UInt32(raw[0]) << 24) | (UInt32(raw[1]) << 16) | (UInt32(raw[2]) << 8) | UInt32(raw[3])
        let beVal = Float(bitPattern: beBits)
        return beVal.isFinite && (200.0...15000.0).contains(beVal)
    }

    private func ensureConnectionLocked() throws -> io_connect_t {
        if connection != 0 {
            return connection
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw AppleSMCError.serviceNotFound
        }
        defer { IOObjectRelease(service) }

        var opened: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &opened)
        guard kr == KERN_SUCCESS, opened != 0 else {
            throw AppleSMCError.connectionFailed(kr)
        }
        connection = opened
        return opened
    }

    private func callSMCLocked(_ input: inout SMCKeyData, keyName: String) throws -> SMCKeyData {
        let conn = try ensureConnectionLocked()
        var output = SMCKeyData()
        let inputSize = MemoryLayout<SMCKeyData>.size
        var outputSize = MemoryLayout<SMCKeyData>.size

        let kr = IOConnectCallStructMethod(
            conn,
            kSMCHandleYPCEvent,
            &input,
            inputSize,
            &output,
            &outputSize
        )
        guard kr == KERN_SUCCESS else {
            if kr == kIOReturnNotPrivileged || kr == kIOReturnNotPermitted {
                throw AppleSMCError.privilegeRequired
            }
            throw AppleSMCError.ioCallFailed(kr)
        }
        if output.result != 0 {
            // 0x84 (132) 表示目标 SMC 键不存在。
            if output.result == 0x84 {
                throw AppleSMCError.keyNotFound(keyName)
            }
            // 0x85 / 0x86 / 0x87 等常出现在非特权写受保护的 SMC 键时。
            if input.data8 == kSMCWriteKey && geteuid() != 0 {
                throw AppleSMCError.privilegeRequired
            }
            throw AppleSMCError.smcError(result: output.result, key: keyName)
        }
        return output
    }

    private func keyExistsLocked(_ keyName: String) -> Bool {
        let code = SMCKeyData.fourCC(keyName)
        return (try? getKeyInfoLocked(code, keyName: keyName)) != nil
    }

    private func getKeyInfoLocked(_ keyCode: UInt32, keyName: String) throws -> SMCKeyData.KeyInfo {
        if let cached = keyInfoCache[keyCode] {
            return cached
        }
        if missingKeysCache.contains(keyCode) {
            throw AppleSMCError.keyNotFound(keyName)
        }
        var input = SMCKeyData()
        input.key = keyCode
        input.data8 = kSMCGetKeyInfo
        do {
            let output = try callSMCLocked(&input, keyName: keyName)
            keyInfoCache[keyCode] = output.keyInfo
            return output.keyInfo
        } catch AppleSMCError.keyNotFound {
            missingKeysCache.insert(keyCode)
            throw AppleSMCError.keyNotFound(keyName)
        }
    }

    private func readRawBytesLocked(
        _ keyCode: UInt32,
        keyInfo: SMCKeyData.KeyInfo,
        keyName: String
    ) throws -> [UInt8] {
        var input = SMCKeyData()
        input.key = keyCode
        input.keyInfo.dataSize = keyInfo.dataSize
        input.data8 = kSMCReadKey
        let output = try callSMCLocked(&input, keyName: keyName)
        return output.byteArray(count: Int(keyInfo.dataSize))
    }

    private func readNumericValueLocked(forKey keyName: String) throws -> Double {
        let code = SMCKeyData.fourCC(keyName)
        let info = try getKeyInfoLocked(code, keyName: keyName)
        let raw = try readRawBytesLocked(code, keyInfo: info, keyName: keyName)
        guard let decoded = SMCKeyData.decodeNumericValue(
            dataType: info.dataType,
            dataSize: info.dataSize,
            bytes: raw
        ) else {
            throw AppleSMCError.unsupportedDataType(
                key: keyName,
                dataType: SMCKeyData.fourCCString(info.dataType)
            )
        }
        return decoded
    }

    private func writeNumericValueLocked(
        _ value: Double,
        forKey keyName: String,
        preferBigEndianFloat: Bool = false
    ) throws {
        let code = SMCKeyData.fourCC(keyName)
        let info = try getKeyInfoLocked(code, keyName: keyName)
        guard let encoded = SMCKeyData.encodeNumericValue(
            value,
            dataType: info.dataType,
            dataSize: info.dataSize,
            preferBigEndianFloat: preferBigEndianFloat
        ) else {
            throw AppleSMCError.encodingFailed(
                key: keyName,
                dataType: SMCKeyData.fourCCString(info.dataType)
            )
        }

        var input = SMCKeyData()
        input.key = code
        input.data8 = kSMCWriteKey
        input.keyInfo.dataSize = info.dataSize
        input.keyInfo.dataType = info.dataType
        input.setBytes(encoded)
        _ = try callSMCLocked(&input, keyName: keyName)
    }
}
