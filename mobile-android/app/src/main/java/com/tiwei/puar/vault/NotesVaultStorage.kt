package com.tiwei.puar.vault

import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.SyncMediaRef
import java.io.File
import java.io.InputStream
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.Locale

/**
 * Markdown 正文结构化块模型，用于原生实时渲染预览（含本地图床图片放大与内联视频播放）。
 */
sealed interface MarkdownBlock {
    data class Heading(val level: Int, val text: String) : MarkdownBlock
    data class Paragraph(val text: String) : MarkdownBlock
    data class BulletItem(val text: String) : MarkdownBlock
    data class TaskItem(val checked: Boolean, val text: String, val taskIndex: Int = 0) : MarkdownBlock
    data class Quote(val text: String) : MarkdownBlock
    data class CodeBlock(val language: String, val code: String) : MarkdownBlock
    data class ImageMedia(val altText: String, val relativePath: String, val fileName: String) : MarkdownBlock
    data class VideoMedia(val altText: String, val relativePath: String, val fileName: String) : MarkdownBlock
    data object Divider : MarkdownBlock
}

/**
 * Markdown 本地图床解析器与 `.md` 文件序列化工具。
 * 严格遵循 `![说明](media/<sha256>.<ext>)` 与 `![video](media/<sha256>.<mp4|mov>)` 相对路径规范。
 */
object MarkdownMediaParser {
    private val mediaLinkRegex = Regex("""!\[([^\]]*)]\((media/([^)\s]+))\)""")
    private val inlineTagRegex = Regex("""(?:^|\s)#([\p{L}\p{N}_\-]{1,24})""")
    private val videoExtensions = setOf("mp4", "mov", "m4v", "webm")

    /** 判断扩展名或标识是否代表视频媒体。 */
    fun isVideoReference(altText: String, fileName: String): Boolean {
        val ext = fileName.substringAfterLast('.', "").lowercase(Locale.ROOT)
        return ext in videoExtensions || altText.trim().equals("video", ignoreCase = true)
    }

    /**
     * 扫描 Markdown 正文引用的所有 `media/<sha256>.<ext>`，拒绝路径穿越并构建 `SyncMediaRef` 列表。
     */
    fun extractMediaRefs(markdownBody: String, mediaDir: File? = null): List<SyncMediaRef> {
        val refs = linkedMapOf<String, SyncMediaRef>()
        mediaLinkRegex.findAll(markdownBody).forEach { match ->
            val relativePath = match.groupValues[2].trim()
            val fileName = match.groupValues[3].trim()
            if (!PuarFormatters.isSafeMediaFileName(fileName)) return@forEach
            val sha256 = fileName.substringBefore('.').lowercase(Locale.ROOT)
            val localFile = mediaDir?.let { File(it, fileName) }
            val size = if (localFile != null && localFile.exists() && localFile.isFile) localFile.length() else 0L
            refs[relativePath] = SyncMediaRef(
                path = "media/$fileName",
                sha256 = sha256,
                size = size,
                mimeType = PuarFormatters.guessMimeType(fileName),
            )
        }
        return refs.values.toList()
    }

    /** 从正文中提取 `#标签` 词条并与已有标签去重合并。 */
    fun extractInlineTags(markdownBody: String, existingTags: List<String> = emptyList()): List<String> {
        val merged = linkedSetOf<String>()
        existingTags.map { it.trim().removePrefix("#") }.filter { it.isNotEmpty() }.forEach { merged.add(it) }
        inlineTagRegex.findAll(markdownBody).forEach { match ->
            val tag = match.groupValues[1].trim()
            if (tag.isNotEmpty()) merged.add(tag)
        }
        return merged.toList()
    }

    /**
     * 自动清洗 Markdown 正文中的 `#`、`**`、`` ` ``、`![...](media/...)`、代码块围栏与列表前缀，
     * 生成干净温润的纯文本阅读摘要，绝不在卡片摘要上裸露原始 Markdown 语法符号。
     */
    fun extractCleanSummary(markdownBody: String, maxLength: Int = 120): String {
        if (markdownBody.isBlank()) return ""
        val lines = markdownBody.replace("\r\n", "\n").lines()
        val cleanedParts = mutableListOf<String>()
        var inCodeFence = false

        for (rawLine in lines) {
            val trimmed = rawLine.trim()
            if (trimmed.isEmpty()) continue
            if (trimmed.startsWith("```")) {
                inCodeFence = !inCodeFence
                continue
            }
            if (inCodeFence) {
                if (trimmed.isNotEmpty()) cleanedParts.add(trimmed)
                continue
            }
            if (trimmed == "---" || trimmed == "***" || trimmed == "___") continue

            var text = trimmed
            // 移除图床图片与视频以及普通图片引用 ![alt](url)
            text = text.replace(Regex("""!\[[^\]]*]\([^)]*\)"""), " ")
            // 将普通超链接 [文字](url) 替换为纯文字
            text = text.replace(Regex("""\[([^\]]+)]\([^)]*\)"""), "$1")
            // 移除行首 Markdown 标题井号
            text = text.replace(Regex("""^#{1,6}\s+"""), "")
            // 移除行首引用符号
            text = text.replace(Regex("""^>+\s*"""), "")
            // 移除任务复选列表前缀
            text = text.replace(Regex("""^[-*]\s+\[[ xX]]\s+"""), "")
            // 移除无序与有序列表前缀
            text = text.replace(Regex("""^([-*+]|\d+\.)\s+"""), "")
            // 移除加粗、斜体、删除线与行内反引号包裹符
            text = text.replace(Regex("""\*\*([^*]+)\*\*"""), "$1")
            text = text.replace(Regex("""__([^_]+)__"""), "$1")
            text = text.replace(Regex("""~~([^~]+)~~"""), "$1")
            text = text.replace(Regex("""`([^`]+)`"""), "$1")
            text = text.replace(Regex("""(?<!\*)\*([^*\n]+)\*(?!\*)"""), "$1")
            text = text.replace(Regex("""\s+"""), " ").trim()

            if (text.isNotEmpty()) {
                cleanedParts.add(text)
            }
            if (cleanedParts.sumOf { it.length } >= maxLength * 2) break
        }

        val joined = cleanedParts.joinToString(" · ").replace(Regex("""\s+"""), " ").trim()
        return if (joined.length <= maxLength) joined else joined.take(maxLength).trimEnd() + "…"
    }

    /**
     * 查找笔记或待办记录关联的首个图床媒体引用，供笔记摘要卡右侧展示高清圆角封面缩略图。
     */
    fun findCoverMediaRef(record: SyncDeskRecord, mediaDir: File? = null): SyncMediaRef? {
        if (record.mediaRefs.isNotEmpty()) {
            return record.mediaRefs.firstOrNull { PuarFormatters.isSafeMediaFileName(it.fileName) }
        }
        return extractMediaRefs(record.body, mediaDir).firstOrNull()
    }

    /**
     * 在阅读态直接点击第 `targetTaskIndex` 个 `- [ ]` / `- [x]` 任务项时，
     * 自动原地切换该行的勾选状态并返回更新后的 Markdown 正文（自动跳过代码块内部内容）。
     */
    fun toggleTaskItemInMarkdown(markdownBody: String, targetTaskIndex: Int): String {
        if (targetTaskIndex < 0 || markdownBody.isBlank()) return markdownBody
        val lines = markdownBody.replace("\r\n", "\n").lines().toMutableList()
        var inCodeFence = false
        var currentTaskIdx = 0

        for (i in lines.indices) {
            val raw = lines[i]
            val trimmed = raw.trim()
            if (trimmed.startsWith("```")) {
                inCodeFence = !inCodeFence
                continue
            }
            if (inCodeFence) continue

            val isUnchecked = trimmed.startsWith("- [ ] ") || trimmed.startsWith("* [ ] ")
            val isChecked = trimmed.startsWith("- [x] ", ignoreCase = true) || trimmed.startsWith("* [x] ", ignoreCase = true)
            if (!isUnchecked && !isChecked) continue

            if (currentTaskIdx == targetTaskIndex) {
                val bracketPos = raw.indexOf('[')
                if (bracketPos >= 0 && bracketPos + 2 < raw.length && raw[bracketPos + 2] == ']') {
                    val replacementChar = if (isUnchecked) 'x' else ' '
                    lines[i] = raw.substring(0, bracketPos + 1) + replacementChar + raw.substring(bracketPos + 2)
                }
                break
            }
            currentTaskIdx++
        }
        return lines.joinToString("\n")
    }

    /**
     * 将 Markdown 文本拆分为结构化渲染块，供阅读器渲染原生排版、内联高清图片与视频播放器。
     */
    fun parseBlocks(markdownBody: String): List<MarkdownBlock> {
        if (markdownBody.isBlank()) return emptyList()
        val blocks = mutableListOf<MarkdownBlock>()
        val lines = markdownBody.replace("\r\n", "\n").lines()
        var index = 0
        var taskCounter = 0
        while (index < lines.size) {
            val rawLine = lines[index]
            val trimmed = rawLine.trim()

            if (trimmed.isEmpty()) {
                index++
                continue
            }

            // 围栏代码块
            if (trimmed.startsWith("```")) {
                val lang = trimmed.removePrefix("```").trim()
                val codeLines = mutableListOf<String>()
                index++
                while (index < lines.size && !lines[index].trim().startsWith("```")) {
                    codeLines.add(lines[index])
                    index++
                }
                if (index < lines.size) index++
                blocks.add(MarkdownBlock.CodeBlock(language = lang, code = codeLines.joinToString("\n")))
                continue
            }

            // 分割线
            if (trimmed == "---" || trimmed == "***" || trimmed == "___") {
                blocks.add(MarkdownBlock.Divider)
                index++
                continue
            }

            // 标题
            if (trimmed.startsWith("#")) {
                val hashes = trimmed.takeWhile { it == '#' }.length
                if (hashes in 1..6 && trimmed.getOrNull(hashes) == ' ') {
                    blocks.add(MarkdownBlock.Heading(level = hashes, text = trimmed.substring(hashes + 1).trim()))
                    index++
                    continue
                }
            }

            // 单行或内联图床媒体引用
            val mediaMatches = mediaLinkRegex.findAll(trimmed).toList()
            if (mediaMatches.isNotEmpty()) {
                var cursor = 0
                for (m in mediaMatches) {
                    val before = trimmed.substring(cursor, m.range.first).trim()
                    if (before.isNotEmpty()) {
                        blocks.add(MarkdownBlock.Paragraph(before))
                    }
                    val alt = m.groupValues[1]
                    val relPath = m.groupValues[2]
                    val fileName = m.groupValues[3]
                    if (PuarFormatters.isSafeMediaFileName(fileName)) {
                        if (isVideoReference(alt, fileName)) {
                            blocks.add(MarkdownBlock.VideoMedia(altText = alt, relativePath = relPath, fileName = fileName))
                        } else {
                            blocks.add(MarkdownBlock.ImageMedia(altText = alt, relativePath = relPath, fileName = fileName))
                        }
                    } else {
                        blocks.add(MarkdownBlock.Paragraph(m.value))
                    }
                    cursor = m.range.last + 1
                }
                val tail = trimmed.substring(cursor).trim()
                if (tail.isNotEmpty()) {
                    blocks.add(MarkdownBlock.Paragraph(tail))
                }
                index++
                continue
            }

            // 待办复选列表项
            if (trimmed.startsWith("- [ ] ") || trimmed.startsWith("* [ ] ")) {
                blocks.add(MarkdownBlock.TaskItem(checked = false, text = trimmed.substring(6).trim(), taskIndex = taskCounter++))
                index++
                continue
            }
            if (trimmed.startsWith("- [x] ", ignoreCase = true) || trimmed.startsWith("* [x] ", ignoreCase = true)) {
                blocks.add(MarkdownBlock.TaskItem(checked = true, text = trimmed.substring(6).trim(), taskIndex = taskCounter++))
                index++
                continue
            }

            // 无序列表
            if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) {
                blocks.add(MarkdownBlock.BulletItem(text = trimmed.substring(2).trim()))
                index++
                continue
            }

            // 引用块
            if (trimmed.startsWith(">")) {
                blocks.add(MarkdownBlock.Quote(text = trimmed.removePrefix(">").trim()))
                index++
                continue
            }

            blocks.add(MarkdownBlock.Paragraph(text = rawLine.trimEnd()))
            index++
        }
        return blocks
    }

    /**
     * 将 `SyncDeskRecord` 序列化为带 YAML Frontmatter 的标准 `.md` 文件文本，
     * 使任何外部 Markdown 编辑器打开 `NotesVault/` 都能完整阅读正文与相对路径媒体。
     */
    fun serializeToMarkdownFile(record: SyncDeskRecord): String {
        return buildString {
            appendLine("---")
            appendLine("id: ${record.id}")
            appendLine("kind: ${record.kind}")
            appendLine("title: ${escapeYamlString(record.title)}")
            appendLine("created: ${record.created}")
            appendLine("updated: ${record.updated}")
            appendLine("pinned: ${record.pinned}")
            appendLine("priority: ${record.priority}")
            if (record.completed != null) appendLine("completed: ${record.completed}")
            if (record.scheduled != null) appendLine("scheduled: ${record.scheduled}")
            if (record.sortOrder != null) appendLine("sortOrder: ${record.sortOrder}")
            if (record.tags.isNotEmpty()) {
                appendLine("tags: [${record.tags.joinToString(", ") { escapeYamlString(it) }}]")
            }
            if (record.noteIDs.isNotEmpty()) {
                appendLine("noteIDs: [${record.noteIDs.joinToString(", ") { escapeYamlString(it) }}]")
            }
            appendLine("---")
            appendLine()
            append(record.body)
        }
    }

    /** 从带 YAML Frontmatter 的 `.md` 文件还原 `SyncDeskRecord`。 */
    fun parseFromMarkdownFile(content: String, fallbackId: String, mediaDir: File? = null): SyncDeskRecord {
        val normalized = content.replace("\r\n", "\n")
        if (!normalized.startsWith("---\n")) {
            val firstLine = normalized.lineSequence().firstOrNull()?.removePrefix("#")?.trim().orEmpty()
            return SyncDeskRecord(
                id = fallbackId,
                kind = SyncDeskRecord.KIND_NOTE,
                title = firstLine.ifEmpty { "未命名笔记" },
                body = normalized,
                created = System.currentTimeMillis(),
                updated = System.currentTimeMillis(),
                mediaRefs = extractMediaRefs(normalized, mediaDir),
            )
        }
        val endIdx = normalized.indexOf("\n---\n", startIndex = 4)
        if (endIdx < 0) {
            return SyncDeskRecord(
                id = fallbackId,
                kind = SyncDeskRecord.KIND_NOTE,
                title = "未命名笔记",
                body = normalized,
                created = System.currentTimeMillis(),
                updated = System.currentTimeMillis(),
                mediaRefs = extractMediaRefs(normalized, mediaDir),
            )
        }
        val headerLines = normalized.substring(4, endIdx).lines()
        val body = normalized.substring(endIdx + 5).removePrefix("\n")
        val meta = linkedMapOf<String, String>()
        for (line in headerLines) {
            val colon = line.indexOf(':')
            if (colon <= 0) continue
            val key = line.substring(0, colon).trim()
            val value = line.substring(colon + 1).trim()
            meta[key] = value
        }
        val now = System.currentTimeMillis()
        return SyncDeskRecord(
            id = meta["id"]?.takeIf { it.isNotBlank() } ?: fallbackId,
            kind = meta["kind"]?.takeIf { it == SyncDeskRecord.KIND_TODO || it == SyncDeskRecord.KIND_NOTE }
                ?: SyncDeskRecord.KIND_NOTE,
            title = unescapeYamlString(meta["title"].orEmpty()).ifEmpty { "未命名笔记" },
            body = body,
            created = meta["created"]?.toLongOrNull() ?: now,
            updated = meta["updated"]?.toLongOrNull() ?: now,
            completed = meta["completed"]?.toLongOrNull(),
            pinned = meta["pinned"]?.toBooleanStrictOrNull() ?: false,
            scheduled = meta["scheduled"]?.toLongOrNull(),
            tags = parseYamlList(meta["tags"]),
            noteIDs = parseYamlList(meta["noteIDs"]),
            priority = meta["priority"]?.toIntOrNull() ?: 0,
            sortOrder = meta["sortOrder"]?.toDoubleOrNull(),
            mediaRefs = extractMediaRefs(body, mediaDir),
        )
    }

    /** 流式计算输入流的 SHA-256 十六进制摘要（小写）。 */
    fun computeSha256Hex(input: InputStream): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            if (read > 0) digest.update(buffer, 0, read)
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun escapeYamlString(value: String): String {
        val escaped = value
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\n", " ")
        return "\"$escaped\""
    }

    private fun unescapeYamlString(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.length >= 2 && trimmed.startsWith("\"") && trimmed.endsWith("\"")) {
            return trimmed.substring(1, trimmed.length - 1)
                .replace("\\\"", "\"")
                .replace("\\\\", "\\")
        }
        return trimmed
    }

    private fun parseYamlList(raw: String?): List<String> {
        val trimmed = raw?.trim().orEmpty()
        if (!trimmed.startsWith("[") || !trimmed.endsWith("]")) return emptyList()
        val inner = trimmed.substring(1, trimmed.length - 1).trim()
        if (inner.isEmpty()) return emptyList()
        return inner.split(',').map { unescapeYamlString(it).trim() }.filter { it.isNotEmpty() }
    }
}

/**
 * 本地文件系统 `NotesVault/` 存储管理器：
 * - `NotesVault/notes/<id>.md`：存放每条笔记与待办的 Markdown 文稿；
 * - `NotesVault/media/<sha256>.<ext>`：存放所有本地图床图片与视频文件。
 */
class NotesVaultStorage(val vaultRootDir: File) {
    val notesDir: File = File(vaultRootDir, "notes").apply { mkdirs() }
    val mediaDir: File = File(vaultRootDir, "media").apply { mkdirs() }

    init {
        vaultRootDir.mkdirs()
        notesDir.mkdirs()
        mediaDir.mkdirs()
    }

    /** 将记录写入 `NotesVault/notes/<id>.md`（若记录已被软删除则移除对应的 `.md` 文件）。 */
    fun writeRecordMarkdown(record: SyncDeskRecord) {
        notesDir.mkdirs()
        val safeId = PuarFormatters.sanitizeFileName(record.id, fallbackPrefix = "note")
        val target = File(notesDir, "$safeId.md")
        if (record.deletedAt != null) {
            if (target.exists()) target.delete()
            return
        }
        val content = MarkdownMediaParser.serializeToMarkdownFile(record)
        val temp = File(notesDir, ".$safeId.md.tmp")
        temp.writeText(content, StandardCharsets.UTF_8)
        if (target.exists()) target.delete()
        if (!temp.renameTo(target)) {
            temp.copyTo(target, overwrite = true)
            temp.delete()
        }
    }

    /** 扫描 `NotesVault/notes/` 目录下的全部 `.md` 文件（用于初始化恢复或外部导入）。 */
    fun scanAllMarkdownRecords(): List<SyncDeskRecord> {
        val files = notesDir.listFiles { f -> f.isFile && f.name.endsWith(".md") && !f.name.startsWith(".") }
            ?: return emptyList()
        return files.mapNotNull { file ->
            runCatching {
                val id = file.nameWithoutExtension
                MarkdownMediaParser.parseFromMarkdownFile(file.readText(StandardCharsets.UTF_8), id, mediaDir)
            }.getOrNull()
        }
    }

    /**
     * 将拍照、录像或相册选取的媒体流导入 `NotesVault/media/<sha256>.<ext>`，
     * 并返回插入 Markdown 正文所需的标准语法与 `SyncMediaRef`。
     */
    fun importMediaStream(
        extension: String,
        altLabel: String = "",
        isVideo: Boolean = false,
        openStream: () -> InputStream,
    ): Pair<String, SyncMediaRef> {
        mediaDir.mkdirs()
        val cleanExt = extension.trim().trimStart('.').lowercase(Locale.ROOT).ifEmpty {
            if (isVideo) "mp4" else "jpg"
        }
        val tempFile = File(mediaDir, ".import_${System.nanoTime()}.part")
        val digest = MessageDigest.getInstance("SHA-256")
        var totalBytes = 0L

        try {
            openStream().buffered(64 * 1024).use { input ->
                tempFile.outputStream().buffered(64 * 1024).use { output ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val count = input.read(buf)
                        if (count < 0) break
                        if (count > 0) {
                            digest.update(buf, 0, count)
                            output.write(buf, 0, count)
                            totalBytes += count
                        }
                    }
                    output.flush()
                }
            }
            val sha256 = digest.digest().joinToString("") { "%02x".format(it) }
            val finalFileName = "$sha256.$cleanExt"
            val finalFile = File(mediaDir, finalFileName)
            if (finalFile.exists() && finalFile.length() == totalBytes) {
                tempFile.delete()
            } else {
                if (finalFile.exists()) finalFile.delete()
                if (!tempFile.renameTo(finalFile)) {
                    tempFile.copyTo(finalFile, overwrite = true)
                    tempFile.delete()
                }
            }
            val relativePath = "media/$finalFileName"
            val resolvedIsVideo = isVideo || MarkdownMediaParser.isVideoReference(altLabel, finalFileName)
            val effectiveAlt = when {
                resolvedIsVideo -> "video"
                altLabel.isNotBlank() -> altLabel.trim()
                else -> "图片"
            }
            val markdownSnippet = "![$effectiveAlt]($relativePath)"
            val ref = SyncMediaRef(
                path = relativePath,
                sha256 = sha256,
                size = finalFile.length(),
                mimeType = PuarFormatters.guessMimeType(finalFileName),
            )
            return markdownSnippet to ref
        } finally {
            if (tempFile.exists()) tempFile.delete()
        }
    }

    /** 根据相对路径 `media/<sha256>.<ext>` 或纯文件名解析本地图床文件。 */
    fun resolveMediaFile(pathOrName: String): File? {
        val fileName = pathOrName.trim().removePrefix("media/")
        if (!PuarFormatters.isSafeMediaFileName(fileName)) return null
        return File(mediaDir, fileName)
    }

    /** 检查指定媒体文件是否已存在于本地 `NotesVault/media/`。 */
    fun hasMediaFile(pathOrName: String): Boolean {
        val file = resolveMediaFile(pathOrName) ?: return false
        return file.exists() && file.isFile && file.length() > 0L
    }
}
