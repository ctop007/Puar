package com.tiwei.puar

import com.tiwei.puar.clipboard.ClipboardPolicyEngine
import com.tiwei.puar.protocol.ClipboardSyncConfig
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.protocol.SyncSnippetGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 电脑端主控剪贴板策略（类型过滤、maxHistoryCount FIFO 容量裁剪与孤立媒体回收、常用片段按需开关）单元测试。
 */
class ClipboardPolicyEngineTest {

    @Test
    fun `遵循电脑端主控配置过滤文本图片与视频同步类型`() {
        val entries = listOf(
            SyncClipEntry(id = "1", origin = "mac", deviceName = "Mac", kind = "text", text = "你好", createdAt = 100L),
            SyncClipEntry(id = "2", origin = "mac", deviceName = "Mac", kind = "image", mediaId = "img1.png", createdAt = 200L),
            SyncClipEntry(id = "3", origin = "mac", deviceName = "Mac", kind = "video", mediaId = "vid1.mp4", createdAt = 300L),
        )

        // 默认配置：开启文本与图片，关闭视频
        val defaultConfig = ClipboardSyncConfig(
            enabled = true,
            maxHistoryCount = 50,
            syncText = true,
            syncImage = true,
            syncVideo = false,
            syncSnippets = true,
        )
        val filtered = ClipboardPolicyEngine.filterBySyncTypes(entries, defaultConfig)
        assertEquals(listOf("1", "2"), filtered.map { it.id })

        // 全局关闭剪贴板互通时全部过滤
        val disabledConfig = defaultConfig.copy(enabled = false)
        assertTrue(ClipboardPolicyEngine.filterBySyncTypes(entries, disabledConfig).isEmpty())
    }

    @Test
    fun `超出 maxHistoryCount 自动按时间倒序 FIFO 裁剪并精确识别孤立媒体`() {
        val clips = listOf(
            SyncClipEntry(id = "c1", origin = "phone", deviceName = "Phone", kind = "image", mediaId = "old_only.png", createdAt = 100L),
            SyncClipEntry(id = "c2", origin = "phone", deviceName = "Phone", kind = "image", mediaId = "shared_with_mac.png", createdAt = 200L),
            SyncClipEntry(id = "c3", origin = "phone", deviceName = "Phone", kind = "text", text = "保留文本", createdAt = 300L),
            SyncClipEntry(id = "c4", origin = "phone", deviceName = "Phone", kind = "image", mediaId = "latest.png", createdAt = 400L),
        )
        val retainedMacClips = listOf(
            SyncClipEntry(id = "m1", origin = "mac", deviceName = "Mac", kind = "image", mediaId = "shared_with_mac.png", createdAt = 350L),
        )

        // 上限设为 2 条：c4(400) 与 c3(300) 保留；c2(200) 与 c1(100) 被淘汰
        // 但 c2 的媒体 shared_with_mac.png 仍被电脑端条目 m1 引用，绝不能误判为孤立媒体！
        val result = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
            candidates = clips,
            maxHistoryCount = 2,
            otherRetainedEntries = retainedMacClips,
            previousMediaIdsOnDisk = setOf("stale_disk_orphan.jpg"),
        )

        assertEquals(listOf("c4", "c3"), result.retainedEntries.map { it.id })
        assertEquals(listOf("c2", "c1"), result.evictedEntryIds)
        assertTrue("old_only.png" in result.orphanMediaIds)
        assertTrue("stale_disk_orphan.jpg" in result.orphanMediaIds)
        assertFalse("shared_with_mac.png" in result.orphanMediaIds)
        assertFalse("latest.png" in result.orphanMediaIds)
    }

    @Test
    fun `常用片段遵循 syncSnippets 开关控制`() {
        val groups = listOf(SyncSnippetGroup("g2", "开发", 2), SyncSnippetGroup("g1", "常用回复", 0))
        val snippets = listOf(SyncSnippet("s1", "g1", "常用回复", "收货地址", "上海市徐汇区"))

        val (activeGroups, activeSnippets) = ClipboardPolicyEngine.resolveSyncedSnippets(
            config = ClipboardSyncConfig(enabled = true, syncSnippets = true),
            groups = groups,
            snippets = snippets,
        )
        assertEquals(listOf("g1", "g2"), activeGroups.map { it.id })
        assertEquals(1, activeSnippets.size)

        val (offGroups, offSnippets) = ClipboardPolicyEngine.resolveSyncedSnippets(
            config = ClipboardSyncConfig(enabled = true, syncSnippets = false),
            groups = groups,
            snippets = snippets,
        )
        assertTrue(offGroups.isEmpty())
        assertTrue(offSnippets.isEmpty())
    }
}
