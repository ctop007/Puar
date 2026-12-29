import Foundation

/// 剪贴板容量裁剪与孤立媒体回收计算结果。
public struct ClipboardTrimResult: Sendable, Equatable {
    public let retainedEntries: [SyncClipEntry]
    public let evictedEntryIds: [String]
    public let orphanMediaIds: Set<String>
}

/// 跨端剪贴板与常用片段主控策略引擎（严格遵循电脑端 `ClipboardSyncConfig`）。
public enum ClipboardPolicyEngine {
    /// 按电脑端开启的同步类型（文本 / 图片 / 视频）过滤条目。
    public static func filterBySyncTypes(
        entries: [SyncClipEntry],
        config: ClipboardSyncConfig
    ) -> [SyncClipEntry] {
        guard config.enabled else { return [] }
        return entries.filter { config.allowsKind($0.kind) }
    }

    /// 按 `maxHistoryCount` 执行时间倒序 FIFO 裁剪，并精确计算不再被任何保留条目引用的孤立媒体文件名。
    public static func trimHistoryAndFindOrphanMedia(
        candidates: [SyncClipEntry],
        maxHistoryCount: Int,
        otherRetainedEntries: [SyncClipEntry] = [],
        previousMediaIdsOnDisk: Set<String> = []
    ) -> ClipboardTrimResult {
        let safeLimit = min(500, max(1, maxHistoryCount))
        let sorted = candidates.sorted { $0.createdAt > $1.createdAt }
        var seenIds = Set<String>()
        var deduplicated: [SyncClipEntry] = []
        for entry in sorted where !seenIds.contains(entry.id) {
            seenIds.insert(entry.id)
            deduplicated.append(entry)
        }

        let retained = Array(deduplicated.prefix(safeLimit))
        let evicted = Array(deduplicated.dropFirst(safeLimit))

        var referencedMedia = Set<String>()
        for item in retained {
            if let mid = item.mediaId, !mid.isEmpty { referencedMedia.insert(mid) }
        }
        for item in otherRetainedEntries {
            if let mid = item.mediaId, !mid.isEmpty { referencedMedia.insert(mid) }
        }

        var allKnownMedia = previousMediaIdsOnDisk
        for item in deduplicated {
            if let mid = item.mediaId, !mid.isEmpty { allKnownMedia.insert(mid) }
        }

        let orphans = allKnownMedia.subtracting(referencedMedia)
        return ClipboardTrimResult(
            retainedEntries: retained,
            evictedEntryIds: evicted.map(\.id),
            orphanMediaIds: orphans
        )
    }

    /// 根据电脑端 `syncSnippets` 开关保留或清空常用片段。
    public static func resolveSyncedSnippets(
        config: ClipboardSyncConfig,
        groups: [SyncSnippetGroup],
        snippets: [SyncSnippet]
    ) -> (groups: [SyncSnippetGroup], snippets: [SyncSnippet]) {
        guard config.enabled, config.syncSnippets else {
            return ([], [])
        }
        return (groups.sorted { $0.position < $1.position }, snippets)
    }
}
