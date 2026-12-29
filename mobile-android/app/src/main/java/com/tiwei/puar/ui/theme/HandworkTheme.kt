package com.tiwei.puar.ui.theme

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.tiwei.puar.protocol.TodoPriority

/**
 * Puar Handwork 松青手作品牌扩展语义色彩。
 */
@Immutable
data class HandworkExtendedColors(
    val canvasBackground: Color,
    val cardSurface: Color,
    val cardBorder: Color,
    val subtleSurface: Color,
    val inkPrimary: Color,
    val inkSecondary: Color,
    val pineAccent: Color,
    val pineSoft: Color,
    val onlineGreen: Color,
    val warningAmber: Color,
    val dangerRed: Color,
)

val LocalHandworkColors = staticCompositionLocalOf {
    HandworkExtendedColors(
        canvasBackground = Color(0xFFF4F5F3),
        cardSurface = Color(0xFFFFFFFF),
        cardBorder = Color(0xFFE1E6E2),
        subtleSurface = Color(0xFFEBEEEC),
        inkPrimary = Color(0xFF181C1A),
        inkSecondary = Color(0xFF5C6761),
        pineAccent = Color(0xFF2E7D5B),
        pineSoft = Color(0xFFE4F1EB),
        onlineGreen = Color(0xFF2E7D5B),
        warningAmber = Color(0xFFD97A18),
        dangerRed = Color(0xFFD93D45),
    )
}

private val LightColorScheme = lightColorScheme(
    primary = Color(0xFF2E7D5B),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE2F1EA),
    onPrimaryContainer = Color(0xFF103826),
    secondary = Color(0xFF4B6357),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFDDE6E0),
    onSecondaryContainer = Color(0xFF1A2821),
    background = Color(0xFFF4F5F3),
    onBackground = Color(0xFF181C1A),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF181C1A),
    surfaceVariant = Color(0xFFEBEEEC),
    onSurfaceVariant = Color(0xFF56615B),
    outline = Color(0xFFCDD5CF),
    error = Color(0xFFD93D45),
)

private val DarkColorScheme = darkColorScheme(
    primary = Color(0xFF4CAF82),
    onPrimary = Color(0xFF0C1D15),
    primaryContainer = Color(0xFF1D3B2D),
    onPrimaryContainer = Color(0xFFC5EED9),
    secondary = Color(0xFF9DB5A8),
    onSecondary = Color(0xFF15241C),
    secondaryContainer = Color(0xFF2A342F),
    onSecondaryContainer = Color(0xFFD7E5DD),
    background = Color(0xFF161918),
    onBackground = Color(0xFFEEF2F0),
    surface = Color(0xFF1F2422),
    onSurface = Color(0xFFEEF2F0),
    surfaceVariant = Color(0xFF29302D),
    onSurfaceVariant = Color(0xFFA2AEA7),
    outline = Color(0xFF3E4843),
    error = Color(0xFFF06A71),
)

/**
 * 待办 1-3 档优先级自适应配色（对齐桌面端 `TodoPriorityTheme` 经典红橙蓝梯度）。
 */
data class PriorityVisualStyle(
    val badgeFill: Color,
    val badgeInk: Color,
    val rowTint: Color,
    val borderColor: Color,
)

@Composable
fun rememberPriorityStyle(priority: TodoPriority): PriorityVisualStyle {
    val dark = isSystemInDarkTheme()
    return when (priority) {
        TodoPriority.HIGH -> if (dark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF4A2024),
                badgeInk = Color(0xFFFF9AA0),
                rowTint = Color(0x2EF06A71),
                borderColor = Color(0x66F06A71),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFFCE9EA),
                badgeInk = Color(0xFFC62F38),
                rowTint = Color(0x18D93D45),
                borderColor = Color(0x4DD93D45),
            )
        }
        TodoPriority.MEDIUM -> if (dark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF473017),
                badgeInk = Color(0xFFFFC078),
                rowTint = Color(0x26F0983E),
                borderColor = Color(0x59F0983E),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFFEF1E1),
                badgeInk = Color(0xFFB8610A),
                rowTint = Color(0x14D97A18),
                borderColor = Color(0x45D97A18),
            )
        }
        TodoPriority.LOW -> if (dark) {
            PriorityVisualStyle(
                badgeFill = Color(0xFF1C3352),
                badgeInk = Color(0xFF9AC2FF),
                rowTint = Color(0x1F5B9BFF),
                borderColor = Color(0x4D5B9BFF),
            )
        } else {
            PriorityVisualStyle(
                badgeFill = Color(0xFFE8F1FD),
                badgeInk = Color(0xFF1E5EBA),
                rowTint = Color(0x102B74D9),
                borderColor = Color(0x3D2B74D9),
            )
        }
        TodoPriority.NONE -> {
            val hw = LocalHandworkColors.current
            PriorityVisualStyle(
                badgeFill = hw.subtleSurface,
                badgeInk = hw.inkSecondary,
                rowTint = hw.cardSurface,
                borderColor = hw.cardBorder,
            )
        }
    }
}

/**
 * Puar Handwork 全局视觉主题容器。
 */
@Composable
fun PuarHandworkTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val extended = if (darkTheme) {
        HandworkExtendedColors(
            canvasBackground = Color(0xFF161918),
            cardSurface = Color(0xFF1F2422),
            cardBorder = Color(0xFF333B37),
            subtleSurface = Color(0xFF282F2C),
            inkPrimary = Color(0xFFEEF2F0),
            inkSecondary = Color(0xFF9CA8A1),
            pineAccent = Color(0xFF4CAF82),
            pineSoft = Color(0xFF1D382B),
            onlineGreen = Color(0xFF56C290),
            warningAmber = Color(0xFFF09B42),
            dangerRed = Color(0xFFF06A71),
        )
    } else {
        HandworkExtendedColors(
            canvasBackground = Color(0xFFF4F5F3),
            cardSurface = Color(0xFFFFFFFF),
            cardBorder = Color(0xFFE1E6E2),
            subtleSurface = Color(0xFFEBEEEC),
            inkPrimary = Color(0xFF181C1A),
            inkSecondary = Color(0xFF5C6761),
            pineAccent = Color(0xFF2E7D5B),
            pineSoft = Color(0xFFE3F1EA),
            onlineGreen = Color(0xFF2E7D5B),
            warningAmber = Color(0xFFD97A18),
            dangerRed = Color(0xFFD93D45),
        )
    }

    CompositionLocalProvider(LocalHandworkColors provides extended) {
        MaterialTheme(
            colorScheme = if (darkTheme) DarkColorScheme else LightColorScheme,
            content = content,
        )
    }
}

/**
 * Handwork 风格 16dp 圆角细描边温润卡片。
 */
@Composable
fun HandworkCard(
    modifier: Modifier = Modifier,
    containerColor: Color = LocalHandworkColors.current.cardSurface,
    borderColor: Color = LocalHandworkColors.current.cardBorder,
    contentPadding: Dp = 16.dp,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    if (onClick != null) {
        Card(
            onClick = onClick,
            modifier = modifier,
            shape = shape,
            colors = CardDefaults.cardColors(containerColor = containerColor),
            border = BorderStroke(1.dp, borderColor),
            elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        ) {
            Column(modifier = Modifier.padding(contentPadding), content = content)
        }
    } else {
        Card(
            modifier = modifier,
            shape = shape,
            colors = CardDefaults.cardColors(containerColor = containerColor),
            border = BorderStroke(1.dp, borderColor),
            elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        ) {
            Column(modifier = Modifier.padding(contentPadding), content = content)
        }
    }
}

/** 精致圆角状态胶囊标签。 */
@Composable
fun HandworkPillBadge(
    text: String,
    backgroundColor: Color = LocalHandworkColors.current.pineSoft,
    contentColor: Color = LocalHandworkColors.current.pineAccent,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(backgroundColor)
            .padding(horizontal = 8.dp, vertical = 3.dp),
    ) {
        Text(
            text = text,
            color = contentColor,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
        )
    }
}
