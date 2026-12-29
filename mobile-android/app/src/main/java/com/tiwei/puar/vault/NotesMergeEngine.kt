package com.tiwei.puar.vault

import com.tiwei.puar.protocol.SyncDeskRecord
import java.util.UUID

/**
 * 双向增量同步合并结果。
 */
data class NotesMergeOutcome(
    /** 需要落盘写入本机数据库与 `NotesVault/notes/` 的记录列表（含主记录与自动生成的冲突副本）。 */
    val recordsToPersist: List<SyncDeskRecord>,
    /** 本端合并期间新生成的冲突副本（需要标记为 `dirty = true` 在下一轮同步回传对端）。 */
    val generatedConflictCopies: List<SyncDeskRecord>,
    /** 所有有效记录中引用但本机尚缺失、需要从电脑端下载的媒体文件名集合。 */
    val requiredMediaFileNames: Set<String>,
)

/**
 * 待办与 Markdown 笔记双向增量合并引擎（LWW + 并发编辑冲突副本零丢失保护）。
 *
 * 严格遵循协议规范第三章第 3 节：
 * 1. 若某 `id` 本机不存在：若 `deletedAt == null` 直接插入；若 `deletedAt != null` 记录软删除墓碑防止复活。
 * 2. 若某 `id` 双端均存在：
 *    - 比较有效变更时间 `max(updated, deletedAt ?: 0)`，时间戳较新的一方成为主记录；
 *    - 若双端在同一同步周期内均修改了同一篇笔记的正文且内容不同
 *      （`local.updated > sinceMillis && incoming.updated > sinceMillis && local.body != incoming.body && incoming.deletedAt == null && local.deletedAt == null`），
 *      保留较新版本为主记录，同时自动将另一版本另存为 `「<标题>（同步冲突副本）」` 新 UUID 记录，确保用户一字一句绝不丢失！
 */
object NotesMergeEngine {
    const val CONFLICT_SUFFIX = "（同步冲突副本）"

    fun merge(
        localRecords: List<SyncDeskRecord>,
        remoteChanges: List<SyncDeskRecord>,
        sinceMillis: Long,
        nowMillis: Long = System.currentTimeMillis(),
        newIdProvider: () -> String = { UUID.randomUUID().toString().lowercase() },
    ): NotesMergeOutcome {
        val mergedById = linkedMapOf<String, SyncDeskRecord>()
        localRecords.forEach { mergedById[it.id] = it }

        val toPersist = linkedMapOf<String, SyncDeskRecord>()
        val conflictCopies = mutableListOf<SyncDeskRecord>()

        for (incoming in remoteChanges) {
            val local = mergedById[incoming.id]
            if (local == null) {
                mergedById[incoming.id] = incoming
                toPersist[incoming.id] = incoming
                continue
            }

            val isConcurrentBodyConflict =
                local.updated > sinceMillis &&
                    incoming.updated > sinceMillis &&
                    local.deletedAt == null &&
                    incoming.deletedAt == null &&
                    local.body != incoming.body

            if (isConcurrentBodyConflict) {
                val incomingIsNewer = incoming.effectiveTimestamp >= local.effectiveTimestamp
                val primary = if (incomingIsNewer) incoming else local
                val secondary = if (incomingIsNewer) local else incoming

                mergedById[primary.id] = primary
                toPersist[primary.id] = primary

                // 若远端已生成相同正文的冲突副本则避免重复派生
                val alreadyHasSameConflictCopy = mergedById.values.any {
                    it.deletedAt == null &&
                        it.title.contains(CONFLICT_SUFFIX) &&
                        it.body == secondary.body
                }
                if (!alreadyHasSameConflictCopy) {
                    val baseTitle = secondary.title.removeSuffix(CONFLICT_SUFFIX).ifBlank { "未命名笔记" }
                    val copyId = newIdProvider()
                    val conflictRecord = secondary.copy(
                        id = copyId,
                        title = "$baseTitle$CONFLICT_SUFFIX",
                        created = nowMillis,
                        updated = maxOf(nowMillis, primary.updated + 1L),
                        deletedAt = null,
                        pinned = false,
                    )
                    mergedById[copyId] = conflictRecord
                    toPersist[copyId] = conflictRecord
                    conflictCopies.add(conflictRecord)
                }
            } else {
                // 标准 LWW（含 deletedAt 软删除墓碑时间戳比较）
                if (incoming.effectiveTimestamp > local.effectiveTimestamp ||
                    (incoming.effectiveTimestamp == local.effectiveTimestamp && incoming.deletedAt != null && local.deletedAt == null)
                ) {
                    mergedById[incoming.id] = incoming
                    toPersist[incoming.id] = incoming
                }
            }
        }

        // 收集所有未删除记录引用的媒体文件名
        val mediaNames = linkedSetOf<String>()
        mergedById.values.filter { it.deletedAt == null }.forEach { record ->
            record.mediaRefs.forEach { ref ->
                val name = ref.fileName
                if (name.isNotBlank()) mediaNames.add(name)
            }
            MarkdownMediaParser.extractMediaRefs(record.body).forEach { ref ->
                val name = ref.fileName
                if (name.isNotBlank()) mediaNames.add(name)
            }
        }

        return NotesMergeOutcome(
            recordsToPersist = toPersist.values.toList(),
            generatedConflictCopies = conflictCopies,
            requiredMediaFileNames = mediaNames,
        )
    }
}
