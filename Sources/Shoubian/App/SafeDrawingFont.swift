import AppKit
import ObjectiveC

/// 安全获取用于自绘文本的字体，并在系统字体服务瞬态返回空指针时降级，
/// 防止未判空的 `NSFont` 写入 Swift 字典桥接后触发 CoreText 异常崩溃。
enum SafeDrawingFont {
    private enum Kind: Hashable {
        case monospacedSystem
        case monospacedDigitSystem
        case system
        case menuBar
    }

    private struct CacheKey: Hashable {
        let kind: Kind
        let sizeMilli: Int
        let weightMilli: Int
    }

    private typealias WeightedFontIMP = @convention(c) (AnyObject, Selector, CGFloat, NSFont.Weight) -> Unmanaged<NSFont>?
    private typealias SizedFontIMP = @convention(c) (AnyObject, Selector, CGFloat) -> Unmanaged<NSFont>?

    private static let lock = NSLock()
    private static var cache: [CacheKey: NSFont] = [:]

    static func monospacedSystem(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont? {
        let clamped = max(1, size)
        let key = CacheKey(kind: .monospacedSystem, sizeMilli: Int((clamped * 1000).rounded()),
                           weightMilli: Int((weight.rawValue * 1000).rounded()))
        if let cached = cachedFont(for: key) { return cached }
        if let primary = invokeWeighted(#selector(NSFont.monospacedSystemFont(ofSize:weight:)),
                                        size: clamped, weight: weight) {
            store(primary, for: key)
            return primary
        }
        return NSFont.userFixedPitchFont(ofSize: clamped)
            ?? monospacedDigitSystem(ofSize: clamped, weight: weight)
            ?? system(ofSize: clamped, weight: weight)
            ?? NSFont(name: "Menlo", size: clamped)
            ?? NSFont(name: "Courier", size: clamped)
    }

    static func monospacedDigitSystem(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont? {
        let clamped = max(1, size)
        let key = CacheKey(kind: .monospacedDigitSystem, sizeMilli: Int((clamped * 1000).rounded()),
                           weightMilli: Int((weight.rawValue * 1000).rounded()))
        if let cached = cachedFont(for: key) { return cached }
        if let primary = invokeWeighted(#selector(NSFont.monospacedDigitSystemFont(ofSize:weight:)),
                                        size: clamped, weight: weight) {
            store(primary, for: key)
            return primary
        }
        return system(ofSize: clamped, weight: weight)
            ?? NSFont.userFont(ofSize: clamped)
            ?? NSFont(name: "Helvetica Neue", size: clamped)
    }

    static func system(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont? {
        let clamped = max(1, size)
        let key = CacheKey(kind: .system, sizeMilli: Int((clamped * 1000).rounded()),
                           weightMilli: Int((weight.rawValue * 1000).rounded()))
        if let cached = cachedFont(for: key) { return cached }
        if let primary = invokeWeighted(#selector(NSFont.systemFont(ofSize:weight:)),
                                        size: clamped, weight: weight) {
            store(primary, for: key)
            return primary
        }
        if let fallback = invokeSized(#selector(NSFont.systemFont(ofSize:)), size: clamped) {
            return fallback
        }
        return NSFont.userFont(ofSize: clamped)
            ?? NSFont(name: "Helvetica Neue", size: clamped)
    }

    static func menuBar(ofSize size: CGFloat) -> NSFont? {
        let clamped = max(0, size)
        let key = CacheKey(kind: .menuBar, sizeMilli: Int((clamped * 1000).rounded()), weightMilli: 0)
        if let cached = cachedFont(for: key) { return cached }
        if let primary = invokeSized(#selector(NSFont.menuBarFont(ofSize:)), size: clamped) {
            store(primary, for: key)
            return primary
        }
        let fallbackSize = clamped > 0 ? clamped : NSFont.systemFontSize
        return system(ofSize: fallbackSize, weight: .regular)
    }

    /// 构造绝不含空值的文本属性字典，确保传给 CoreText / UIFoundation 时安全可靠。
    static func attributes(font: NSFont?, foregroundColor: NSColor? = nil) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [:]
        if let font { result[.font] = font }
        if let foregroundColor { result[.foregroundColor] = foregroundColor }
        return result
    }

    static func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    private static func cachedFont(for key: CacheKey) -> NSFont? {
        lock.lock()
        let font = cache[key]
        lock.unlock()
        return font
    }

    private static func store(_ font: NSFont, for key: CacheKey) {
        lock.lock()
        // 避免动态字号导致缓存无限增长。
        if cache.count >= 128 { cache.removeAll() }
        cache[key] = font
        lock.unlock()
    }

    private static func invokeWeighted(_ selector: Selector, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        guard let meta: AnyClass = object_getClass(NSFont.self),
              let method = class_getInstanceMethod(meta, selector) else { return nil }
        let imp = unsafeBitCast(method_getImplementation(method), to: WeightedFontIMP.self)
        return autoreleasepool {
            imp(NSFont.self, selector, size, weight)?.takeUnretainedValue()
        }
    }

    private static func invokeSized(_ selector: Selector, size: CGFloat) -> NSFont? {
        guard let meta: AnyClass = object_getClass(NSFont.self),
              let method = class_getInstanceMethod(meta, selector) else { return nil }
        let imp = unsafeBitCast(method_getImplementation(method), to: SizedFontIMP.self)
        return autoreleasepool {
            imp(NSFont.self, selector, size)?.takeUnretainedValue()
        }
    }
}
