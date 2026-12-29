package com.tiwei.puar.ui.settings

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.AccessibilityNew
import androidx.compose.material.icons.outlined.BubbleChart
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.Contrast
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.PauseCircleOutline
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.Widgets
import androidx.compose.material.icons.outlined.WifiTethering
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.repository.LocalStorageSummary
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.service.FloatingQuickPasteManager
import com.tiwei.puar.service.PuarQuickInputAccessibilityService
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSoftInput
import com.tiwei.puar.ui.components.HandworkSwitch
import com.tiwei.puar.ui.theme.ComputedAccentRoles
import com.tiwei.puar.ui.theme.HandworkAccentPreset
import com.tiwei.puar.ui.theme.LocalHandworkColors

/**
 * Puar 统一二级「设置中心」全屏页面：
 * 1. 我的电脑与跨端连接（设备状态总览、配对/换绑入口、本机显示名）；
 * 2. 剪贴板与快捷输入（电脑主控策略、后台保活服务、全局边缘悬浮速贴球、无障碍焦点直填、控制中心磁贴）；
 * 3. 外观与体验（6 套官方动态主题色、深浅外观说明）；
 * 4. 数据与本地存储（一键全量同步、本地存储真实占用统计、关于 Puar）。
 */
@Composable
fun SettingsScreen(
    workspace: PuarWorkspaceContainer,
    onBack: () -> Unit,
    onOpenPairingSheet: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current

    val connectionState by workspace.connectionState.collectAsState()
    val config by workspace.clipboardConfig.collectAsState()
    val accentRgb by workspace.themeAccentRgb.collectAsState()
    val bgEnabled by workspace.backgroundServiceEnabled.collectAsState()
    val bubbleEnabled by workspace.floatingBubbleEnabled.collectAsState()
    val isSyncingNotes by workspace.isSyncingNotes.collectAsState()
    val isSyncingClipboard by workspace.isSyncingClipboard.collectAsState()
    val a11yRunning by PuarQuickInputAccessibilityService.isServiceRunning.collectAsState()
    val activeRecords by workspace.activeDeskRecords.collectAsState()
    val transferHistory by workspace.transferHistory.collectAsState()
    val allClips by workspace.allClipEntries.collectAsState()

    var currentPhoneName by remember { mutableStateOf(workspace.prefsStore.getClientName()) }
    var showRenameDialog by remember { mutableStateOf(false) }

    // 实时监听系统返回前台，自动刷新悬浮窗 / 无障碍 / 通知权限状态
    var canDrawOverlay by remember { mutableStateOf(FloatingQuickPasteManager.canDrawOverlays(context)) }
    var a11yEnabledInSettings by remember {
        mutableStateOf(PuarQuickInputAccessibilityService.isEnabledInSettings(context))
    }
    var hasNotifPermission by remember {
        mutableStateOf(isPostNotificationGranted(context))
    }

    var storageSummary by remember { mutableStateOf<LocalStorageSummary?>(null) }

    LaunchedEffect(activeRecords.size, transferHistory.size, allClips.size) {
        storageSummary = workspace.computeStorageSummary()
    }

    DisposableEffect(lifecycleOwner, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                canDrawOverlay = FloatingQuickPasteManager.canDrawOverlays(context)
                a11yEnabledInSettings = PuarQuickInputAccessibilityService.isEnabledInSettings(context)
                hasNotifPermission = isPostNotificationGranted(context)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }

    val notifPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasNotifPermission = granted || isPostNotificationGranted(context)
        workspace.setBackgroundServiceEnabled(true)
        if (!hasNotifPermission) {
            workspace.postToast("已开启后台保活，可在系统通知设置中允许通知展示快捷操作")
        }
    }

    val overlaySettingLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        canDrawOverlay = FloatingQuickPasteManager.canDrawOverlays(context)
        if (canDrawOverlay) {
            workspace.setFloatingBubbleEnabled(true)
            workspace.postToast("悬浮速贴球已开启")
        }
    }

    val bubbleActive = bubbleEnabled && canDrawOverlay
    val a11yActive = a11yRunning || a11yEnabledInSettings
    val isSyncingAny = isSyncingNotes || isSyncingClipboard

    BackHandler(onBack = onBack)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas)
            .navigationBarsPadding(),
    ) {
        // 顶部原生二级返回栏（无厚重分割线，与画布自然融合）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .height(56.dp)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onBack),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                    contentDescription = "返回",
                    tint = hw.textPrimary,
                    modifier = Modifier.size(22.dp),
                )
            }
            Spacer(Modifier.width(4.dp))
            Text(
                text = "设置",
                color = hw.textPrimary,
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = (-0.4).sp,
                maxLines = 1,
            )
        }

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // ==================== 分组 1：我的电脑与跨端连接 ====================
            SettingsSectionGroup(title = "我的电脑与跨端连接") {
                ComputerConnectionSummaryRow(
                    state = connectionState,
                    onClick = onOpenPairingSheet,
                    onProbeNow = { workspace.triggerDiscoveryAndReconnect(userInitiated = true) },
                    onResumePaused = { workspace.togglePauseConnection(false) },
                )

                SettingsRowDivider()

                SettingsNavRow(
                    icon = Icons.Outlined.Smartphone,
                    iconBg = hw.infoSoft,
                    iconTint = hw.info,
                    title = "本机显示名",
                    trailingValue = currentPhoneName,
                    onClick = { showRenameDialog = true },
                )
            }

            // ==================== 分组 2：剪贴板与快捷输入 ====================
            SettingsSectionGroup(title = "剪贴板与快捷输入") {
                // 电脑主控策略摘要行（只读）
                val policySummary = remember(config) {
                    if (!config.enabled) {
                        "电脑端未开启跨端剪贴板，请在 Mac 端 Puar 设置中开启"
                    } else {
                        val types = buildList {
                            if (config.syncText) add("文本")
                            if (config.syncImage) add("图片")
                            if (config.syncVideo) add("视频")
                        }.ifEmpty { listOf("无类型") }.joinToString("/")
                        val snipText = if (config.syncSnippets) "常用片段已同步" else "常用片段未开启"
                        "上限 ${config.normalizedMaxCount} 条 · $types · $snipText"
                    }
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (config.enabled) hw.softAccent else hw.warningSoft),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(9.dp)
                                .clip(CircleShape)
                                .background(if (config.enabled) hw.onlineGreen else hw.warning),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "电脑主控同步策略",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = policySummary,
                            color = if (config.enabled) hw.textSecondary else hw.warningInk,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                        )
                    }
                }

                SettingsRowDivider()

                // 后台无感保活服务开关
                Column(modifier = Modifier.fillMaxWidth()) {
                    SettingsSwitchRow(
                        icon = Icons.Outlined.NotificationsActive,
                        iconBg = hw.warningSoft,
                        iconTint = hw.warningInk,
                        title = "后台无感保活服务",
                        subtitle = "切后台自动保持局域网连接与剪贴板同步",
                        checked = bgEnabled,
                        onCheckedChange = { checked ->
                            if (checked && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotifPermission) {
                                notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } else {
                                workspace.setBackgroundServiceEnabled(checked)
                            }
                        },
                    )
                    if (bgEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotifPermission) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(role = Role.Button) { openSystemNotificationSettings(context) }
                                .padding(start = 62.dp, end = 16.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = "通知权限未开启，点击前往系统通知设置",
                                color = hw.warningInk,
                                fontSize = 12.sp,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                                contentDescription = null,
                                tint = hw.warningInk,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    }
                }

                SettingsRowDivider()

                // 全局边缘悬浮速贴球开关
                Column(modifier = Modifier.fillMaxWidth()) {
                    SettingsSwitchRow(
                        icon = Icons.Outlined.BubbleChart,
                        iconBg = hw.purpleTint,
                        iconTint = hw.purpleInk,
                        title = "全局边缘悬浮速贴球",
                        subtitle = if (canDrawOverlay) {
                            "闲置自动贴边半透明，任意应用轻触一键速贴"
                        } else {
                            "开启时将引导授予「显示在其他应用上层」权限"
                        },
                        checked = bubbleActive,
                        onCheckedChange = { checked ->
                            if (checked && !FloatingQuickPasteManager.canDrawOverlays(context)) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:${context.packageName}"),
                                )
                                overlaySettingLauncher.launch(intent)
                            } else {
                                workspace.setFloatingBubbleEnabled(checked)
                            }
                        },
                    )
                    if (bubbleActive) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(role = Role.Button) {
                                    workspace.floatingOverlay.showPanel()
                                }
                                .padding(start = 62.dp, end = 16.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Text(
                                text = "展开速贴面板预览",
                                color = hw.inkAccent,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.OpenInNew,
                                contentDescription = null,
                                tint = hw.inkAccent,
                                modifier = Modifier.size(13.dp),
                            )
                        }
                    }
                }

                SettingsRowDivider()

                // 无障碍焦点直填状态行
                SettingsNavRow(
                    icon = Icons.Outlined.AccessibilityNew,
                    iconBg = hw.linkTint,
                    iconTint = hw.linkInk,
                    title = "无障碍焦点直填",
                    subtitle = "开启后点选条目直接填入微信、备忘录等当前输入框",
                    trailingValue = if (a11yActive) "已开启" else "未开启",
                    trailingValueColor = if (a11yActive) hw.onlineGreen else hw.textTertiary,
                    onClick = {
                        runCatching {
                            context.startActivity(
                                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        }.onFailure {
                            workspace.postToast("无法打开系统无障碍设置，请在系统设置中手动开启")
                        }
                    },
                )

                SettingsRowDivider()

                // 下拉控制中心磁贴轻提示行
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsSquircleIcon(
                        icon = Icons.Outlined.Widgets,
                        bg = hw.subtleSurface,
                        tint = hw.textSecondary,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "下拉控制中心磁贴",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = "可在系统通知栏编辑开关中添加「Puar 速贴」，免常驻随时呼出",
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                        )
                    }
                }
            }

            // ==================== 分组 3：外观与体验 ====================
            SettingsSectionGroup(title = "外观与体验") {
                ThemeAccentSelectorRow(
                    selectedRgb = accentRgb,
                    onSelectRgb = { workspace.selectThemeAccent(it) },
                )

                SettingsRowDivider()

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsSquircleIcon(
                        icon = Icons.Outlined.Contrast,
                        bg = hw.dangerSoft,
                        tint = hw.dangerInk,
                    )
                    Text(
                        text = "外观模式",
                        color = hw.textPrimary,
                        fontSize = 14.5.sp,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = "跟随系统浅色 / 深色",
                        color = hw.textSecondary,
                        fontSize = 13.sp,
                    )
                }
            }

            // ==================== 分组 4：数据与本地存储 ====================
            SettingsSectionGroup(title = "数据与本地存储") {
                // 立即全量双向同步
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(enabled = !isSyncingAny, role = Role.Button) {
                            workspace.syncAllNow()
                        }
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsSquircleIcon(
                        icon = Icons.Outlined.Sync,
                        bg = hw.snippetTint,
                        tint = hw.snippetInk,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "立即全量双向同步",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        Text(
                            text = "同步待办、Markdown 笔记图床、剪贴板与快传待收",
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                    if (isSyncingAny) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(18.dp),
                            strokeWidth = 2.dp,
                            color = hw.accent,
                        )
                    } else {
                        Icon(
                            imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                            contentDescription = null,
                            tint = hw.textTertiary,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }

                SettingsRowDivider()

                // 本地存储占用真实统计
                val summary = storageSummary
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsSquircleIcon(
                        icon = Icons.Outlined.Storage,
                        bg = hw.imageTint,
                        tint = hw.imageInk,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = "本地存储占用",
                                color = hw.textPrimary,
                                fontSize = 14.5.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Text(
                                text = summary?.let { PuarFormatters.formatBytes(it.totalBytes) } ?: "计算中…",
                                color = hw.inkAccent,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        if (summary != null) {
                            Text(
                                text = "NotesVault：${summary.noteCount} 篇笔记 · ${summary.vaultMediaCount} 项图床媒体（${PuarFormatters.formatBytes(summary.notesVaultTotalBytes)}）",
                                color = hw.textSecondary,
                                fontSize = 12.sp,
                            )
                            Text(
                                text = "已接收文件：${summary.receivedFileCount} 个（${PuarFormatters.formatBytes(summary.receivedFileBytes)}）",
                                color = hw.textSecondary,
                                fontSize = 12.sp,
                            )
                            Text(
                                text = "剪贴板缓存：${PuarFormatters.formatBytes(summary.clipboardCacheBytes)}",
                                color = hw.textSecondary,
                                fontSize = 12.sp,
                            )
                        }
                    }
                }

                SettingsRowDivider()

                // 关于 Puar
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsSquircleIcon(
                        icon = Icons.Outlined.Info,
                        bg = hw.subtleSurface,
                        tint = hw.textSecondary,
                    )
                    Text(
                        text = "关于 Puar",
                        color = hw.textPrimary,
                        fontSize = 14.5.sp,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = "Sync v2 · 局域网零云端直连",
                        color = hw.textTertiary,
                        fontSize = 12.sp,
                        maxLines = 1,
                    )
                }
            }

            Spacer(Modifier.height(16.dp))
        }
    }

    // 修改本机显示名简洁对话框
    if (showRenameDialog) {
        PhoneRenameDialog(
            initialName = currentPhoneName,
            onConfirm = { newName ->
                val cleaned = newName.trim().take(48)
                if (cleaned.isNotEmpty()) {
                    workspace.updatePhoneDisplayName(cleaned)
                    currentPhoneName = cleaned
                }
                showRenameDialog = false
            },
            onDismiss = { showRenameDialog = false },
        )
    }
}

/**
 * 设置页顶部「我的电脑与跨端连接」设备状态卡片行。
 */
@Composable
private fun ComputerConnectionSummaryRow(
    state: PuarConnectionState,
    onClick: () -> Unit,
    onProbeNow: () -> Unit,
    onResumePaused: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    when (state) {
        is PuarConnectionState.Connected -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 15.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.softAccent),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Computer,
                        contentDescription = null,
                        tint = hw.inkAccent,
                        modifier = Modifier.size(21.dp),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = state.computer.deviceName,
                            color = hw.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(hw.onlineGreen),
                        )
                    }
                    Spacer(Modifier.height(2.dp))
                    val saveDir = state.computer.saveDirName.ifBlank { "Downloads" }
                    Text(
                        text = "已连接 · ${state.activeHost}:${state.activePort} · 保存至 $saveDir",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Icon(
                    imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                    contentDescription = "管理设备连接",
                    tint = hw.textTertiary,
                    modifier = Modifier.size(19.dp),
                )
            }
        }

        is PuarConnectionState.Searching,
        is PuarConnectionState.Verifying,
        -> {
            val macName = when (state) {
                is PuarConnectionState.Searching -> state.paired.deviceName
                is PuarConnectionState.Verifying -> state.paired.deviceName
                else -> "我的 Mac"
            }
            val subText = if (state is PuarConnectionState.Verifying) {
                "正在验证连接凭证…"
            } else {
                "正在局域网守候上线，同 Wi-Fi 自动重连"
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 15.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.warningSoft),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.WifiTethering,
                        contentDescription = null,
                        tint = hw.warningInk,
                        modifier = Modifier.size(20.dp),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = macName,
                        color = hw.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = subText,
                        color = hw.warningInk,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                HandworkSecondaryButton(
                    text = "探测",
                    compact = true,
                    tintAccent = true,
                    onClick = onProbeNow,
                )
            }
        }

        is PuarConnectionState.Paused -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 15.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.subtleSurface),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.PauseCircleOutline,
                        contentDescription = null,
                        tint = hw.textSecondary,
                        modifier = Modifier.size(21.dp),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = state.paired?.deviceName ?: "自动连接已暂停",
                        color = hw.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "恢复后同局域网自动无感重连",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                HandworkPrimaryButton(
                    text = "恢复",
                    compact = true,
                    onClick = onResumePaused,
                )
            }
        }

        is PuarConnectionState.AuthRevoked -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 15.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.dangerSoft),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.WarningAmber,
                        contentDescription = null,
                        tint = hw.dangerInk,
                        modifier = Modifier.size(20.dp),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = state.previous.deviceName,
                        color = hw.dangerInk,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "电脑端信任凭证已失效，需重新扫码授权",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                HandworkPrimaryButton(
                    text = "重新扫码",
                    compact = true,
                    onClick = onClick,
                )
            }
        }

        PuarConnectionState.Unpaired -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 15.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.softAccent),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.QrCodeScanner,
                        contentDescription = null,
                        tint = hw.inkAccent,
                        modifier = Modifier.size(21.dp),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "连接我的 Mac",
                        color = hw.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "一次授权，同网无感自动直连",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                    )
                }
                Icon(
                    imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                    contentDescription = "进入配对页面",
                    tint = hw.textTertiary,
                    modifier = Modifier.size(19.dp),
                )
            }
        }
    }
}

/**
 * 设置页澎湃无框大圆角分组容器（20dp 圆角 + 柔和微阴影）。
 */
@Composable
private fun SettingsSectionGroup(
    title: String,
    content: @Composable ColumnScope.() -> Unit,
) {
    val hw = LocalHandworkColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            color = hw.textSecondary,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(start = 8.dp),
        )
        HandworkCard(
            cornerRadius = 20.dp,
            contentPadding = PaddingValues(0.dp),
            content = content,
        )
    }
}

/**
 * 澎湃旗舰设置页 34dp 连续圆角（Squircle）柔色底座图标徽章。
 */
@Composable
private fun SettingsSquircleIcon(
    icon: ImageVector,
    bg: Color,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .size(34.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(bg),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(18.dp),
        )
    }
}

@Composable
private fun SettingsRowDivider() {
    val hw = LocalHandworkColors.current
    HorizontalDivider(
        thickness = 0.5.dp,
        color = hw.stroke.copy(alpha = 0.72f),
        modifier = Modifier.padding(start = 62.dp, end = 16.dp),
    )
}

@Composable
private fun SettingsNavRow(
    icon: ImageVector,
    iconBg: Color,
    iconTint: Color,
    title: String,
    subtitle: String? = null,
    trailingValue: String? = null,
    trailingValueColor: Color? = null,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsSquircleIcon(
            icon = icon,
            bg = iconBg,
            tint = iconTint,
        )
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                color = hw.textPrimary,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.Medium,
            )
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(
                    text = subtitle,
                    color = hw.textSecondary,
                    fontSize = 12.sp,
                    lineHeight = 16.5.sp,
                )
            }
        }
        if (!trailingValue.isNullOrBlank()) {
            Text(
                text = trailingValue,
                color = trailingValueColor ?: hw.textSecondary,
                fontSize = 13.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 120.dp),
            )
        }
        Icon(
            imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
            contentDescription = null,
            tint = hw.textTertiary,
            modifier = Modifier.size(18.dp),
        )
    }
}

@Composable
private fun SettingsSwitchRow(
    icon: ImageVector,
    iconBg: Color,
    iconTint: Color,
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val hw = LocalHandworkColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Switch) { onCheckedChange(!checked) }
            .padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsSquircleIcon(
            icon = icon,
            bg = iconBg,
            tint = iconTint,
        )
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                color = hw.textPrimary,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.Medium,
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = subtitle,
                color = hw.textSecondary,
                fontSize = 12.sp,
                lineHeight = 16.5.sp,
            )
        }
        HandworkSwitch(
            checked = checked,
            onCheckedChange = onCheckedChange,
        )
    }
}

/**
 * 优雅 6 色圆点主题色选择器（自适应 360dp 窄屏与大字体不挤压换行）。
 */
@Composable
private fun ThemeAccentSelectorRow(
    selectedRgb: Int,
    onSelectRgb: (Int) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val currentPreset = HandworkAccentPreset.fromRgb(selectedRgb)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 15.dp, vertical = 13.dp),
        verticalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = "主题色",
                color = hw.textPrimary,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.Medium,
            )
            Text(
                text = currentPreset.displayName,
                color = hw.inkAccent,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkAccentPreset.entries.forEach { preset ->
                val isSelected = preset.rgb == currentPreset.rgb
                val dotColor = ComputedAccentRoles.rgbToColor(preset.rgb)

                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(role = Role.RadioButton) { onSelectRgb(preset.rgb) }
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(30.dp)
                            .clip(CircleShape)
                            .border(
                                width = if (isSelected) 1.6.dp else 0.dp,
                                color = if (isSelected) dotColor else Color.Transparent,
                                shape = CircleShape,
                            )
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
                    Text(
                        text = preset.displayName,
                        color = if (isSelected) hw.textPrimary else hw.textTertiary,
                        fontSize = 10.5.sp,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * 修改本机显示名称简洁弹窗。
 */
@Composable
private fun PhoneRenameDialog(
    initialName: String,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    var draft by remember { mutableStateOf(initialName) }
    val focusRequester = remember { FocusRequester() }

    LaunchedEffect(Unit) {
        runCatching { focusRequester.requestFocus() }
    }

    Dialog(onDismissRequest = onDismiss) {
        HandworkCard(
            elevated = true,
            cornerRadius = 18.dp,
            contentPadding = PaddingValues(18.dp),
        ) {
            Text(
                text = "修改本机显示名",
                color = hw.textPrimary,
                fontSize = 16.5.sp,
                fontWeight = FontWeight.Bold,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = "将同步显示在 Mac 端快传与剪贴板设备列表中",
                color = hw.textSecondary,
                fontSize = 12.sp,
            )
            Spacer(Modifier.height(12.dp))
            HandworkSoftInput(
                value = draft,
                onValueChange = { draft = it.take(48) },
                placeholder = "输入手机名称",
                singleLine = true,
                focusRequester = focusRequester,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { onConfirm(draft) }),
            )
            Spacer(Modifier.height(16.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            ) {
                HandworkSecondaryButton(
                    text = "取消",
                    onClick = onDismiss,
                )
                HandworkPrimaryButton(
                    text = "保存",
                    enabled = draft.trim().isNotEmpty(),
                    onClick = { onConfirm(draft) },
                )
            }
        }
    }
}

private fun isPostNotificationGranted(context: Context): Boolean {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    } else {
        true
    }
}

private fun openSystemNotificationSettings(context: Context) {
    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    runCatching {
        context.startActivity(intent)
    }.onFailure {
        runCatching {
            context.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }
}
