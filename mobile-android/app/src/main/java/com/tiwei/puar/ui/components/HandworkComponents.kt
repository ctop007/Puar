package com.tiwei.puar.ui.components

import android.graphics.BitmapFactory
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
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
import androidx.compose.foundation.layout.RowScope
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
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.SwapHoriz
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
 * 1. 澎湃纸感无框浮卡容器：
 * - 统一 20dp 连续大圆角；
 * - 浅色模式默认彻底去除生硬灰边框，采用极轻柔和漫反射投影依靠纯白与暖纸画布自然浮出；
 * - 深色模式采用极轻内微光描边营造深邃层次。
 */
@Composable
fun HandworkCard(
    modifier: Modifier = Modifier,
    elevated: Boolean = false,
    containerColor: Color? = null,
    borderColor: Color? = null,
    cornerRadius: Dp = 20.dp,
    contentPadding: PaddingValues = PaddingValues(16.dp),
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val hw = LocalHandworkColors.current
    val resolvedBg = containerColor ?: if (elevated) hw.surfaceElevated else hw.surface
    val shape = RoundedCornerShape(cornerRadius)
    val shadowElevation = if (hw.isDark) 0.dp else if (elevated) 3.dp else 1.5.dp

    val baseModifier = modifier
        .shadow(
            elevation = shadowElevation,
            shape = shape,
            ambientColor = Color.Black.copy(alpha = 0.04f),
            spotColor = Color.Black.copy(alpha = 0.04f),
        )
        .clip(shape)
        .background(resolvedBg)
        .let { mod ->
            when {
                borderColor != null -> mod.border(width = 0.8.dp, color = borderColor, shape = shape)
                hw.isDark -> mod.border(
                    width = 0.8.dp,
                    color = Color.White.copy(alpha = 0.05f),
                    shape = shape,
                )
                else -> mod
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
 * 2. 澎湃分段控制器选项模型。
 */
@Immutable
data class HandworkSegmentOption<T>(
    val value: T,
    val title: String,
    val count: Int? = null,
    val icon: ImageVector? = null,
)

/**
 * 2. 澎湃全圆角无边框浮选胶囊分段控制器：
 * - 外层柔和暖灰/深炭全圆角轨道（零边框），内边距 3.5dp；
 * - 选中态为纯白/深灰全圆角浮块带极轻柔和阴影 + 主题色半粗体文字；
 * - 计数轻巧紧跟标题（如「待办 17」），无笨重灰圈包裹。
 */
@Composable
fun <T> HandworkSegmentedControl(
    options: List<HandworkSegmentOption<T>>,
    selectedValue: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val trackColor = if (hw.isDark) Color(0xFF262729) else Color(0xFFEAEAEA)
    val thumbSelectedColor = if (hw.isDark) Color(0xFF34363A) else Color(0xFFFFFFFF)

    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(CircleShape)
            .background(trackColor)
            .padding(3.5.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEach { option ->
            val selected = option.value == selectedValue
            val bgColor by animateColorAsState(
                targetValue = if (selected) thumbSelectedColor else Color.Transparent,
                animationSpec = tween(durationMillis = 180),
                label = "分段浮块背景过渡",
            )
            val textColor by animateColorAsState(
                targetValue = if (selected) hw.inkAccent else hw.textSecondary,
                animationSpec = tween(durationMillis = 180),
                label = "分段文字色过渡",
            )
            val countColor by animateColorAsState(
                targetValue = if (selected) hw.accent.copy(alpha = 0.85f) else hw.textTertiary,
                animationSpec = tween(durationMillis = 180),
                label = "分段计数色过渡",
            )

            Row(
                modifier = Modifier
                    .weight(1f)
                    .let { mod ->
                        if (selected && !hw.isDark) {
                            mod.shadow(
                                elevation = 2.dp,
                                shape = CircleShape,
                                ambientColor = Color.Black.copy(alpha = 0.06f),
                                spotColor = Color.Black.copy(alpha = 0.07f),
                            )
                        } else {
                            mod
                        }
                    }
                    .clip(CircleShape)
                    .background(bgColor)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        role = Role.Tab,
                    ) { onSelect(option.value) }
                    .padding(horizontal = 8.dp, vertical = 8.5.dp),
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
                    fontSize = 13.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (option.count != null) {
                    Spacer(Modifier.width(4.dp))
                    Text(
                        text = option.count.toString(),
                        color = countColor,
                        fontSize = 11.5.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        fontFamily = FontFamily.SansSerif,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
            }
        }
    }
}

/**
 * 3. 全局无边框柔和胶囊搜索框（彻底移除生硬灰边框）。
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
    val bg = containerColor ?: hw.subtleSurface

    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(42.dp)
            .clip(CircleShape)
            .background(bg)
            .padding(horizontal = 14.dp),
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
                    .background(hw.strokeStrong.copy(alpha = 0.55f))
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
 * 3.1 澎湃全圆角无边框胶囊搜索栏（高度 44dp，完全零边框，浅色 #EAEAEA / 深色 #262729）。
 */
@Composable
fun HandworkCompactSearchField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    containerColor: Color? = null,
    focusRequester: FocusRequester? = null,
) {
    val hw = LocalHandworkColors.current
    val interactionSource = remember { MutableInteractionSource() }
    val isFocused by interactionSource.collectIsFocusedAsState()
    val bg = containerColor ?: hw.subtleSurface

    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(CircleShape)
            .background(bg)
            .padding(horizontal = 15.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            imageVector = Icons.Outlined.Search,
            contentDescription = null,
            tint = if (isFocused) hw.accent else hw.textTertiary,
            modifier = Modifier.size(18.dp),
        )
        Spacer(Modifier.width(9.dp))
        Box(
            modifier = Modifier.weight(1f),
            contentAlignment = Alignment.CenterStart,
        ) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    color = hw.textTertiary,
                    fontSize = 14.sp,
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
                    fontSize = 14.sp,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .let { if (focusRequester != null) it.focusRequester(focusRequester) else it },
            )
        }
        if (value.isNotEmpty()) {
            Spacer(Modifier.width(6.dp))
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .background(if (hw.isDark) Color(0xFF353736) else Color(0xFFD5D5D0))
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
 * 3. 全局无边框柔和填充通用输入框（彻底移除灰线外框，采用浅色 #EAEAEA / 深色 #262729 柔和圆角填充）。
 */
@Composable
fun HandworkSoftInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    singleLine: Boolean = true,
    minHeight: Dp = 44.dp,
    fontSize: TextUnit = 14.5.sp,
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
    val shape = RoundedCornerShape(14.dp)
    val bg = containerColor ?: if (borderless) Color.Transparent else hw.subtleSurface

    Row(
        modifier = modifier
            .fillMaxWidth()
            .let { mod ->
                if (borderless) {
                    mod
                } else {
                    mod.clip(shape)
                        .background(bg)
                        .padding(horizontal = 14.dp, vertical = 11.dp)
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
 * 4. 澎湃无边框软胶囊筛选控件：
 * - 未选中纯白/深炭无框带微影，选中柔和主题色淡底 + 主题色半粗体字。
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
        label = "筛选胶囊底色过渡",
    )
    val ink by animateColorAsState(
        targetValue = if (selected) activeInk else hw.textSecondary,
        animationSpec = tween(160),
        label = "筛选胶囊字色过渡",
    )

    Row(
        modifier = modifier
            .let { mod ->
                if (!selected && !hw.isDark) {
                    mod.shadow(
                        elevation = 1.5.dp,
                        shape = shape,
                        ambientColor = Color.Black.copy(alpha = 0.04f),
                        spotColor = Color.Black.copy(alpha = 0.05f),
                    )
                } else {
                    mod
                }
            }
            .clip(shape)
            .background(bg)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 7.dp),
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
                modifier = Modifier.size(14.dp),
            )
        }
        Text(
            text = label,
            color = ink,
            fontSize = 12.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
        if (count != null) {
            Text(
                text = count.toString(),
                color = if (selected) activeInk.copy(alpha = 0.85f) else hw.textTertiary,
                fontSize = 11.5.sp,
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
            .background(fill),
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
            .clip(RoundedCornerShape(14.dp))
            .background(fill)
            .padding(horizontal = 13.dp, vertical = 10.dp),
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
 * 全局无边框实心主题主行动按钮。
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
    val shape = CircleShape
    val bg = if (enabled) hw.accent else hw.subtleSurface
    val ink = if (enabled) hw.onAccent else hw.textTertiary

    Row(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .clickable(enabled = enabled && !loading, role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 13.dp else 18.dp,
                vertical = if (compact) 7.dp else 11.dp,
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
            fontSize = if (compact) 12.5.sp else 14.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/**
 * 全局无边框柔和次要按钮（浅色采用 #EAEAEA 或柔和主题淡底，绝无灰色外框）。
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
    val shape = CircleShape
    val bg = if (tintAccent) hw.softAccent else hw.subtleSurface
    val ink = when {
        !enabled -> hw.textTertiary
        tintAccent -> hw.inkAccent
        else -> hw.textPrimary
    }

    Row(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .clickable(enabled = enabled && !loading, role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 12.dp else 16.dp,
                vertical = if (compact) 6.5.dp else 10.dp,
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
                tint = if (enabled) (if (tintAccent) hw.inkAccent else hw.textSecondary) else hw.textTertiary,
                modifier = Modifier.size(if (compact) 14.dp else 16.dp),
            )
            Spacer(Modifier.width(5.dp))
        }
        Text(
            text = text,
            color = ink,
            fontSize = if (compact) 12.5.sp else 13.5.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/**
 * 全局无边框柔红危险操作按钮（零灰边框）。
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
    val shape = CircleShape

    Row(
        modifier = modifier
            .clip(shape)
            .background(hw.dangerSoft)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(
                horizontal = if (compact) 12.dp else 16.dp,
                vertical = if (compact) 6.5.dp else 10.dp,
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
            fontSize = if (compact) 12.5.sp else 13.5.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/**
 * 全局极简无边框圆形图标按钮（激活态仅高亮主题色或柔淡圆底，彻底消灭方框描边）。
 */
@Composable
fun HandworkGhostIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    active: Boolean = false,
    size: Dp = 36.dp,
) {
    val hw = LocalHandworkColors.current
    val bg = if (active) hw.softAccent.copy(alpha = 0.72f) else Color.Transparent
    val resolvedTint = tint ?: if (active) hw.accent else hw.textSecondary

    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(bg)
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = resolvedTint,
            modifier = Modifier.size(19.dp),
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
 * 7. 顶栏轻量圆形无框图标按钮（38dp 紧凑舒适触控区，保证 360dp 窄屏绝不挤压标题）。
 */
@Composable
fun HandworkHeaderIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    active: Boolean = false,
    showIndicatorDot: Boolean = false,
    indicatorDotColor: Color? = null,
    loading: Boolean = false,
) {
    val hw = LocalHandworkColors.current
    val resolvedTint = tint ?: if (active) hw.accent else hw.textPrimary

    Box(
        modifier = modifier
            .size(38.dp)
            .clip(CircleShape)
            .background(if (active) hw.softAccent.copy(alpha = 0.65f) else Color.Transparent)
            .clickable(enabled = !loading, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (loading) {
            CircularProgressIndicator(
                modifier = Modifier.size(18.dp),
                strokeWidth = 2.dp,
                color = hw.accent,
            )
        } else {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                tint = resolvedTint,
                modifier = Modifier.size(21.dp),
            )
        }

        if (showIndicatorDot && !loading) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-6).dp, y = 6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(hw.canvas),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(6.5.dp)
                        .clip(CircleShape)
                        .background(indicatorDotColor ?: hw.accent),
                )
            }
        }
    }
}

/**
 * 7. 极简全局各 Tab 原生大标题顶栏：
 * - 高度 58dp + 状态栏安全区，与画布自然融合；
 * - 左侧 30sp Bold 大气大标题；
 * - 右侧：当前 Tab 专属轻量动作 + 极克制无感「快传」图标（有待收/传输时自动亮主题色并叠精致角标）+ 最右侧「设置」图标（带 7dp 在线状态小圆点）。
 */
@Composable
fun HandworkTabHeader(
    title: String,
    connectionState: PuarConnectionState,
    onOpenSettings: () -> Unit,
    modifier: Modifier = Modifier,
    pendingTransferCount: Int = 0,
    hasActiveTransfer: Boolean = false,
    onOpenTransfer: (() -> Unit)? = null,
    actions: (@Composable RowScope.() -> Unit)? = null,
) {
    val hw = LocalHandworkColors.current
    val statusDotColor: Color? = when (connectionState) {
        is PuarConnectionState.Connected -> hw.onlineGreen
        is PuarConnectionState.Searching,
        is PuarConnectionState.Verifying,
        -> hw.warning
        is PuarConnectionState.AuthRevoked -> hw.danger
        is PuarConnectionState.Paused -> hw.textTertiary.copy(alpha = 0.65f)
        PuarConnectionState.Unpaired -> null
    }
    val transferHighlighted = pendingTransferCount > 0 || hasActiveTransfer

    Row(
        modifier = modifier
            .fillMaxWidth()
            .background(hw.canvas)
            .statusBarsPadding()
            .height(58.dp)
            .padding(start = 20.dp, end = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = title,
            color = hw.textPrimary,
            fontSize = 30.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = (-0.6).sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            if (actions != null) {
                actions()
            }

            // 无感「快传」全局入口：平时安静灰，有待收或传输时亮起主题色并叠精致小角标
            if (onOpenTransfer != null) {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .clickable(role = Role.Button, onClick = onOpenTransfer),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.SwapHoriz,
                        contentDescription = "打开跨端快传",
                        tint = if (transferHighlighted) hw.accent else hw.textSecondary,
                        modifier = Modifier.size(22.dp),
                    )
                    if (pendingTransferCount > 0) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = (-2).dp, y = 4.dp)
                                .clip(CircleShape)
                                .background(hw.accent)
                                .padding(horizontal = 4.5.dp, vertical = 0.5.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = if (pendingTransferCount > 99) "99+" else pendingTransferCount.toString(),
                                color = hw.onAccent,
                                fontSize = 9.sp,
                                fontWeight = FontWeight.Bold,
                                lineHeight = 10.5.sp,
                                maxLines = 1,
                                softWrap = false,
                            )
                        }
                    } else if (hasActiveTransfer) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = (-6).dp, y = 6.dp)
                                .size(9.dp)
                                .clip(CircleShape)
                                .background(hw.canvas),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(6.5.dp)
                                    .clip(CircleShape)
                                    .background(hw.accent),
                            )
                        }
                    }
                }
            }

            // 最右侧固定「设置」图标按钮，右上角叠一颗 7dp 极克制连接状态圆点
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onOpenSettings),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.Settings,
                    contentDescription = "打开设置中心",
                    tint = hw.textPrimary,
                    modifier = Modifier.size(21.dp),
                )
                if (statusDotColor != null) {
                    val animatedDot by animateColorAsState(
                        targetValue = statusDotColor,
                        animationSpec = tween(220),
                        label = "设置角标连接状态点",
                    )
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .offset(x = (-5).dp, y = 6.dp)
                            .size(9.5.dp)
                            .clip(CircleShape)
                            .background(hw.canvas),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(animatedDot),
                        )
                    }
                }
            }
        }
    }
}

/**
 * 7.1 主页内容区顶部条件性无感快传微提示条：
 * - 仅在电脑发来待接收文件或存在活跃传输任务时轻柔浮现；平时完全隐藏 0dp！
 */
@Composable
fun TransferIncomingFloatStrip(
    pendingOutboxCount: Int,
    activeJobCount: Int,
    onOpenTransfer: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (pendingOutboxCount <= 0 && activeJobCount <= 0) return
    val hw = LocalHandworkColors.current
    val message = if (pendingOutboxCount > 0) {
        "收到电脑发来的 $pendingOutboxCount 个文件 · 点击接收"
    } else {
        "正在传输 $activeJobCount 个文件 · 点击查看"
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(CircleShape)
            .background(hw.softAccent)
            .clickable(role = Role.Button, onClick = onOpenTransfer)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(
            imageVector = Icons.Outlined.SwapHoriz,
            contentDescription = null,
            tint = hw.inkAccent,
            modifier = Modifier.size(16.dp),
        )
        Text(
            text = message,
            color = hw.inkAccent,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = "→",
            color = hw.inkAccent,
            fontSize = 13.sp,
            fontWeight = FontWeight.Bold,
        )
    }
}

/**
 * 7. 澎湃底部导航栏单项规格（支持按需展示轻量数字角标）。
 */
@Immutable
data class HandworkDockTabSpec(
    val title: String,
    val icon: ImageVector,
    val selectedIcon: ImageVector = icon,
    val badgeCount: Int = 0,
)

/**
 * 7. 澎湃通透底部导航栏：
 * - 去除生硬 1dp 灰色顶分割线，改用通透纯白/深炭底栏与柔和顶微影；
 * - 23dp 饱满图标，选中态实心主题色配微柔和背光，未选中优雅中灰线框。
 */
@Composable
fun HandworkBottomDock(
    tabs: List<HandworkDockTabSpec>,
    selectedIndex: Int,
    onSelectTab: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val dockSurface = if (hw.isDark) Color(0xFF141515) else Color(0xFFFFFFFF)

    Box(
        modifier = modifier
            .fillMaxWidth()
            .shadow(
                elevation = if (hw.isDark) 0.dp else 8.dp,
                ambientColor = Color.Black.copy(alpha = 0.05f),
                spotColor = Color.Black.copy(alpha = 0.06f),
            )
            .background(dockSurface),
    ) {
        if (hw.isDark) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
                    .height(0.5.dp)
                    .background(Color.White.copy(alpha = 0.06f)),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .height(62.dp)
                .padding(horizontal = 8.dp),
            horizontalArrangement = Arrangement.SpaceAround,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            tabs.forEachIndexed { index, spec ->
                val selected = index == selectedIndex
                val contentColor by animateColorAsState(
                    targetValue = if (selected) hw.accent else hw.textSecondary,
                    animationSpec = tween(160),
                    label = "底栏图标与文字过渡色",
                )
                val glowBg by animateColorAsState(
                    targetValue = if (selected) hw.softAccent.copy(alpha = if (hw.isDark) 0.42f else 0.58f) else Color.Transparent,
                    animationSpec = tween(180),
                    label = "底栏选中背光过渡",
                )

                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(14.dp))
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            role = Role.Tab,
                            onClick = { onSelectTab(index) },
                        )
                        .padding(vertical = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(glowBg)
                            .padding(horizontal = 14.dp, vertical = 3.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (selected) spec.selectedIcon else spec.icon,
                            contentDescription = spec.title,
                            tint = contentColor,
                            modifier = Modifier.size(23.dp),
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
                                    maxLines = 1,
                                    softWrap = false,
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = spec.title,
                        color = contentColor,
                        fontSize = 11.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1,
                        softWrap = false,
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
