package com.tiwei.puar

import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.TodoPriority
import com.tiwei.puar.vault.MarkdownBlock
import com.tiwei.puar.vault.MarkdownMediaParser
import com.tiwei.puar.vault.NotesMergeEngine
import com.tiwei.puar.vault.NotesVaultStorage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.nio.charset.StandardCharsets
import java.nio.file.Files

/**
 * 本地目录图床（`NotesVault/`）、Markdown 媒体语法解析、待办优先级排序与 LWW 并发冲突零丢失合并引擎单元测试。
 */
class NotesVaultAndMergeEngineTest {

    @Test
    fun `NotesVault 本地文件系统图床流式导入与 Markdown 文件读写闭环`() {
        val tempRoot = Files.createTempDirectory("puar_notes_vault_test").toFile()
        try {
            val vault = NotesVaultStorage(tempRoot)
            val fakeImageBytes = "fake-png-binary-payload".toByteArray(StandardCharsets.UTF_8)
            val fakeVideoBytes = "fake-mp4-video-stream".toByteArray(StandardCharsets.UTF_8)

            val (imgMarkdown, imgRef) = vault.importMediaStream(
                extension = "png",
                altLabel = "架构示意图",
                isVideo = false,
                openStream = { ByteArrayInputStream(fakeImageBytes) },
            )
            val (vidMarkdown, vidRef) = vault.importMediaStream(
                extension = "mp4",
                altLabel = "演示视频",
                isVideo = true,
                openStream = { ByteArrayInputStream(fakeVideoBytes) },
            )

            assertTrue(imgMarkdown.startsWith("![架构示意图](media/") && imgMarkdown.endsWith(".png)"))
            assertTrue(vidMarkdown.startsWith("![video](media/") && vidMarkdown.endsWith(".mp4)"))
            assertTrue(vault.hasMediaFile(imgRef.fileName))
            assertTrue(vault.hasMediaFile(vidRef.fileName))

            val body = """
                # 产品迭代周记
                
                今日灵感记录 #产品 #跨端
                
                $imgMarkdown
                
                $vidMarkdown
                
                ![恶意穿越尝试](media/../../etc/passwd)
            """.trimIndent()

            val extractedRefs = MarkdownMediaParser.extractMediaRefs(body, vault.mediaDir)
            // 路径穿越引用必须被拒绝，仅保留 2 个合法的哈希图床媒体
            assertEquals(2, extractedRefs.size)
            assertEquals(fakeImageBytes.size.toLong(), extractedRefs[0].size)
            assertEquals("video/mp4", extractedRefs[1].mimeType)

            val tags = MarkdownMediaParser.extractInlineTags(body, listOf("默认"))
            assertEquals(listOf("默认", "产品", "跨端"), tags)

            val blocks = MarkdownMediaParser.parseBlocks(body)
            assertTrue(blocks.any { it is MarkdownBlock.Heading && it.text == "产品迭代周记" })
            assertTrue(blocks.any { it is MarkdownBlock.ImageMedia && it.fileName == imgRef.fileName })
            assertTrue(blocks.any { it is MarkdownBlock.VideoMedia && it.fileName == vidRef.fileName })

            // 验证 NotesVault/notes/<id>.md 落盘与反序列化以及软删除清理
            val note = SyncDeskRecord(
                id = "note-uuid-001",
                kind = SyncDeskRecord.KIND_NOTE,
                title = "产品构思笔记",
                body = body,
                created = 1735440000000L,
                updated = 1735443600000L,
                pinned = true,
                tags = tags,
                mediaRefs = extractedRefs,
            )
            vault.writeRecordMarkdown(note)
            val scanned = vault.scanAllMarkdownRecords()
            assertEquals(1, scanned.size)
            assertEquals("产品构思笔记", scanned.first().title)
            assertTrue(scanned.first().pinned)
            assertEquals(2, scanned.first().mediaRefs.size)

            // 软删除后本地 .md 文件应当被移除
            vault.writeRecordMarkdown(note.copy(deletedAt = 1735444000000L))
            assertFalse(vault.scanAllMarkdownRecords().any { it.id == "note-uuid-001" })
        } finally {
            tempRoot.deleteRecursively()
        }
    }

    @Test
    fun `双端同一同步周期并发修改正文时保留较新主记录并自动派生同步冲突副本`() {
        val since = 1_000L
        val localNote = SyncDeskRecord(
            id = "shared-note-1",
            kind = SyncDeskRecord.KIND_NOTE,
            title = "会议纪要",
            body = "手机端离线补充的行动项 A",
            created = 500L,
            updated = 2_000L,
        )
        val remoteNote = SyncDeskRecord(
            id = "shared-note-1",
            kind = SyncDeskRecord.KIND_NOTE,
            title = "会议纪要",
            body = "电脑端同时撰写的决议 B\n\n![白板](media/aabbccdd.jpg)",
            created = 500L,
            updated = 2_500L,
        )

        val outcome = NotesMergeEngine.merge(
            localRecords = listOf(localNote),
            remoteChanges = listOf(remoteNote),
            sinceMillis = since,
            nowMillis = 3_000L,
            newIdProvider = { "conflict-copy-uuid" },
        )

        // 主记录采用时间戳较新的电脑端版本，同时手机端离线内容另存为冲突副本，绝不丢数据
        assertEquals(2, outcome.recordsToPersist.size)
        val primary = outcome.recordsToPersist.first { it.id == "shared-note-1" }
        assertTrue(primary.body.contains("决议 B"))

        assertEquals(1, outcome.generatedConflictCopies.size)
        val conflictCopy = outcome.generatedConflictCopies.first()
        assertEquals("conflict-copy-uuid", conflictCopy.id)
        assertEquals("会议纪要（同步冲突副本）", conflictCopy.title)
        assertEquals("手机端离线补充的行动项 A", conflictCopy.body)
        assertTrue("aabbccdd.jpg" in outcome.requiredMediaFileNames)
    }

    @Test
    fun `软删除墓碑 deletedAt 同步防复活与待办 1-3 档优先级排序验证`() {
        val local = SyncDeskRecord(
            id = "todo-1",
            kind = SyncDeskRecord.KIND_TODO,
            title = "旧待办",
            created = 100L,
            updated = 1_200L,
        )
        val remoteDeletedTombstone = local.copy(
            updated = 1_500L,
            deletedAt = 1_500L,
        )
        val mergeOutcome = NotesMergeEngine.merge(
            localRecords = listOf(local),
            remoteChanges = listOf(remoteDeletedTombstone),
            sinceMillis = 1_000L,
        )
        assertEquals(1, mergeOutcome.recordsToPersist.size)
        assertEquals(1_500L, mergeOutcome.recordsToPersist.first().deletedAt)
        assertTrue(mergeOutcome.generatedConflictCopies.isEmpty())

        // 验证待办优先级排序：未完成 1档 -> 2档 -> 3档 -> 无优先级 -> 已完成
        val lowTodo = SyncDeskRecord("t-low", "todo", "低优", created = 1, updated = 10, priority = TodoPriority.LOW.code)
        val highTodo = SyncDeskRecord("t-high", "todo", "高优", created = 1, updated = 5, priority = TodoPriority.HIGH.code)
        val medTodo = SyncDeskRecord("t-med", "todo", "中优", created = 1, updated = 8, priority = TodoPriority.MEDIUM.code)
        val doneHigh = SyncDeskRecord("t-done", "todo", "已完成高优", created = 1, updated = 20, priority = TodoPriority.HIGH.code, completed = 20L)

        val sorted = listOf(lowTodo, doneHigh, medTodo, highTodo).sortedWith(SyncDeskRecord.todoComparator)
        assertEquals(listOf("t-high", "t-med", "t-low", "t-done"), sorted.map { it.id })
    }
}
