package com.tiwei.puar

import com.tiwei.puar.clipboard.ClipColorSwatch
import com.tiwei.puar.clipboard.ClipContentClassifier
import com.tiwei.puar.clipboard.ClipSemanticKind
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.ui.theme.HandworkAccentPreset
import com.tiwei.puar.ui.theme.buildHandworkExtendedColors
import com.tiwei.puar.vault.MarkdownBlock
import com.tiwei.puar.vault.MarkdownMediaParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Handwork 6 套主题色调色板、智能剪贴板语义分类器（颜色色块 / URL 链接 / 代码片段）
 * 与 Markdown 纯文本摘要清洗及交互式任务复选切换单元测试。
 */
class HandworkDesignAndClassifierTest {

    @Test
    fun `Handwork 6 套桌面端同款主题色深浅色计算与预设回退验证`() {
        assertEquals(6, HandworkAccentPreset.entries.size)
        assertEquals(0x0B8762, HandworkAccentPreset.DEFAULT_RGB)
        assertEquals(HandworkAccentPreset.PINE_GREEN, HandworkAccentPreset.fromRgb(0x0B8762))
        assertEquals(HandworkAccentPreset.OCEAN_BLUE, HandworkAccentPreset.fromRgb(0x2563B8))
        assertEquals(HandworkAccentPreset.INDIGO_PURPLE, HandworkAccentPreset.fromRgb(0x7351B1))
        assertEquals(HandworkAccentPreset.ROSE_CRIMSON, HandworkAccentPreset.fromRgb(0xB83E72))
        assertEquals(HandworkAccentPreset.TERRACOTTA_ORANGE, HandworkAccentPreset.fromRgb(0xB65323))
        assertEquals(HandworkAccentPreset.GRAPHITE_SLATE, HandworkAccentPreset.fromRgb(0x586472))
        assertEquals(HandworkAccentPreset.PINE_GREEN, HandworkAccentPreset.fromRgb(0x123456))

        HandworkAccentPreset.entries.forEach { preset ->
            val light = buildHandworkExtendedColors(accentRgb = preset.rgb, darkTheme = false)
            val dark = buildHandworkExtendedColors(accentRgb = preset.rgb, darkTheme = true)
            assertFalse(light.isDark)
            assertTrue(dark.isDark)
            assertEquals(preset.rgb, light.accentRgb)
            assertEquals(preset.rgb, dark.accentRgb)
        }
    }

    @Test
    fun `剪贴板颜色色卡解析器支持 HEX 简写标准带透明度与 RGB 函数语法`() {
        val pine = ClipColorSwatch.parseOrNull("#0B8762")
        assertNotNull(pine)
        assertEquals("#0B8762", pine!!.hexLabel)
        assertEquals("RGB(11, 135, 98)", pine.rgbLabel)
        assertFalse(pine.hasTransparency)

        val shortHex = ClipColorSwatch.parseOrNull("#0f8")
        assertNotNull(shortHex)
        assertEquals("#00FF88", shortHex!!.hexLabel)

        val argbHex = ClipColorSwatch.parseOrNull("#802563B8")
        assertNotNull(argbHex)
        assertTrue(argbHex!!.hasTransparency)
        assertEquals("#802563B8", argbHex.hexLabel)

        val rgbaFn = ClipColorSwatch.parseOrNull("rgba(37, 99, 184, 0.45)")
        assertNotNull(rgbaFn)
        assertTrue(rgbaFn!!.hasTransparency)
        assertEquals("RGBA(37, 99, 184, 0.45)", rgbaFn.rgbLabel)

        assertNull(ClipColorSwatch.parseOrNull("#12345"))
        assertNull(ClipColorSwatch.parseOrNull("rgb(300, 10, 20)"))
        assertNull(ClipColorSwatch.parseOrNull("rgba(10, 20, 30)"))
    }

    @Test
    fun `剪贴板智能语义分类识别颜色网页链接代码片段与媒体`() {
        val colorKind = ClipContentClassifier.classifyText("  #0B8762 ")
        assertTrue(colorKind is ClipSemanticKind.ColorSwatch)

        val linkKind = ClipContentClassifier.classifyText("https://www.eyhui.com/docs/sync?v=2")
        assertTrue(linkKind is ClipSemanticKind.WebLink)
        assertEquals("eyhui.com", (linkKind as ClipSemanticKind.WebLink).host)

        val kotlinCode = """
            @Composable
            fun GreetingCard(name: String) {
                Text("你好")
            }
        """.trimIndent()
        val codeKind = ClipContentClassifier.classifyText(kotlinCode)
        assertTrue(codeKind is ClipSemanticKind.CodeSnippet)
        assertEquals("Kotlin", (codeKind as ClipSemanticKind.CodeSnippet).languageHint)

        val imgEntry = SyncClipEntry(
            id = "img-1",
            origin = SyncClipEntry.ORIGIN_MAC,
            deviceName = "Mac Studio",
            kind = SyncClipEntry.KIND_IMAGE,
            mediaId = "aabbcc.png",
            createdAt = 1000L,
        )
        assertEquals(ClipSemanticKind.Image, ClipContentClassifier.classify(imgEntry))
    }

    @Test
    fun `Markdown 纯文本摘要清洗彻底剥离井号星号反引号与图床语法`() {
        val rawMarkdown = """
            # 年度旗舰设计复盘
            
            > 核心原则：**温润克制**，彻底告别 `OutlinedTextField` 生硬黑框！
            
            ![架构图](media/a1b2c3d4e5.png)
            ![video](media/99887766.mp4)
            
            - [ ] 完成 [跨端协议](https://example.com) 联调
            - [x] 验证 **100%** 中文注释
        """.trimIndent()

        val summary = MarkdownMediaParser.extractCleanSummary(rawMarkdown, maxLength = 120)
        assertFalse(summary.contains("#"))
        assertFalse(summary.contains("**"))
        assertFalse(summary.contains("`"))
        assertFalse(summary.contains("!["))
        assertFalse(summary.contains("media/"))
        assertTrue(summary.contains("年度旗舰设计复盘"))
        assertTrue(summary.contains("温润克制"))
        assertTrue(summary.contains("跨端协议"))

        val record = SyncDeskRecord(
            id = "n-1",
            kind = SyncDeskRecord.KIND_NOTE,
            title = "测试",
            body = rawMarkdown,
            created = 1L,
            updated = 2L,
        )
        val cover = MarkdownMediaParser.findCoverMediaRef(record)
        assertNotNull(cover)
        assertEquals("a1b2c3d4e5.png", cover!!.fileName)
    }

    @Test
    fun `阅读态点击交互式复选框精准切换指定行且跳过代码块内伪列表`() {
        val md = """
            # 发布清单
            ```markdown
            - [ ] 代码块里的示例不能被误改
            ```
            - [ ] 第一项待办
            - [x] 第二项已完成
        """.trimIndent()

        val blocks = MarkdownMediaParser.parseBlocks(md)
        val tasks = blocks.filterIsInstance<MarkdownBlock.TaskItem>()
        assertEquals(2, tasks.size)
        assertEquals(0, tasks[0].taskIndex)
        assertFalse(tasks[0].checked)
        assertEquals(1, tasks[1].taskIndex)
        assertTrue(tasks[1].checked)

        // 切换第 0 个真实任务项为已完成
        val toggledFirst = MarkdownMediaParser.toggleTaskItemInMarkdown(md, 0)
        assertTrue(toggledFirst.contains("- [ ] 代码块里的示例不能被误改"))
        assertTrue(toggledFirst.contains("- [x] 第一项待办"))

        // 切换第 1 个真实任务项为未完成
        val toggledSecond = MarkdownMediaParser.toggleTaskItemInMarkdown(toggledFirst, 1)
        assertTrue(toggledSecond.contains("- [ ] 第二项已完成"))
    }
}
