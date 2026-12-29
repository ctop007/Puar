package com.tiwei.puar.clipboard

import com.tiwei.puar.protocol.ClipboardSyncConfig
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.protocol.SyncSnippetGroup

/**
 * 剪贴板容量 FIFO 裁剪结果（含保留条目、被淘汰条目 ID 以及不再被引用的孤立媒体文件名）。
 */
data class ClipboardTrimResult(
    val retainedEntries: List<SyncClipEntry>,
    val evictedEntryIds: List<String>,
    val orphanMediaIds: Set<String>,
)

/**
 * 跨端剪贴板与常用片段主控策略引擎。
 * 严格遵循电脑端配置的 `ClipboardSyncConfig`（`enabled`, `maxHistoryCount`, `syncText`, `syncImage`, `syncVideo`, `syncSnippets`）。
 */
object ClipboardPolicyEngine {
    /**
     * 按电脑端开启的同步类型（文本 / 图片 / 视频）过滤剪贴板条目。
     */
    fun filterBySyncTypes(
        entries: List<SyncClipEntry>,
        config: ClipboardSyncConfig,
    ): List<SyncClipEntry> {
        if (!config.enabled) return emptyList()
        return entries.filter { config.allowsKind(it.kind) }
    }

    /**
     * 按 `maxHistoryCount` 对单端剪贴板列表执行时间倒序 FIFO 容量裁剪，
     * 并结合另一端仍在引用的媒体集合计算需要从磁盘清理的孤立媒体缓存。
     */
    fun trimHistoryAndFindOrphanMedia(
        candidates: List<SyncClipEntry>,
        maxHistoryCount: Int,
        otherRetainedEntries: List<SyncClipEntry> = emptyList(),
        previousMediaIdsOnDisk: Set<String> = emptySet(),
    ): ClipboardTrimResult {
        val safeLimit = maxHistoryCount.coerceIn(1, 500)
        // 同一 ID 去重并按创建时间从新到旧排序
        val deduplicated = candidates
            .sortedByDescending { it.createdAt }
            .distinctBy { it.id }

        val retained = deduplicated.take(safeLimit)
        val evicted = deduplicated.drop(safeLimit)

        val stillReferencedMedia = buildSet {
            retained.mapNotNullTo(this) { it.mediaId?.takeIf(String::isNotBlank) }
            otherRetainedEntries.mapNotNullTo(this) { it.mediaId?.takeIf(String::isNotBlank) }
        }

        val allKnownMedia = buildSet {
            addAll(previousMediaIdsOnDisk)
            deduplicated.mapNotNullTo(this) { it.mediaId?.takeIf(String::isNotBlank) }
        }

        val orphanMedia = allKnownMedia - stillReferencedMedia

        return ClipboardTrimResult(
            retainedEntries = retained,
            evictedEntryIds = evicted.map { it.id },
            orphanMediaIds = orphanMedia,
        )
    }

    /**
     * 根据电脑端 `syncSnippets` 开关决定保留或清空常用片段。
     */
    fun resolveSyncedSnippets(
        config: ClipboardSyncConfig,
        groups: List<SyncSnippetGroup>,
        snippets: List<SyncSnippet>,
    ): Pair<List<SyncSnippetGroup>, List<SyncSnippet>> {
        if (!config.enabled || !config.syncSnippets) {
            return emptyList<SyncSnippetGroup>() to emptyList()
        }
        return groups.sortedBy { it.position } to snippets
    }
}
