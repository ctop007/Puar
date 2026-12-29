package com.tiwei.puar.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import com.tiwei.puar.protocol.TodoPriority
import kotlin.math.pow

/**
 * 桌面端 `ThemeAccent.swift` 1:1 对齐的 6 套官方主题色预设。
 */
enum class HandworkAccentPreset(
    val displayName: String,
    val rgb: Int,
) {
    PINE_GREEN(displayName = "松绿", rgb = 0x0B8762),
    OCEAN_BLUE(displayName = "海蓝", rgb = 0x2563B8),
    INDIGO_PURPLE(displayName = "靛紫", rgb = 0x7351B1),
    ROSE_CRIMSON(displayName = "玫红", rgb = 0xB83E72),
    TERRACOTTA_ORANGE(displayName = "陶橙", rgb = 0xB65323),
    GRAPHITE_SLATE(displayName = "石墨", rgb = 0x586472);

    companion object {
        const val DEFAULT_RGB: Int = 0x0B8762

        /** 根据保存的 RGB 值匹配预设主题色，未命中时回退至默认松绿。 */
        fun fromRgb(rgb: Int): HandworkAccentPreset =
            entries.firstOrNull { it.rgb == (rgb and 0xFFFFFF) } ?: PINE_GREEN
    }
}

/**
 * 动态主题色调色板计算器（复刻桌面端 `AccentPalette` 亮度自适应混色算法）。
 */
@Immutable
data class ComputedAccentRoles(
    val rgb: Int,
    val accent: Color,
    val accentHover: Color,
    val inkAccent: Color,
    val softAccent: Color,
    val onAccent: Color,
) {
    companion object {
        /** 根据给定 24 位 RGB 与深浅色模式计算完整主题色层次。 */
        fun compute(rawRgb: Int, darkTheme: Boolean): ComputedAccentRoles {
            val rgb = rawRgb and 0xFFFFFF
            if (rgb == HandworkAccentPreset.DEFAULT_RGB) {
                return if (darkTheme) {
                    ComputedAccentRoles(
                        rgb = rgb,
                        accent = Color(0xFF22B588),
                        accentHover = Color(0xFF2BC495),
                        inkAccent = Color(0xFF6FE3BA),
                        softAccent = Color(0xFF1C362D),
                        onAccent = Color(0xFF09281E),
                    )
                } else {
                    ComputedAccentRoles(
                        rgb = rgb,
                        accent = Color(0xFF0B8762),
                        accentHover = Color(0xFF087454),
                        inkAccent = Color(0xFF087050),
                        softAccent = Color(0xFFE6F5EE),
                        onAccent = Color(0xFFFFFFFF),
                    )
                }
            }

            val base = rgbToColor(rgb)
            return if (!darkTheme) {
                var light = base
                var guard = 0
                while (relativeLuminance(light) > 0.18f && guard < 12) {
                    light = mixColor(light, Color.Black, 0.12f)
                    guard++
                }
                ComputedAccentRoles(
                    rgb = rgb,
                    accent = light,
                    accentHover = mixColor(light, Color.Black, 0.12f),
                    inkAccent = mixColor(light, Color.Black, 0.20f),
                    softAccent = mixColor(light, Color.White, 0.90f),
                    onAccent = Color.White,
                )
            } else {
                var dark = base
                var guard = 0
                while (relativeLuminance(dark) < 0.36f && guard < 12) {
                    dark = mixColor(dark, Color.White, 0.12f)
                    guard++
                }
                ComputedAccentRoles(
                    rgb = rgb,
                    accent = dark,
                    accentHover = mixColor(dark, Color.White, 0.12f),
                    inkAccent = mixColor(dark, Color.White, 0.34f),
                    softAccent = mixColor(dark, Color(0xFF161918), 0.82f),
                    onAccent = Color(0xFF101413),
                )
            }
        }

        /** 将 24 位 RGB 整数转换为不透明 Compose Color。 */
        fun rgbToColor(rgb: Int): Color {
            val r = (rgb shr 16) and 0xFF
            val g = (rgb shr 8) and 0xFF
            val b = rgb and 0xFF
            return Color(red = r, green = g, blue = b, alpha = 255)
        }

        private fun mixColor(first: Color, second: Color, fraction: Float): Color {
            val t = fraction.coerceIn(0f, 1f)
            return Color(
                red = (first.red + (second.red - first.red) * t).coerceIn(0f, 1f),
                green = (first.green + (second.green - first.green) * t).coerceIn(0f, 1f),
                blue = (first.blue + (second.blue - first.blue) * t).coerceIn(0f, 1f),
                alpha = 1f,
            )
        }

        private fun relativeLuminance(color: Color): Float {
            fun linearize(channel: Float): Float {
                return if (channel <= 0.04045f) {
                    channel / 12.92f
                } else {
                    ((channel + 0.055f) / 1.055f).toDouble().pow(2.4).toFloat()
                }
            }
            return 0.2126f * linearize(color.red) +
                0.7152f * linearize(color.green) +
                0.0722f * linearize(color.blue)
        }
    }
}

/**
 * Puar Handwork 全局视觉色彩系统（1:1 对齐桌面端 `HandworkStyle.swift` 与 `ClipPalette.swift`）。
 */
@Immutable
data class HandworkExtendedColors(
    val isDark: Boolean,
    val accentRgb: Int,
    // 主题品牌色族
    val accent: Color,
    val accentHover: Color,
    val inkAccent: Color,
    val softAccent: Color,
    val onAccent: Color,
    // 画布与表面层次
    val canvas: Color,
    val surface: Color,
    val surfaceElevated: Color,
    val subtleSurface: Color,
    val stroke: Color,
    val strokeStrong: Color,
    // 文本墨色层次
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    // 状态与 ClipPalette 语义色调
    val onlineGreen: Color,
    val danger: Color,
    val dangerInk: Color,
    val dangerSoft: Color,
    val warning: Color,
    val warningInk: Color,
    val warningSoft: Color,
    val info: Color,
    val infoSoft: Color,
    val linkInk: Color,
    val linkTint: Color,
    val imageInk: Color,
    val imageTint: Color,
    val snippetInk: Color,
    val snippetTint: Color,
    val purpleInk: Color,
    val purpleTint: Color,
    val checkerBase: Color,
    val checkerAlternate: Color,
) {
    // 兼容既有字段命名的只读映射属性
    val canvasBackground: Color get() = canvas
    val cardSurface: Color get() = surface
    val cardBorder: Color get() = stroke
    val inkPrimary: Color get() = textPrimary
    val inkSecondary: Color get() = textSecondary
    val pineAccent: Color get() = accent
    val pineSoft: Color get() = softAccent
    val warningAmber: Color get() = warning
    val dangerRed: Color get() = danger
}

/** 构建深浅色模式与指定主题色下的完整 Handwork 色彩表。 */
fun buildHandworkExtendedColors(
    accentRgb: Int = HandworkAccentPreset.DEFAULT_RGB,
    darkTheme: Boolean = false,
): HandworkExtendedColors {
    val roles = ComputedAccentRoles.compute(accentRgb, darkTheme)
    return if (darkTheme) {
        HandworkExtendedColors(
            isDark = true,
            accentRgb = roles.rgb,
            accent = roles.accent,
            accentHover = roles.accentHover,
            inkAccent = roles.inkAccent,
            softAccent = roles.softAccent,
            onAccent = roles.onAccent,
            canvas = Color(0xFF161918),
            surface = Color(0xFF1F2422),
            surfaceElevated = Color(0xFF262C29),
            subtleSurface = Color(0xFF29302D),
            stroke = Color(0xFF333B37),
            strokeStrong = Color(0xFF45504A),
            textPrimary = Color(0xFFEEF2F0),
            textSecondary = Color(0xFF9CA8A2),
            textTertiary = Color(0xFF6E7A74),
            onlineGreen = Color(0xFF31CA96),
            danger = Color(0xFFF0646A),
            dangerInk = Color(0xFFFF9396),
            dangerSoft = Color(0xFF3A2123),
            warning = Color(0xFFEBA447),
            warningInk = Color(0xFFF1B866),
            warningSoft = Color(0xFF382B19),
            info = Color(0xFF7C96FF),
            infoSoft = Color(0xFF222940),
            linkInk = Color(0xFFACBCFF),
            linkTint = Color(0xFF262D42),
            imageInk = Color(0xFFEDBF80),
            imageTint = Color(0xFF3A2E20),
            snippetInk = Color(0xFFA4DCA6),
            snippetTint = Color(0xFF29392A),
            purpleInk = Color(0xFFD0B2FF),
            purpleTint = Color(0xFF2E253D),
            checkerBase = Color(0xFF393939),
            checkerAlternate = Color(0xFF515151),
        )
    } else {
        HandworkExtendedColors(
            isDark = false,
            accentRgb = roles.rgb,
            accent = roles.accent,
            accentHover = roles.accentHover,
            inkAccent = roles.inkAccent,
            softAccent = roles.softAccent,
            onAccent = roles.onAccent,
            canvas = Color(0xFFF4F5F3),
            surface = Color(0xFFFFFFFF),
            surfaceElevated = Color(0xFFFAFBFA),
            subtleSurface = Color(0xFFECEFED),
            stroke = Color(0xFFE1E6E2),
            strokeStrong = Color(0xFFCDD5CF),
            textPrimary = Color(0xFF181C1A),
            textSecondary = Color(0xFF5E6862),
            textTertiary = Color(0xFF8C9690),
            onlineGreen = Color(0xFF0E9F6E),
            danger = Color(0xFFD93D45),
            dangerInk = Color(0xFFB42B34),
            dangerSoft = Color(0xFFFDECEC),
            warning = Color(0xFFC97A18),
            warningInk = Color(0xFF8A5310),
            warningSoft = Color(0xFFFDF3E3),
            info = Color(0xFF4663D9),
            infoSoft = Color(0xFFECEFFE),
            linkInk = Color(0xFF485BA7),
            linkTint = Color(0xFFECEFFE),
            imageInk = Color(0xFF85571B),
            imageTint = Color(0xFFFAF0DE),
            snippetInk = Color(0xFF386A42),
            snippetTint = Color(0xFFEDF5E9),
            purpleInk = Color(0xFF6B46AB),
            purpleTint = Color(0xFFF3EEFC),
            checkerBase = Color(0xFFF8F8F8),
            checkerAlternate = Color(0xFFDADADA),
        )
    }
}

val LocalHandworkColors = staticCompositionLocalOf {
    buildHandworkExtendedColors(
        accentRgb = HandworkAccentPreset.DEFAULT_RGB,
        darkTheme = false,
    )
}

/**
 * Handwork 语义色阶枚举（对齐桌面端 `HandworkTone` 与 `ClipPalette`）。
 */
enum class HandworkTone {
    ACCENT,
    NEUTRAL,
    WARNING,
    DANGER,
    INFO,
    LINK,
    IMAGE,
    SNIPPET,
    PURPLE;

    /** 获取当前主题下的前景墨色。 */
    fun inkColor(hw: HandworkExtendedColors): Color = when (this) {
        ACCENT -> hw.inkAccent
        NEUTRAL -> hw.textSecondary
        WARNING -> hw.warningInk
        DANGER -> hw.dangerInk
        INFO -> hw.info
        LINK -> hw.linkInk
        IMAGE -> hw.imageInk
        SNIPPET -> hw.snippetInk
        PURPLE -> hw.purpleInk
    }

    /** 获取当前主题下的柔和衬底填充色。 */
    fun fillColor(hw: HandworkExtendedColors): Color = when (this) {
        ACCENT -> hw.softAccent
        NEUTRAL -> hw.subtleSurface
        WARNING -> hw.warningSoft
        DANGER -> hw.dangerSoft
        INFO -> hw.infoSoft
        LINK -> hw.linkTint
        IMAGE -> hw.imageTint
        SNIPPET -> hw.snippetTint
        PURPLE -> hw.purpleTint
    }
}

/**
 * 待办 1-3 档优先级自适应配色（对齐桌面端经典红橙蓝视觉层级）。
 */
@Immutable
data class PriorityVisualStyle(
    val badgeFill: Color,
    val badgeInk: Color,
    val rowTint: Color,
    val borderColor: Color,
    val ringColor: Color,
)

@Composable
fun rememberPriorityStyle(priority: TodoPriority): PriorityVisualStyle {
    val hw = LocalHandworkColors.current
    return remember(priority, hw.isDark, hw.accentRgb) {
        priorityVisualStyleFor(priority, hw)
    }
}

/** 非 Composable 场景也可复用的优先级配色计算函数。 */
fun priorityVisualStyleFor(priority: TodoPriority, hw: HandworkExtendedColors): PriorityVisualStyle {
    return when (priority) {
        TodoPriority.HIGH -> if (hw.isDark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF422124),
                badgeInk = Color(0xFFFF989E),
                rowTint = Color(0xFF251E20),
                borderColor = Color(0x55F0646A),
                ringColor = Color(0xFFF0646A),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFFDECEC),
                badgeInk = Color(0xFFC62F38),
                rowTint = Color(0xFFFFFBFB),
                borderColor = Color(0x38D93D45),
                ringColor = Color(0xFFD93D45),
            )
        }
        TodoPriority.MEDIUM -> if (hw.isDark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF3E2C18),
                badgeInk = Color(0xFFF6BE73),
                rowTint = Color(0xFF24221D),
                borderColor = Color(0x4DEBA447),
                ringColor = Color(0xFFEBA447),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFFDF3E3),
                badgeInk = Color(0xFFB4620B),
                rowTint = Color(0xFFFFFDF9),
                borderColor = Color(0x36C97A18),
                ringColor = Color(0xFFC97A18),
            )
        }
        TodoPriority.LOW -> if (hw.isDark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF222B42),
                badgeInk = Color(0xFFA2B9FF),
                rowTint = Color(0xFF1F2429),
                borderColor = Color(0x457C96FF),
                ringColor = Color(0xFF7C96FF),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFECEFFE),
                badgeInk = Color(0xFF3853B8),
                rowTint = Color(0xFFFCFDFF),
                borderColor = Color(0x304663D9),
                ringColor = Color(0xFF4663D9),
            )
        }
        TodoPriority.NONE -> PriorityVisualStyle(
            badgeFill = hw.subtleSurface,
            badgeInk = hw.textSecondary,
            rowTint = hw.surface,
            borderColor = hw.stroke,
            ringColor = hw.strokeStrong,
        )
    }
}

/**
 * Puar Handwork 全局视觉主题容器（支持动态响应 6 套主题色与系统深浅色切换）。
 */
@Composable
fun PuarHandworkTheme(
    accentRgb: Int = HandworkAccentPreset.DEFAULT_RGB,
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val extended = remember(accentRgb, darkTheme) {
        buildHandworkExtendedColors(accentRgb = accentRgb, darkTheme = darkTheme)
    }

    val materialScheme = remember(extended) {
        if (darkTheme) {
            darkColorScheme(
                primary = extended.accent,
                onPrimary = extended.onAccent,
                primaryContainer = extended.softAccent,
                onPrimaryContainer = extended.inkAccent,
                secondary = extended.inkAccent,
                onSecondary = extended.onAccent,
                secondaryContainer = extended.surfaceElevated,
                onSecondaryContainer = extended.textPrimary,
                background = extended.canvas,
                onBackground = extended.textPrimary,
                surface = extended.surface,
                onSurface = extended.textPrimary,
                surfaceVariant = extended.subtleSurface,
                onSurfaceVariant = extended.textSecondary,
                outline = extended.strokeStrong,
                outlineVariant = extended.stroke,
                error = extended.danger,
            )
        } else {
            lightColorScheme(
                primary = extended.accent,
                onPrimary = extended.onAccent,
                primaryContainer = extended.softAccent,
                onPrimaryContainer = extended.inkAccent,
                secondary = extended.inkAccent,
                onSecondary = Color.White,
                secondaryContainer = extended.subtleSurface,
                onSecondaryContainer = extended.textPrimary,
                background = extended.canvas,
                onBackground = extended.textPrimary,
                surface = extended.surface,
                onSurface = extended.textPrimary,
                surfaceVariant = extended.subtleSurface,
                onSurfaceVariant = extended.textSecondary,
                outline = extended.strokeStrong,
                outlineVariant = extended.stroke,
                error = extended.danger,
            )
        }
    }

    CompositionLocalProvider(LocalHandworkColors provides extended) {
        MaterialTheme(
            colorScheme = materialScheme,
            content = content,
        )
    }
}
