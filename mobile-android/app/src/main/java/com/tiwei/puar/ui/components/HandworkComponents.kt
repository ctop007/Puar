package com.tiwei.puar.ui.components

import android.graphics.BitmapFactory
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.ui.theme.ComputedAccentRoles
import com.tiwei.puar.ui.theme.HandworkAccentPreset
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import java.io.File
import kotlin.math.ceil

/**
 * 1. Handwork 高定卡片容器（对齐桌面端 `HandworkCard`）：
 * - 15dp 温润圆角 + 0.8dp 极细边框；
 * - 浅色模式带克制柔和微阴影，深色模式带顶部微高光渐变内描边。
 */
@Composable
fun HandworkCard(
    modifier: Modifier = Modifier,
    elevated: Boolean = false,
    containerColor: Color? = null,
    borderColor: Color? = null,
    cornerRadius: Dp = 15.dp,
    contentPadding: PaddingValues = PaddingValues(16.dp),
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val hw = LocalHandworkColors.current
    val resolvedBg = containerColor ?: if (elevated) hw.surfaceElevated else hw.surface
    val resolvedBorder = borderColor ?: hw.stroke
    val shape = RoundedCornerShape(cornerRadius)
    val shadowElevation = if (hw.isDark) 0.dp else if (elevated) 3.dp else 1.dp

    val baseModifier = modifier
        .shadow(
            elevation = shadowElevation,
            shape = shape,
            ambientColor = Color.Black.copy(alpha = 0.08f),
            spotColor = Color.Black.copy(alpha = 0.10f),
        )
        .clip(shape)
        .background(resolvedBg)
        .border(width = 0.8.dp, color = resolvedBorder, shape = shape)
        .let { mod ->
            if (hw.isDark) {
                mod.border(
                    width = 0.8.dp,
                    brush = Brush.verticalGradient(
                        colors = listOf(Color.White.copy(alpha = 0.06f), Color.Transparent),
                    ),
                    shape = shape,
                )
            } else {
                mod
            }
        }
        .let { mod ->
            if (onClick != null) mod.clickable(role = Role.Button, onClick = onClick) else mod
        }

    Column(
        modifier = baseModifier.padding(contentPadding),
        content = content,
    )
}

/**
 * 2. Handwork 分段控制器选项模型。
 */
@Immutable
data class HandworkSegmentOption<T>(
    val value: T,
    val title: String,
    val count: Int? = null,
    val icon: ImageVector? = null,
)

/**
 * 2. Handwork 分段控制器（1:1 对齐桌面端 `HandworkSegmentedPicker`）：
 * - 外层 `canvas` 圆角槽 + `0.8.dp` 细描边 + `3.dp` 内边距；
 * - 选中项 `softAccent` 填充 + `0.8.dp` 主题色细边 + `inkAccent` 半粗体字 + 右侧圆润数字胶囊 `count`。
 */
@Composable
fun <T> HandworkSegmentedControl(
    options: List<HandworkSegmentOption<T>>,
    selectedValue: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val trackShape = RoundedCornerShape(12.dp)
    val thumbShape = RoundedCornerShape(9.dp)

    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(trackShape)
            .background(hw.canvas)
            .border(0.8.dp, hw.stroke, trackShape)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEach { option ->
            val selected = option.value == selectedValue
            val bgColor by animateColorAsState(
                targetValue = if (selected) hw.softAccent else Color.Transparent,
                animationSpec = tween(durationMillis = 180),
                label = "segment_bg",
            )
            val textColor by animateColorAsState(
                targetValue = if (selected) hw.inkAccent else hw.textSecondary,
                animationSpec = tween(durationMillis = 180),
                label = "segment_ink",
            )

            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(thumbShape)
                    .background(bgColor)
                    .let { mod ->
                        if (selected) {
                            mod.border(0.8.dp, hw.accent.copy(alpha = 0.42f), thumbShape)
                        } else {
                            mod
                        }
                    }
                    .clickable(role = Role.Tab) { onSelect(option.value) }
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (option.icon != null) {
                    Icon(
                        imageVector = option.icon,
                        contentDescription = null,
                        tint = textColor,
                        modifier = Modifier.size(14.dp),
                    )
                    Spacer(Modifier.width(4.dp))
                }
                Text(
                    text = option.title,
                    color = textColor,
                    fontSize = 12.5.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (option.count != null) {
                    Spacer(Modifier.width(5.dp))
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(
                                if (selected) hw.surface.copy(alpha = 0.85f) else hw.subtleSurface,
                            )
                            .padding(horizontal = 5.5.dp, vertical = 1.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = option.count.toString(),
                            color = if (selected) hw.inkAccent else hw.textTertiary,
                            fontSize = 10.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
    }
}

/**
 * 3. Handwork 柔和无浮动缺口搜索框（彻底告别生硬默认黑框输入框）：
 * - 圆角 12dp，聚焦时平滑过渡为 `1.2.dp` 主题色描边，自带放大镜与一键清空 `✕` 按钮。
 */
@Composable
fun HandworkSearchField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    containerColor: Color? = null,
) {
    val hw = LocalHandworkColors.current
    val interactionSource = remember { MutableInteractionSource() }
    val isFocused by interactionSource.collectIsFocusedAsState()
    val shape = RoundedCornerShape(12.dp)

    val borderColor by animateColorAsState(
        targetValue = if (isFocused) hw.accent else hw.stroke,
        animationSpec = tween(160),
        label = "search_border",
    )
    val borderWidth = if (isFocused) 1.2.dp else 0.8.dp
    val bg = containerColor ?: hw.surface

    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(bg)
            .border(borderWidth, borderColor, shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            imageVector = Icons.Outlined.Search,
            contentDescription = null,
            tint = if (isFocused) hw.accent else hw.textTertiary,
            modifier = Modifier.size(18.dp),
        )
        Spacer(Modifier.width(8.dp))
        Box(
            modifier = Modifier.weight(1f),
            contentAlignment = Alignment.CenterStart,
        ) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    color = hw.textTertiary,
                    fontSize = 13.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                interactionSource = interactionSource,
                cursorBrush = SolidColor(hw.accent),
                textStyle = TextStyle(
                    color = hw.textPrimary,
                    fontSize = 13.5.sp,
                ),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (value.isNotEmpty()) {
            Spacer(Modifier.width(6.dp))
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .background(hw.subtleSurface)
                    .clickable(role = Role.Button) { onValueChange("") },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.Close,
                    contentDescription = "清空搜索",
                    tint = hw.textSecondary,
                    modifier = Modifier.size(12.dp),
                )
            }
        }
    }
}

/**
 * 3. Handwork 柔和无浮动缺口通用输入框（替代全站所有生硬默认带框输入框）。
 */
@Composable
fun HandworkSoftInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    singleLine: Boolean = true,
    minHeight: Dp = 42.dp,
    fontSize: TextUnit = 14.sp,
    fontWeight: FontWeight = FontWeight.Normal,
    fontFamily: FontFamily? = null,
    containerColor: Color? = null,
    borderless: Boolean = false,
    leadingContent: (@Composable () -> Unit)? = null,
    trailingContent: (@Composable () -> Unit)? = null,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    focusRequester: FocusRequester? = null,
) {
    val hw = LocalHandworkColors.current
    val interactionSource = remember { MutableInteractionSource() }
    val isFocused by interactionSource.collectIsFocusedAsState()
    val shape = RoundedCornerShape(12.dp)

    val borderColor by animateColorAsState(
        targetValue = if (isFocused) hw.accent else hw.stroke,
        animationSpec = tween(160),
        label = "soft_input_border",
    )
    val borderWidth = if (isFocused) 1.2.dp else 0.8.dp
    val bg = containerColor ?: if (borderless) Color.Transparent else hw.surface

    Row(
        modifier = modifier
            .fillMaxWidth()
            .let { mod ->
                if (borderless) {
                    mod
                } else {
                    mod.clip(shape)
                        .background(bg)
                        .border(borderWidth, borderColor, shape)
                        .padding(horizontal = 12.dp, vertical = 9.dp)
                }
            },
        verticalAlignment = if (singleLine) Alignment.CenterVertically else Alignment.Top,
    ) {
        if (leadingContent != null) {
            leadingContent()
            Spacer(Modifier.width(8.dp))
        }
        Box(
            modifier = Modifier
                .weight(1f)
                .let { if (minHeight > 0.dp && !borderless) it.defaultMinSize(minHeight = minHeight - 18.dp) else it },
            contentAlignment = if (singleLine) Alignment.CenterStart else Alignment.TopStart,
        ) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    color = hw.textTertiary,
                    fontSize = fontSize,
                    fontWeight = fontWeight,
                    lineHeight = (fontSize.value * 1.45f).sp,
                    maxLines = if (singleLine) 1 else Int.MAX_VALUE,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = singleLine,
                interactionSource = interactionSource,
                cursorBrush = SolidColor(hw.accent),
                keyboardOptions = keyboardOptions,
                keyboardActions = keyboardActions,
                visualTransformation = visualTransformation,
                textStyle = TextStyle(
                    color = hw.textPrimary,
                    fontSize = fontSize,
                    fontWeight = fontWeight,
                    fontFamily = fontFamily,
                    lineHeight = (fontSize.value * 1.48f).sp,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .let { if (focusRequester != null) it.focusRequester(focusRequester) else it },
            )
        }
        if (trailingContent != null) {
            Spacer(Modifier.width(8.dp))
            trailingContent()
        }
    }
}

/**
 * 4. Handwork 精致筛选胶囊（彻底抛弃带丑陋打勾图标的默认筛选控件）：
 * - 支持可选前置彩色圆点或微图标 + 标签名 + 可选数字计数。
 */
@Composable
fun HandworkFilterPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    dotColor: Color? = null,
    icon: ImageVector? = null,
    count: Int? = null,
    selectedFill: Color? = null,
    selectedInk: Color? = null,
) {
    val hw = LocalHandworkColors.current
    val shape = CircleShape
    val activeFill = selectedFill ?: hw.softAccent
    val activeInk = selectedInk ?: hw.inkAccent

    val bg by animateColorAsState(
        targetValue = if (selected) activeFill else hw.surface,
        animationSpec = tween(160),
        label = "pill_bg",
    )
    val ink by animateColorAsState(
        targetValue = if (selected) activeInk else hw.textSecondary,
        animationSpec = tween(160),
        label = "pill_ink",
    )
    val strokeColor by animateColorAsState(
        targetValue = if (selected) activeInk.copy(alpha = 0.36f) else hw.stroke,
        animationSpec = tween(160),
        label = "pill_stroke",
    )

    Row(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .border(0.8.dp, strokeColor, shape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (dotColor != null) {
            Box(
                modifier = Modifier
                    .size(6.5.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        } else if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = ink,
                modifier = Modifier.size(13.5.dp),
            )
        }
        Text(
            text = label,
            color = ink,
            fontSize = 12.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
        if (count != null) {
            Text(
                text = count.toString(),
                color = if (selected) activeInk.copy(alpha = 0.85f) else hw.textTertiary,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }
    }
}

/**
 * 5. Handwork 柔和色块衬底图标底座（38~44dp 圆角底座，赋予所有功能卡片高级精致感）。
 */
@Composable
fun HandworkIconBadge(
    icon: ImageVector,
    modifier: Modifier = Modifier,
    tone: HandworkTone = HandworkTone.ACCENT,
    size: Dp = 40.dp,
    cornerRadius: Dp = 12.dp,
    iconSize: Dp = 20.dp,
) {
    val hw = LocalHandworkColors.current
    val fill = tone.fillColor(hw)
    val ink = tone.inkColor(hw)
    val shape = RoundedCornerShape(cornerRadius)

    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(fill)
            .border(0.8.dp, ink.copy(alpha = 0.16f), shape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = ink,
            modifier = Modifier.size(iconSize),
        )
    }
}

/**
 * 6. Handwork 微型语义徽章胶囊（对齐桌面端 `HandworkBadge`）。
 */
@Composable
fun HandworkBadge(
    text: String,
    modifier: Modifier = Modifier,
    tone: HandworkTone = HandworkTone.ACCENT,
    icon: ImageVector? = null,
    showDot: Boolean = false,
) {
    val hw = LocalHandworkColors.current
    val ink = tone.inkColor(hw)
    val fill = tone.fillColor(hw)

    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(fill)
            .padding(horizontal = 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = ink,
                modifier = Modifier.size(11.dp),
            )
        } else if (showDot) {
            Box(
                modifier = Modifier
                    .size(5.dp)
                    .clip(CircleShape)
                    .background(ink),
            )
        }
        Text(
            text = text,
            color = ink,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
    }
}

/**
 * 6. Handwork 分区标题栏（对齐桌面端 `HandworkSectionHeader`）。
 */
@Composable
fun HandworkSectionHeader(
    title: String,
    modifier: Modifier = Modifier,
    count: Int? = null,
    subtitle: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    val hw = LocalHandworkColors.current
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Text(
                    text = title,
                    color = hw.textPrimary,
                    fontSize = 16.5.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (count != null) {
                    HandworkBadge(text = count.toString(), tone = HandworkTone.NEUTRAL)
                }
            }
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(
                    text = subtitle,
                    color = hw.textSecondary,
                    fontSize = 12.sp,
                )
            }
        }
        if (trailing != null) {
            Spacer(Modifier.width(8.dp))
            trailing()
        }
    }
}

/**
 * 7. Handwork 径向光晕双圆环精致空状态组件（1:1 对齐桌面端 `HandworkEmptyState`）：
 * 彻底消灭大片干瘪空白！
 */
@Composable
fun HandworkEmptyState(
    icon: ImageVector,
    title: String,
    detail: String? = null,
    modifier: Modifier = Modifier,
    actionTitle: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val hw = LocalHandworkColors.current
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.size(72.dp),
            contentAlignment = Alignment.Center,
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(hw.softAccent, hw.softAccent.copy(alpha = 0f)),
                        center = Offset(size.width / 2f, size.height / 2f),
                        radius = size.minDimension / 2f,
                    ),
                )
            }
            Box(
                modifier = Modifier
                    .size(54.dp)
                    .clip(CircleShape)
                    .background(hw.softAccent.copy(alpha = 0.65f))
                    .border(1.dp, hw.accent.copy(alpha = 0.24f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = hw.inkAccent,
                    modifier = Modifier.size(24.dp),
                )
            }
        }

        Text(
            text = title,
            color = hw.textPrimary,
            fontSize = 15.5.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )

        if (!detail.isNullOrBlank()) {
            Text(
                text = detail,
                color = hw.textSecondary,
                fontSize = 12.5.sp,
                lineHeight = 18.5.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 300.dp),
            )
        }

        if (!actionTitle.isNullOrBlank() && onAction != null) {
            Spacer(Modifier.height(4.dp))
            HandworkPrimaryButton(
                text = actionTitle,
                onClick = onAction,
            )
        }
    }
}

/**
 * Handwork 状态提示横幅（对齐桌面端 `HandworkStatusBanner`）。
 */
@Composable
fun HandworkStatusBanner(
    message: String,
    modifier: Modifier = Modifier,
    tone: HandworkTone = HandworkTone.INFO,
    icon: ImageVector? = null,
    actionTitle: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(11.dp)
    val ink = tone.inkColor(hw)
    val fill = tone.fillColor(hw)

    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(fill)
            .border(0.8.dp, ink.copy(alpha = 0.22f), shape)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = ink,
                modifier = Modifier.size(17.dp),
            )
        }
        Text(
            text = message,
            color = hw.textPrimary,
            fontSize = 12.5.sp,
            lineHeight = 17.5.sp,
            modifier = Modifier.weight(1f),
        )
        if (!actionTitle.isNullOrBlank() && onAction != null) {
            HandworkSecondaryButton(
                text = actionTitle,
                onClick = onAction,
                compact = true,
            )
        }
    }
}

/**
 * Handwork 主行动按钮（对齐桌面端 `HandworkPrimaryButtonStyle`）。
 */
@Composable
fun HandworkPrimaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    enabled: Boolean = true,
    loading: Boolean = false,
    compact: Boolean = false,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(if (compact) 9.dp else 11.dp)
    val bg = if (enabled) hw.accent else hw.subtleSurface
    val ink = if (enabled) hw.onAccent else hw.textTertiary

    Row(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .let { mod ->
                if (!enabled) mod.border(0.8.dp, hw.stroke, shape) else mod
            }
            .clickable(enabled = enabled && !loading, role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 11.dp else 16.dp,
                vertical = if (compact) 6.5.dp else 10.5.dp,
            ),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (loading) {
            CircularProgressIndicator(
                modifier = Modifier.size(15.dp),
                strokeWidth = 2.dp,
                color = ink,
            )
            Spacer(Modifier.width(7.dp))
        } else if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = ink,
                modifier = Modifier.size(if (compact) 14.dp else 17.dp),
            )
            Spacer(Modifier.width(6.dp))
        }
        Text(
            text = text,
            color = ink,
            fontSize = if (compact) 12.sp else 13.5.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/**
 * Handwork 次要线框温润按钮（对齐桌面端 `HandworkSecondaryButtonStyle`）。
 */
@Composable
fun HandworkSecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    enabled: Boolean = true,
    loading: Boolean = false,
    compact: Boolean = false,
    tintAccent: Boolean = false,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(if (compact) 9.dp else 11.dp)
    val bg = if (tintAccent) hw.softAccent else hw.surfaceElevated
    val ink = when {
        !enabled -> hw.textTertiary
        tintAccent -> hw.inkAccent
        else -> hw.textPrimary
    }
    val border = if (tintAccent) hw.accent.copy(alpha = 0.35f) else hw.stroke

    Row(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .border(0.8.dp, border, shape)
            .clickable(enabled = enabled && !loading, role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 10.dp else 14.dp,
                vertical = if (compact) 6.dp else 9.5.dp,
            ),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (loading) {
            CircularProgressIndicator(
                modifier = Modifier.size(14.dp),
                strokeWidth = 1.8.dp,
                color = hw.accent,
            )
            Spacer(Modifier.width(6.dp))
        } else if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = if (enabled) hw.inkAccent else hw.textTertiary,
                modifier = Modifier.size(if (compact) 14.dp else 16.dp),
            )
            Spacer(Modifier.width(5.dp))
        }
        Text(
            text = text,
            color = ink,
            fontSize = if (compact) 12.sp else 13.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/**
 * Handwork 危险操作按钮（对齐桌面端 `HandworkDestructiveButtonStyle`）。
 */
@Composable
fun HandworkDestructiveButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    compact: Boolean = false,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(if (compact) 9.dp else 11.dp)

    Row(
        modifier = modifier
            .clip(shape)
            .background(hw.dangerSoft)
            .border(0.8.dp, hw.danger.copy(alpha = 0.28f), shape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 10.dp else 14.dp,
                vertical = if (compact) 6.dp else 9.5.dp,
            ),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = hw.dangerInk,
                modifier = Modifier.size(if (compact) 14.dp else 16.dp),
            )
            Spacer(Modifier.width(5.dp))
        }
        Text(
            text = text,
            color = hw.dangerInk,
            fontSize = if (compact) 12.sp else 13.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/**
 * Handwork 幽灵圆角图标按钮（对齐桌面端 `HandworkGhostIconButtonStyle`）。
 */
@Composable
fun HandworkGhostIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    active: Boolean = false,
    size: Dp = 34.dp,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(9.dp)
    val bg = if (active) hw.softAccent else Color.Transparent
    val resolvedTint = tint ?: if (active) hw.inkAccent else hw.textSecondary

    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(bg)
            .let { if (active) it.border(0.8.dp, hw.accent.copy(alpha = 0.3f), shape) else it }
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = resolvedTint,
            modifier = Modifier.size(18.dp),
        )
    }
}

/**
 * Handwork 品牌圆润胶囊开关（1:1 对齐桌面端 `HandworkSwitchToggleStyle`）。
 */
@Composable
fun HandworkSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val hw = LocalHandworkColors.current
    val trackColor by animateColorAsState(
        targetValue = if (checked) hw.accent else hw.strokeStrong.copy(alpha = 0.72f),
        animationSpec = tween(180),
        label = "switch_track",
    )
    val thumbOffset by animateDpAsState(
        targetValue = if (checked) 18.dp else 2.dp,
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
        label = "switch_thumb",
    )

    Box(
        modifier = modifier
            .width(40.dp)
            .height(23.dp)
            .clip(CircleShape)
            .background(trackColor)
            .border(
                0.8.dp,
                if (checked) hw.accentHover.copy(alpha = 0.35f) else hw.strokeStrong,
                CircleShape,
            )
            .clickable(enabled = enabled, role = Role.Switch) { onCheckedChange(!checked) },
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(
            modifier = Modifier
                .offset(x = thumbOffset)
                .size(19.dp)
                .shadow(1.5.dp, CircleShape)
                .clip(CircleShape)
                .background(Color.White),
        )
    }
}

/**
 * Handwork 6 套桌面端同款主题色选择器（对齐桌面端 `AccentChooser`）。
 */
@Composable
fun HandworkAccentChooser(
    selectedRgb: Int,
    onSelectRgb: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val currentPreset = HandworkAccentPreset.fromRgb(selectedRgb)

    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column {
            Text(
                text = "界面主题色调",
                color = hw.textPrimary,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = "当前：${currentPreset.displayName}",
                color = hw.textSecondary,
                fontSize = 11.5.sp,
            )
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkAccentPreset.entries.forEach { preset ->
                val isSelected = preset.rgb == currentPreset.rgb
                val dotColor = ComputedAccentRoles.rgbToColor(preset.rgb)

                Box(
                    modifier = Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .border(
                            width = if (isSelected) 1.5.dp else 0.dp,
                            color = if (isSelected) dotColor else Color.Transparent,
                            shape = CircleShape,
                        )
                        .clickable(role = Role.RadioButton) { onSelectRgb(preset.rgb) }
                        .padding(3.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .clip(CircleShape)
                            .background(dotColor),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (isSelected) {
                            Icon(
                                imageVector = Icons.Outlined.Check,
                                contentDescription = preset.displayName,
                                tint = Color.White,
                                modifier = Modifier.size(13.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * 7. Handwork 顶部品牌栏与呼吸脉冲连接胶囊舱。
 */
@Composable
fun HandworkTopBar(
    moduleTitle: String,
    connectionState: PuarConnectionState,
    onConnectionClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val infiniteTransition = rememberInfiniteTransition(label = "conn_pulse")
    val pulseAlpha by infiniteTransition.animateFloat(
        initialValue = 0.25f,
        targetValue = 0.75f,
        animationSpec = infiniteRepeatable(
            animation = tween(1400, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "pulse_alpha",
    )

    val isOnline = connectionState is PuarConnectionState.Connected
    val isHandshaking = connectionState is PuarConnectionState.Verifying

    val (rawDotColor, statusText, actionLabel) = when (connectionState) {
        is PuarConnectionState.Connected ->
            Triple(hw.onlineGreen, connectionState.computer.deviceName, "已互通")
        is PuarConnectionState.Verifying ->
            Triple(hw.warning, connectionState.paired.deviceName, "握手中")
        is PuarConnectionState.Searching ->
            Triple(hw.warning, connectionState.paired.deviceName, "同网待命")
        is PuarConnectionState.AuthRevoked ->
            Triple(hw.danger, "信任已变更", "去重绑")
        is PuarConnectionState.Paused ->
            Triple(hw.textTertiary, "连接已暂停", "恢复")
        PuarConnectionState.Unpaired ->
            Triple(hw.textTertiary, "未连接 Mac", "扫码绑定")
    }

    val dotColor by animateColorAsState(
        targetValue = rawDotColor,
        animationSpec = tween(durationMillis = 220),
        label = "top_bar_dot_color",
    )
    val capsuleBorderColor by animateColorAsState(
        targetValue = if (isOnline) hw.accent.copy(alpha = 0.35f) else hw.stroke,
        animationSpec = tween(durationMillis = 220),
        label = "top_bar_capsule_border",
    )
    val badgeBgColor by animateColorAsState(
        targetValue = if (isOnline) hw.softAccent else hw.subtleSurface,
        animationSpec = tween(durationMillis = 220),
        label = "top_bar_badge_bg",
    )
    val badgeInkColor by animateColorAsState(
        targetValue = if (isOnline) hw.inkAccent else hw.textSecondary,
        animationSpec = tween(durationMillis = 220),
        label = "top_bar_badge_ink",
    )

    Row(
        modifier = modifier
            .fillMaxWidth()
            .background(hw.canvas)
            .statusBarsPadding()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        // 左侧立体渐变 Puar 品牌徽标 + 当前模块名
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(33.dp)
                    .shadow(if (hw.isDark) 0.dp else 2.dp, RoundedCornerShape(10.dp))
                    .clip(RoundedCornerShape(10.dp))
                    .background(
                        Brush.linearGradient(
                            colors = listOf(hw.accent, hw.accentHover),
                        ),
                    )
                    .border(0.8.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(10.dp)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = "P",
                    color = Color.White,
                    fontSize = 16.5.sp,
                    fontWeight = FontWeight.ExtraBold,
                )
            }

            Column {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = "Puar",
                        color = hw.textPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = "·",
                        color = hw.textTertiary,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = moduleTitle,
                        color = hw.inkAccent,
                        fontSize = 15.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }

        // 右侧带柔滑色彩过渡与呼吸绿点的稳定连接胶囊舱
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(hw.surface)
                .border(
                    width = 0.8.dp,
                    color = capsuleBorderColor,
                    shape = CircleShape,
                )
                .clickable(role = Role.Button, onClick = onConnectionClick)
                .padding(horizontal = 11.dp, vertical = 6.5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box(
                modifier = Modifier.size(12.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(12.dp)
                        .clip(CircleShape)
                        .background(
                            dotColor.copy(
                                alpha = if (isOnline || isHandshaking) pulseAlpha * 0.40f else 0f,
                            ),
                        ),
                )
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
            }
            Text(
                text = statusText,
                color = hw.textPrimary,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 116.dp),
            )
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(badgeBgColor)
                    .padding(horizontal = 6.5.dp, vertical = 1.5.dp),
            ) {
                Text(
                    text = actionLabel,
                    color = badgeInkColor,
                    fontSize = 10.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * 7. Handwork 底部导航栏单项规格（支持待收文件数与待办数微角标）。
 */
@Immutable
data class HandworkDockTabSpec(
    val title: String,
    val icon: ImageVector,
    val selectedIcon: ImageVector = icon,
    val badgeCount: Int = 0,
)

/**
 * 7. Handwork 清爽高质感底部导航坞（替代生硬默认 `NavigationBar`）。
 */
@Composable
fun HandworkBottomDock(
    tabs: List<HandworkDockTabSpec>,
    selectedIndex: Int,
    onSelectTab: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(hw.surface),
    ) {
        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 10.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.SpaceAround,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            tabs.forEachIndexed { index, spec ->
                val selected = index == selectedIndex
                val pillBg by animateColorAsState(
                    targetValue = if (selected) hw.softAccent else Color.Transparent,
                    animationSpec = tween(180),
                    label = "dock_pill",
                )
                val contentColor by animateColorAsState(
                    targetValue = if (selected) hw.inkAccent else hw.textSecondary,
                    animationSpec = tween(180),
                    label = "dock_ink",
                )

                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(12.dp))
                        .clickable(role = Role.Tab) { onSelectTab(index) }
                        .padding(vertical = 3.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(pillBg)
                            .padding(horizontal = 16.dp, vertical = 4.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (selected) spec.selectedIcon else spec.icon,
                            contentDescription = spec.title,
                            tint = contentColor,
                            modifier = Modifier.size(21.dp),
                        )
                        if (spec.badgeCount > 0) {
                            Box(
                                modifier = Modifier
                                    .align(Alignment.TopEnd)
                                    .offset(x = 8.dp, y = (-3).dp)
                                    .clip(CircleShape)
                                    .background(hw.accent)
                                    .padding(horizontal = 4.5.dp, vertical = 0.5.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = if (spec.badgeCount > 99) "99+" else spec.badgeCount.toString(),
                                    color = hw.onAccent,
                                    fontSize = 9.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    lineHeight = 11.sp,
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = spec.title,
                        color = contentColor,
                        fontSize = 11.5.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * 剪贴板颜色色卡专用的棋盘格透明底预览容器（1:1 对齐桌面端 `ClipboardTransparencyGrid`）。
 */
@Composable
fun HandworkCheckerboardSwatch(
    color: Color,
    hasTransparency: Boolean,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 10.dp,
    checkCellSize: Dp = 6.dp,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(cornerRadius)

    Box(
        modifier = modifier
            .clip(shape)
            .border(0.8.dp, hw.textPrimary.copy(alpha = 0.18f), shape),
    ) {
        if (hasTransparency) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                drawRect(color = hw.checkerBase)
                val cellPx = checkCellSize.toPx().coerceAtLeast(4f)
                val rows = ceil(size.height / cellPx).toInt()
                val cols = ceil(size.width / cellPx).toInt()
                for (r in 0 until rows) {
                    var c = r % 2
                    while (c < cols) {
                        drawRect(
                            color = hw.checkerAlternate,
                            topLeft = Offset(c * cellPx, r * cellPx),
                            size = Size(cellPx, cellPx),
                        )
                        c += 2
                    }
                }
            }
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(color),
        )
    }
}

/**
 * 全应用通用的原图双指缩放高清全屏灯箱查看器（供快传、笔记图床与剪贴板图片共用）。
 */
@Composable
fun HandworkFullscreenImageViewer(
    imageFile: File,
    title: String? = null,
    onShare: (() -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    val bitmap = remember(imageFile.absolutePath) {
        runCatching { BitmapFactory.decodeFile(imageFile.absolutePath) }.getOrNull()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xF20D100F))
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(1f, 5f)
                        if (scale > 1.01f) {
                            offsetX += pan.x
                            offsetY += pan.y
                        } else {
                            offsetX = 0f
                            offsetY = 0f
                        }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            if (bitmap != null) {
                Image(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = title ?: "高清原图预览",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer(
                            scaleX = scale,
                            scaleY = scale,
                            translationX = offsetX,
                            translationY = offsetY,
                        ),
                )
            } else {
                Text(
                    text = "无法加载本地原图文件",
                    color = Color.White.copy(alpha = 0.78f),
                    fontSize = 14.sp,
                )
            }

            // 顶部悬浮毛玻璃操作条
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = title?.takeIf { it.isNotBlank() } ?: imageFile.name,
                    color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .weight(1f)
                        .padding(end = 12.dp),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (onShare != null) {
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.16f))
                                .clickable(role = Role.Button, onClick = onShare)
                                .padding(horizontal = 12.dp, vertical = 7.dp),
                        ) {
                            Text("分享", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.18f))
                            .clickable(role = Role.Button, onClick = onDismiss)
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    ) {
                        Text("关闭", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}
