import Foundation

/// 负责在应用包名由旧版迁移至新版时，一次性将旧域下的业务偏好无损复制到当前偏好域。
enum LegacyPreferencesMigration {
    static let legacyDomain = "com.shoubian.toolbox"
    static let completedKey = "migration.legacyBundlePreferencesV1"

    /// 判断某个偏好键是否属于系统框架自动生成的界面或运行时元数据，迁移时跳过此类键。
    private static func isSystemManagedKey(_ key: String) -> Bool {
        key.hasPrefix("NS") || key.hasPrefix("Apple") || key.hasPrefix("com.apple.") || key.hasPrefix("WebKit")
    }

    /// 将旧包名持久化域中尚未在新域显式设置的业务偏好迁移过来，不覆盖用户已在新域保存的值。
    @discardableResult
    static func migrateIfNeeded(
        target: UserDefaults = .standard,
        targetDomain: String? = Bundle.main.bundleIdentifier,
        sourceDomain: String = legacyDomain
    ) -> Int {
        guard !target.bool(forKey: completedKey) else { return 0 }
        if let targetDomain, targetDomain == sourceDomain { return 0 }
        guard let legacyValues = target.persistentDomain(forName: sourceDomain), !legacyValues.isEmpty else {
            target.set(true, forKey: completedKey)
            return 0
        }

        let existingPersistent = targetDomain.flatMap { target.persistentDomain(forName: $0) } ?? [:]
        var migratedCount = 0
        for (key, value) in legacyValues {
            guard key != completedKey, !isSystemManagedKey(key) else { continue }
            // 仅当目标域尚未显式持久化该键时迁入旧值，避免覆盖已修改的新配置或被注册默认值误判。
            guard existingPersistent[key] == nil else { continue }
            target.set(value, forKey: key)
            migratedCount += 1
        }
        target.set(true, forKey: completedKey)
        if migratedCount > 0 {
            AppLog.info("App", "已完成旧包名偏好迁移", metadata: ["source": sourceDomain, "migratedKeys": "\(migratedCount)"])
        }
        return migratedCount
    }
}
