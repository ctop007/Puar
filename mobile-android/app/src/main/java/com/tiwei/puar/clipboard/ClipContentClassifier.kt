package com.tiwei.puar.clipboard

import com.tiwei.puar.protocol.SyncClipEntry
import java.net.URI
import java.util.Locale
import kotlin.math.roundToInt

/**
 * 剪贴板颜色色卡模型（对齐桌面端 `ClipColorSwatch` 规范）：
 * 支持 `#RGB`、`#RGBA`、`#RRGGBB`、`#AARRGGBB`、`rgb(r, g, b)` 与 `rgba(r, g, b, a)`。
 */
data class ClipColorSwatch(
    val red: Int,
    val green: Int,
    val blue: Int,
    val alpha: Float = 1f,
    private val rawAlphaText: String? = null,
) {
    /** 是否包含半透明通道（用于决定是否渲染棋盘格透明衬底）。 */
    val hasTransparency: Boolean
        get() = alpha < 0.999f

    /** 转换为 32 位 ARGB 整数供 Compose Color 或 Android View 渲染。 */
    val argbLong: Long
        get() {
            val a = (alpha.coerceIn(0f, 1f) * 255f).roundToInt() and 0xFF
            val r = red.coerceIn(0, 255) and 0xFF
            val g = green.coerceIn(0, 255) and 0xFF
            val b = blue.coerceIn(0, 255) and 0xFF
            return ((a.toLong() shl 24) or (r.toLong() shl 16) or (g.toLong() shl 8) or b.toLong()) and 0xFFFFFFFFL
        }

    /** 标准大写 HEX 展示文本（不透明输出 `#RRGGBB`，半透明输出 `#AARRGGBB`）。 */
    val hexLabel: String
        get() {
            val r = red.coerceIn(0, 255)
            val g = green.coerceIn(0, 255)
            val b = blue.coerceIn(0, 255)
            return if (!hasTransparency) {
                String.format(Locale.US, "#%02X%02X%02X", r, g, b)
            } else {
                val a = (alpha.coerceIn(0f, 1f) * 255f).roundToInt().coerceIn(0, 255)
                String.format(Locale.US, "#%02X%02X%02X%02X", a, r, g, b)
            }
        }

    /** 标准 RGB / RGBA 展示文本。 */
    val rgbLabel: String
        get() {
            val base = "${red.coerceIn(0, 255)}, ${green.coerceIn(0, 255)}, ${blue.coerceIn(0, 255)}"
            if (!hasTransparency) return "RGB($base)"
            val alphaStr = rawAlphaText ?: String.format(Locale.US, "%.2f", alpha.coerceIn(0f, 1f))
                .trimEnd('0')
                .trimEnd('.')
            return "RGBA($base, $alphaStr)"
        }

    companion object {
        private val rgbFuncRegex = Regex(
            pattern = """^(?i:(rgba?))\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*(?:,\s*(1(?:\.0+)?|0(?:\.\d+)?|\.\d+)\s*)?\)$""",
        )

        /**
         * 尝试从单行文本解析颜色色卡：
         * - `#RGB`（3 位简写）
         * - `#RGBA`（4 位简写，按 CSS 顺序 R-G-B-A）
         * - `#RRGGBB`（6 位标准十六进制）
         * - `#AARRGGBB`（8 位 Android 标准带透明度十六进制）
         * - `rgb(r, g, b)` 与 `rgba(r, g, b, a)`
         */
        fun parseOrNull(rawText: String?): ClipColorSwatch? {
            val trimmed = rawText?.trim().orEmpty()
            if (trimmed.isEmpty() || trimmed.length > 48 || trimmed.any { it == '\n' || it == '\r' }) {
                return null
            }
            if (trimmed.startsWith("#")) {
                val digits = trimmed.substring(1)
                if (digits.length !in setOf(3, 4, 6, 8) || !digits.all { it.isHexChar() }) {
                    return null
                }
                return when (digits.length) {
                    3 -> {
                        val r = "${digits[0]}${digits[0]}".toInt(16)
                        val g = "${digits[1]}${digits[1]}".toInt(16)
                        val b = "${digits[2]}${digits[2]}".toInt(16)
                        ClipColorSwatch(r, g, b, 1f)
                    }
                    4 -> {
                        val r = "${digits[0]}${digits[0]}".toInt(16)
                        val g = "${digits[1]}${digits[1]}".toInt(16)
                        val b = "${digits[2]}${digits[2]}".toInt(16)
                        val a = "${digits[3]}${digits[3]}".toInt(16) / 255f
                        ClipColorSwatch(r, g, b, a)
                    }
                    6 -> {
                        val r = digits.substring(0, 2).toInt(16)
                        val g = digits.substring(2, 4).toInt(16)
                        val b = digits.substring(4, 6).toInt(16)
                        ClipColorSwatch(r, g, b, 1f)
                    }
                    8 -> {
                        // 8 位采用 Android 平台标准的 #AARRGGBB 顺序解析
                        val a = digits.substring(0, 2).toInt(16) / 255f
                        val r = digits.substring(2, 4).toInt(16)
                        val g = digits.substring(4, 6).toInt(16)
                        val b = digits.substring(6, 8).toInt(16)
                        ClipColorSwatch(r, g, b, a)
                    }
                    else -> null
                }
            }

            if (trimmed.startsWith("rgb", ignoreCase = true)) {
                val match = rgbFuncRegex.matchEntire(trimmed) ?: return null
                val fnName = match.groupValues[1].lowercase(Locale.ROOT)
                val r = match.groupValues[2].toIntOrNull() ?: return null
                val g = match.groupValues[3].toIntOrNull() ?: return null
                val b = match.groupValues[4].toIntOrNull() ?: return null
                if (r !in 0..255 || g !in 0..255 || b !in 0..255) return null
                val alphaRaw = match.groupValues[5].takeIf { it.isNotEmpty() }
                if ((fnName == "rgba") != (alphaRaw != null)) return null
                return if (alphaRaw != null) {
                    val normalizedAlphaText = if (alphaRaw.startsWith(".")) "0$alphaRaw" else alphaRaw
                    val alphaVal = normalizedAlphaText.toFloatOrNull() ?: return null
                    if (alphaVal !in 0f..1f) return null
                    ClipColorSwatch(r, g, b, alphaVal, normalizedAlphaText)
                } else {
                    ClipColorSwatch(r, g, b, 1f)
                }
            }

            return null
        }

        private fun Char.isHexChar(): Boolean =
            this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'
    }
}

/**
 * 剪贴板条目语义识别分类结果（对齐桌面端 `ClipPalette` 语义色调体系）。
 */
sealed interface ClipSemanticKind {
    /** 颜色色卡条目（展示真实色块、棋盘格透明底、HEX 与 RGB 值）。 */
    data class ColorSwatch(val swatch: ClipColorSwatch) : ClipSemanticKind

    /** 网页链接条目（靛蓝色调、高亮域名、支持一键复制与浏览器打开）。 */
    data class WebLink(val url: String, val host: String) : ClipSemanticKind

    /** 代码片段条目（森绿色调、等宽代码排版展示）。 */
    data class CodeSnippet(val languageHint: String) : ClipSemanticKind

    /** 图片媒体条目（暖琥珀色调）。 */
    data object Image : ClipSemanticKind

    /** 视频媒体条目（暖琥珀色调）。 */
    data object Video : ClipSemanticKind

    /** 纯文本条目（松青主题色调）。 */
    data object PlainText : ClipSemanticKind
}

/**
 * 智能剪贴板内容分类器。
 */
object ClipContentClassifier {
    private val codeKeywordRegex = Regex(
        """(?m)^\s*(fun\s+\w+|class\s+\w+|interface\s+\w+|import\s+[\w.*]+|package\s+[\w.]+|const\s+\w+|let\s+\w+\s*=|function\s+\w+|def\s+\w+\s*\(|SELECT\s+.+\s+FROM\s+|#include\s*<|#!/usr/bin|@Composable|public\s+static\s+|private\s+val\s+)""",
    )

    /** 对跨端剪贴板条目进行智能语义识别。 */
    fun classify(entry: SyncClipEntry): ClipSemanticKind {
        return when (entry.kind.lowercase(Locale.ROOT)) {
            SyncClipEntry.KIND_IMAGE -> ClipSemanticKind.Image
            SyncClipEntry.KIND_VIDEO -> ClipSemanticKind.Video
            else -> classifyText(entry.text)
        }
    }

    /** 对纯文本内容进行颜色、URL 链接、代码片段与普通文本语义分类。 */
    fun classifyText(rawText: String?): ClipSemanticKind {
        val trimmed = rawText?.trim().orEmpty()
        if (trimmed.isEmpty()) return ClipSemanticKind.PlainText

        // 1. 优先识别颜色色值
        ClipColorSwatch.parseOrNull(trimmed)?.let { swatch ->
            return ClipSemanticKind.ColorSwatch(swatch)
        }

        // 2. 识别单行无空白 http/https URL 链接
        if ((trimmed.startsWith("http://", ignoreCase = true) || trimmed.startsWith("https://", ignoreCase = true)) &&
            trimmed.none { it.isWhitespace() }
        ) {
            val uri = runCatching { URI(trimmed) }.getOrNull()
            val scheme = uri?.scheme?.lowercase(Locale.ROOT)
            val host = uri?.host?.trim().orEmpty()
            if ((scheme == "http" || scheme == "https") && host.isNotEmpty()) {
                return ClipSemanticKind.WebLink(url = trimmed, host = host.removePrefix("www."))
            }
        }

        // 3. 识别围栏代码块或典型多行源代码片段
        if (trimmed.startsWith("```") && trimmed.endsWith("```") && trimmed.lines().size >= 2) {
            val lang = trimmed.lineSequence().first().removePrefix("```").trim().ifEmpty { "代码" }
            return ClipSemanticKind.CodeSnippet(lang)
        }
        val lineCount = trimmed.lines().size
        if (lineCount >= 2 && codeKeywordRegex.containsMatchIn(trimmed)) {
            return ClipSemanticKind.CodeSnippet(detectCodeLanguage(trimmed))
        }
        if (lineCount >= 3 && trimmed.startsWith("{") && trimmed.endsWith("}") && trimmed.contains("\":")) {
            return ClipSemanticKind.CodeSnippet("JSON")
        }

        return ClipSemanticKind.PlainText
    }

    private fun detectCodeLanguage(code: String): String {
        return when {
            code.contains("@Composable") || code.contains("fun ") || code.contains("private val ") -> "Kotlin"
            code.contains("import SwiftUI") || code.contains("struct ") && code.contains(": View") -> "Swift"
            code.contains("def ") && code.contains("import ") -> "Python"
            code.contains("const ") || code.contains("function ") || code.contains("=>") -> "JS/TS"
            code.contains("SELECT ", ignoreCase = true) && code.contains("FROM ", ignoreCase = true) -> "SQL"
            code.contains("#!/") -> "Shell"
            else -> "代码"
        }
    }
}
