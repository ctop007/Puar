package com.tiwei.puar.ui.clipboard

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.NoteAdd
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.AccessibilityNew
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Bookmarks
import androidx.compose.material.icons.outlined.BubbleChart
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPasteGo
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Widgets
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.tiwei.puar.clipboard.ClipContentClassifier
import com.tiwei.puar.clipboard.ClipSemanticKind
import com.tiwei.puar.protocol.ClipboardSyncConfig
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.service.FloatingQuickPasteManager
import com.tiwei.puar.service.PuarQuickInputAccessibilityService
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkCheckerboardSwatch
import com.tiwei.puar.ui.components.HandworkEmptyState
import com.tiwei.puar.ui.components.HandworkFilterPill
import com.tiwei.puar.ui.components.HandworkFullscreenImageViewer
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkIconBadge
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSearchField
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSectionHeader
import com.tiwei.puar.ui.components.HandworkSegmentOption
import com.tiwei.puar.ui.components.HandworkSegmentedControl
import com.tiwei.puar.ui.components.HandworkStatusBanner
import com.tiwei.puar.ui.components.HandworkSwitch
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * 剪贴板主界面三栏分段枚举（对齐桌面端 ClipPalette 分区规范）。
 */
private enum class ClipPaletteSubTab {
    MAC,
    PHONE,
    SNIPPETS,
}

/**
 * 全屏高清原图查看灯箱目标模型。
 */
private data class ClipLightboxTarget(
    val file: File,
    val title: String,
)

/**
 * Puar 跨端剪贴板、电脑常用片段同步与全局悬浮速贴主界面。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ClipboardTabScreen(
    workspace: PuarWorkspaceContainer,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    val config by workspace.clipboardConfig.collectAsState()
    val allClips by workspace.allClipEntries.collectAsState()
    val snippetGroups by workspace.snippetGroups.collectAsState()
    val snippets by workspace.snippets.collectAsState()
    val isSyncingClipboard by workspace.isSyncingClipboard.collectAsState()
    val bgEnabled by workspace.backgroundServiceEnabled.collectAsState()
    val bubbleEnabled by workspace.floatingBubbleEnabled.collectAsState()
    val a11yRunning by PuarQuickInputAccessibilityService.isServiceRunning.collectAsState()

    var selectedSubTab by remember { mutableStateOf(ClipPaletteSubTab.MAC) }
    var searchQuery by remember { mutableStateOf("") }
    var selectedGroupId by remember { mutableStateOf<String?>(null) }
    var showSettingsSheet by remember { mutableStateOf(false) }
    var lightboxTarget by remember { mutableStateOf<ClipLightboxTarget?>(null) }
    var loadingMediaClipId by remember { mutableStateOf<String?>(null) }

    // 监听页面返回前台事件，实时刷新悬浮窗权限、通知权限与无障碍辅助授权状态
    var canDrawOverlay by remember { mutableStateOf(FloatingQuickPasteManager.canDrawOverlays(context)) }
    var a11yEnabledInSettings by remember {
        mutableStateOf(PuarQuickInputAccessibilityService.isEnabledInSettings(context))
    }
    var hasNotifPermission by remember {
        mutableStateOf(checkNotificationPermissionGranted(context))
    }

    DisposableEffect(lifecycleOwner, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                canDrawOverlay = FloatingQuickPasteManager.canDrawOverlays(context)
                a11yEnabledInSettings = PuarQuickInputAccessibilityService.isEnabledInSettings(context)
                hasNotifPermission = checkNotificationPermissionGranted(context)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }

    // Android 13+ 通知权限请求器（用于轻量前台保活服务常驻通知卡片）
    val notifPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasNotifPermission = granted || checkNotificationPermissionGranted(context)
        workspace.setBackgroundServiceEnabled(true)
        if (!hasNotifPermission) {
            workspace.postToast("已开启后台服务，建议在系统设置中允许通知以使用通知栏快捷投送按钮")
        }
    }

    // 系统悬浮窗权限设置返回后自动激活边缘悬浮速贴球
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

    val normalizedQuery = remember(searchQuery) { searchQuery.trim().lowercase(Locale.ROOT) }

    val macClips = remember(allClips, normalizedQuery) {
        allClips.asSequence()
            .filter { it.origin == SyncClipEntry.ORIGIN_MAC }
            .filter { matchesClipSearch(it, normalizedQuery) }
            .toList()
    }

    val phoneClips = remember(allClips, normalizedQuery) {
        allClips.asSequence()
            .filter { it.origin == SyncClipEntry.ORIGIN_PHONE }
            .filter { matchesClipSearch(it, normalizedQuery) }
            .toList()
    }

    val filteredSnippets = remember(snippets, normalizedQuery, selectedGroupId) {
        snippets.filter { snip ->
            val groupMatch = selectedGroupId == null || snip.groupId == selectedGroupId
            val queryMatch = normalizedQuery.isEmpty() ||
                snip.name.lowercase(Locale.ROOT).contains(normalizedQuery) ||
                snip.groupName.lowercase(Locale.ROOT).contains(normalizedQuery) ||
                snip.text.lowercase(Locale.ROOT).contains(normalizedQuery)
            groupMatch && queryMatch
        }
    }

    val snippetTotalForTab = remember(snippets, normalizedQuery) {
        if (normalizedQuery.isEmpty()) {
            snippets.size
        } else {
            snippets.count { snip ->
                snip.name.lowercase(Locale.ROOT).contains(normalizedQuery) ||
                    snip.groupName.lowercase(Locale.ROOT).contains(normalizedQuery) ||
                    snip.text.lowercase(Locale.ROOT).contains(normalizedQuery)
            }
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, top = 10.dp, end = 16.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // 1. 顶部紧凑精致的「跨端剪贴板控制台卡片」（黄金首屏，将 85% 空间留给剪贴板内容）
        item(key = "clipboard_console_header") {
            CompactClipboardConsoleCard(
                config = config,
                bgEnabled = bgEnabled,
                bubbleActive = bubbleActive,
                a11yActive = a11yActive,
                isSyncing = isSyncingClipboard,
                onSyncNow = {
                    scope.launch {
                        workspace.syncClipboardNow(silent = false)
                    }
                },
                onPushLocalClipboard = {
                    workspace.pushCurrentSystemClipboard(silent = false)
                },
                onOpenSettings = {
                    showSettingsSheet = true
                },
            )
        }

        // 2. 桌面端 ClipPalette 同款三栏分段控制器与圆角无框柔和搜索栏
        item(key = "clipboard_segment_and_search") {
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                HandworkSegmentedControl(
                    options = listOf(
                        HandworkSegmentOption(
                            value = ClipPaletteSubTab.MAC,
                            title = "电脑",
                            count = macClips.size,
                            icon = Icons.Outlined.LaptopMac,
                        ),
                        HandworkSegmentOption(
                            value = ClipPaletteSubTab.PHONE,
                            title = "手机",
                            count = phoneClips.size,
                            icon = Icons.Outlined.PhoneAndroid,
                        ),
                        HandworkSegmentOption(
                            value = ClipPaletteSubTab.SNIPPETS,
                            title = "常用片段",
                            count = snippetTotalForTab,
                            icon = Icons.Outlined.Bookmarks,
                        ),
                    ),
                    selectedValue = selectedSubTab,
                    onSelect = { selectedSubTab = it },
                )

                HandworkSearchField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = "搜索剪贴板文本、链接、色值或常用片段…",
                )
            }
        }

        // 3. 分栏内容列表区
        when (selectedSubTab) {
            ClipPaletteSubTab.MAC -> {
                if (macClips.isEmpty()) {
                    item(key = "mac_empty_state") {
                        HandworkCard {
                            if (normalizedQuery.isNotEmpty()) {
                                HandworkEmptyState(
                                    icon = Icons.Outlined.Search,
                                    title = "未找到匹配的电脑剪贴板",
                                    detail = "没有包含「${searchQuery.trim()}」的电脑剪贴板记录，可清空搜索词查看全部条目。",
                                    actionTitle = "清空搜索",
                                    onAction = { searchQuery = "" },
                                )
                            } else {
                                HandworkEmptyState(
                                    icon = Icons.Outlined.LaptopMac,
                                    title = "暂无电脑端同步的剪贴板",
                                    detail = "与已绑定电脑处于同一局域网时，电脑复制的文字、网页链接、色值、代码与图片会自动同步至此。",
                                    actionTitle = "立即同步剪贴板",
                                    onAction = {
                                        scope.launch { workspace.syncClipboardNow(silent = false) }
                                    },
                                )
                            }
                        }
                    }
                } else {
                    items(items = macClips, key = { "mac_${it.id}" }) { clip ->
                        SemanticClipEntryCard(
                            entry = clip,
                            workspace = workspace,
                            isDownloadingMedia = loadingMediaClipId == clip.id,
                            onCopyEntry = {
                                scope.launch {
                                    val outcome = workspace.quickUseClipEntry(clip, preferDirectInsert = false)
                                    workspace.postToast(outcome.feedbackMessage)
                                }
                            },
                            onCopyPlainText = { textToCopy, toastLabel ->
                                workspace.quickUsePlainText(textToCopy, preferDirectInsert = false)
                                workspace.postToast(toastLabel)
                            },
                            onSaveAsNote = {
                                workspace.saveClipTextAsNote(clip.text.orEmpty(), clip.deviceName)
                            },
                            onOpenWebLink = { url ->
                                openUrlInBrowser(context, url) { errMsg ->
                                    workspace.postToast(errMsg)
                                }
                            },
                            onPreviewMedia = {
                                if (loadingMediaClipId != null) return@SemanticClipEntryCard
                                scope.launch {
                                    loadingMediaClipId = clip.id
                                    val localFile = try {
                                        workspace.ensureClipboardMediaDownloaded(clip)
                                    } finally {
                                        loadingMediaClipId = null
                                    }
                                    if (localFile == null || !localFile.exists()) {
                                        workspace.postToast("尚未获取到原媒体文件，请确认已连接电脑")
                                        return@launch
                                    }
                                    if (clip.kind.equals(SyncClipEntry.KIND_VIDEO, ignoreCase = true)) {
                                        workspace.openTransferredFile(
                                            context = context,
                                            savedPath = localFile.absolutePath,
                                            fileName = clip.mediaFileName ?: localFile.name,
                                        )
                                    } else {
                                        lightboxTarget = ClipLightboxTarget(
                                            file = localFile,
                                            title = clip.mediaFileName ?: "${clip.deviceName} · 剪贴板图片",
                                        )
                                    }
                                }
                            },
                        )
                    }
                }
            }

            ClipPaletteSubTab.PHONE -> {
                if (phoneClips.isEmpty()) {
                    item(key = "phone_empty_state") {
                        HandworkCard {
                            if (normalizedQuery.isNotEmpty()) {
                                HandworkEmptyState(
                                    icon = Icons.Outlined.Search,
                                    title = "未找到匹配的本机历史",
                                    detail = "没有包含「${searchQuery.trim()}」的手机剪贴板记录。",
                                    actionTitle = "清空搜索",
                                    onAction = { searchQuery = "" },
                                )
                            } else {
                                HandworkEmptyState(
                                    icon = Icons.Outlined.PhoneAndroid,
                                    title = "暂无手机剪贴板投送记录",
                                    detail = "在手机上复制任意文本、链接或图片后，点击上方「投送本机剪贴板」即可秒速同步到电脑并留存历史。",
                                    actionTitle = "投送本机剪贴板",
                                    onAction = {
                                        workspace.pushCurrentSystemClipboard(silent = false)
                                    },
                                )
                            }
                        }
                    }
                } else {
                    items(items = phoneClips, key = { "phone_${it.id}" }) { clip ->
                        SemanticClipEntryCard(
                            entry = clip,
                            workspace = workspace,
                            isDownloadingMedia = loadingMediaClipId == clip.id,
                            onCopyEntry = {
                                scope.launch {
                                    val outcome = workspace.quickUseClipEntry(clip, preferDirectInsert = false)
                                    workspace.postToast(outcome.feedbackMessage)
                                }
                            },
                            onCopyPlainText = { textToCopy, toastLabel ->
                                workspace.quickUsePlainText(textToCopy, preferDirectInsert = false)
                                workspace.postToast(toastLabel)
                            },
                            onSaveAsNote = {
                                workspace.saveClipTextAsNote(clip.text.orEmpty(), clip.deviceName)
                            },
                            onOpenWebLink = { url ->
                                openUrlInBrowser(context, url) { errMsg ->
                                    workspace.postToast(errMsg)
                                }
                            },
                            onPreviewMedia = {
                                if (loadingMediaClipId != null) return@SemanticClipEntryCard
                                scope.launch {
                                    loadingMediaClipId = clip.id
                                    val localFile = try {
                                        workspace.ensureClipboardMediaDownloaded(clip)
                                    } finally {
                                        loadingMediaClipId = null
                                    }
                                    if (localFile == null || !localFile.exists()) {
                                        workspace.postToast("本地原媒体文件不存在")
                                        return@launch
                                    }
                                    if (clip.kind.equals(SyncClipEntry.KIND_VIDEO, ignoreCase = true)) {
                                        workspace.openTransferredFile(
                                            context = context,
                                            savedPath = localFile.absolutePath,
                                            fileName = clip.mediaFileName ?: localFile.name,
                                        )
                                    } else {
                                        lightboxTarget = ClipLightboxTarget(
                                            file = localFile,
                                            title = clip.mediaFileName ?: "本机剪贴板图片",
                                        )
                                    }
                                }
                            },
                        )
                    }
                }
            }

            ClipPaletteSubTab.SNIPPETS -> {
                if (!config.syncSnippets) {
                    item(key = "snippets_disabled_state") {
                        HandworkCard {
                            HandworkEmptyState(
                                icon = Icons.Outlined.Bookmarks,
                                title = "电脑端未开启常用片段同步",
                                detail = "请在电脑端 Puar「设置 → 剪贴板 → 手机剪贴板互通」中勾选同步常用片段，即可在手机与悬浮速贴球中随时调用。",
                                actionTitle = "重新检查状态",
                                onAction = {
                                    scope.launch { workspace.syncClipboardNow(silent = false) }
                                },
                            )
                        }
                    }
                } else {
                    if (snippetGroups.isNotEmpty()) {
                        item(key = "snippet_group_pills") {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                HandworkFilterPill(
                                    label = "全部",
                                    selected = selectedGroupId == null,
                                    count = snippets.size,
                                    selectedFill = hw.snippetTint,
                                    selectedInk = hw.snippetInk,
                                    onClick = { selectedGroupId = null },
                                )
                                snippetGroups.forEach { group ->
                                    val groupCount = snippets.count { it.groupId == group.id }
                                    HandworkFilterPill(
                                        label = group.name,
                                        selected = selectedGroupId == group.id,
                                        count = groupCount,
                                        dotColor = hw.snippetInk,
                                        selectedFill = hw.snippetTint,
                                        selectedInk = hw.snippetInk,
                                        onClick = {
                                            selectedGroupId = if (selectedGroupId == group.id) null else group.id
                                        },
                                    )
                                }
                            }
                        }
                    }

                    if (filteredSnippets.isEmpty()) {
                        item(key = "snippets_empty_state") {
                            HandworkCard {
                                if (normalizedQuery.isNotEmpty() || selectedGroupId != null) {
                                    HandworkEmptyState(
                                        icon = Icons.Outlined.Search,
                                        title = "当前筛选下暂无常用片段",
                                        detail = "可尝试切换到全部分组，或清空上方搜索关键词查看所有同步片段。",
                                        actionTitle = "重置筛选条件",
                                        onAction = {
                                            searchQuery = ""
                                            selectedGroupId = null
                                        },
                                    )
                                } else {
                                    HandworkEmptyState(
                                        icon = Icons.Outlined.Bookmarks,
                                        title = "暂无电脑端常用片段",
                                        detail = "在电脑端 Puar 添加常用回复、命令、收货地址或代码模板后，将自动同步至此。",
                                        actionTitle = "立即同步片段",
                                        onAction = {
                                            scope.launch { workspace.syncClipboardNow(silent = false) }
                                        },
                                    )
                                }
                            }
                        }
                    } else {
                        items(items = filteredSnippets, key = { "snip_${it.id}" }) { snippet ->
                            HandworkSnippetBookmarkCard(
                                snippet = snippet,
                                onCopy = {
                                    workspace.quickUsePlainText(snippet.text, preferDirectInsert = false)
                                    workspace.postToast("已复制常用片段「${snippet.name}」")
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    // 底部「速贴与保活设置」精美模态抽屉
    if (showSettingsSheet) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showSettingsSheet = false },
            sheetState = sheetState,
            containerColor = hw.canvas,
            tonalElevation = 0.dp,
        ) {
            QuickPasteSettingsSheetContent(
                bgEnabled = bgEnabled,
                hasNotifPermission = hasNotifPermission,
                bubbleActive = bubbleActive,
                canDrawOverlay = canDrawOverlay,
                a11yActive = a11yActive,
                onToggleBackgroundService = { checked ->
                    if (checked && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotifPermission) {
                        notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } else {
                        workspace.setBackgroundServiceEnabled(checked)
                    }
                },
                onOpenAppNotificationSettings = {
                    openAppNotificationSettings(context)
                },
                onToggleFloatingBubble = { checked ->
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
                onRequestOverlayPermission = {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:${context.packageName}"),
                    )
                    overlaySettingLauncher.launch(intent)
                },
                onPreviewOverlayPanel = {
                    if (!FloatingQuickPasteManager.canDrawOverlays(context)) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:${context.packageName}"),
                        )
                        overlaySettingLauncher.launch(intent)
                    } else {
                        showSettingsSheet = false
                        if (!bubbleEnabled) {
                            workspace.setFloatingBubbleEnabled(true)
                        }
                        workspace.floatingOverlay.showPanel()
                    }
                },
                onOpenAccessibilitySettings = {
                    runCatching {
                        context.startActivity(
                            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }.onFailure {
                        workspace.postToast("无法打开系统无障碍设置，请在系统设置中手动进入")
                    }
                },
                onClose = { showSettingsSheet = false },
            )
        }
    }

    // 全屏高清双指缩放原图灯箱
    lightboxTarget?.let { target ->
        HandworkFullscreenImageViewer(
            imageFile = target.file,
            title = target.title,
            onShare = {
                workspace.shareTransferredFile(
                    context = context,
                    savedPath = target.file.absolutePath,
                    fileName = target.file.name,
                )
            },
            onDismiss = { lightboxTarget = null },
        )
    }
}

/**
 * 黄金首屏紧凑「跨端剪贴板控制台卡片」：
 * 第一行展示电脑端主控策略微胶囊 + 后台/速贴球运行状态绿点胶囊 + 右侧双向同步刷新图标按钮；
 * 第二行并排展示「投送本机剪贴板」主按钮与「速贴与保活设置」次按钮。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CompactClipboardConsoleCard(
    config: ClipboardSyncConfig,
    bgEnabled: Boolean,
    bubbleActive: Boolean,
    a11yActive: Boolean,
    isSyncing: Boolean,
    onSyncNow: () -> Unit,
    onPushLocalClipboard: () -> Unit,
    onOpenSettings: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    val enabledTypeLabels = remember(config) {
        buildList {
            if (config.syncText) add("文本")
            if (config.syncImage) add("图片")
            if (config.syncVideo) add("视频")
        }
    }

    val runtimeStatusLabel = when {
        bubbleActive && a11yActive -> "速贴直填运行中"
        bubbleActive -> "悬浮速贴已就绪"
        bgEnabled -> "后台保活中"
        else -> "按需同步"
    }
    val isRuntimeActive = bubbleActive || bgEnabled

    HandworkCard(
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
    ) {
        // 第一行：策略与运行状态微胶囊 + 右侧双向同步刷新图标按钮
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            FlowRow(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                HandworkBadge(
                    text = "上限 ${config.normalizedMaxCount} 条",
                    tone = HandworkTone.NEUTRAL,
                )

                if (!config.enabled || enabledTypeLabels.isEmpty()) {
                    HandworkBadge(
                        text = "电脑端已暂停同步",
                        tone = HandworkTone.WARNING,
                    )
                } else {
                    HandworkBadge(
                        text = enabledTypeLabels.joinToString("/"),
                        tone = HandworkTone.ACCENT,
                    )
                }

                // 运行状态绿点微胶囊
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (isRuntimeActive) hw.softAccent else hw.subtleSurface)
                        .clickable(role = Role.Button, onClick = onOpenSettings)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.5.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(5.5.dp)
                            .clip(CircleShape)
                            .background(if (isRuntimeActive) hw.onlineGreen else hw.textTertiary),
                    )
                    Text(
                        text = runtimeStatusLabel,
                        color = if (isRuntimeActive) hw.inkAccent else hw.textSecondary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                    )
                }
            }

            Spacer(Modifier.width(8.dp))

            if (isSyncing) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(hw.softAccent)
                        .border(0.8.dp, hw.accent.copy(alpha = 0.28f), RoundedCornerShape(9.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 1.9.dp,
                        color = hw.accent,
                    )
                }
            } else {
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Sync,
                    contentDescription = "双向同步剪贴板",
                    active = true,
                    size = 34.dp,
                    onClick = onSyncNow,
                )
            }
        }

        Spacer(Modifier.height(10.dp))

        // 第二行：主按钮「投送本机剪贴板」与次按钮「速贴与保活设置」并排
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkPrimaryButton(
                text = "投送本机剪贴板",
                icon = Icons.Outlined.ContentPasteGo,
                onClick = onPushLocalClipboard,
                modifier = Modifier.weight(1.12f),
            )
            HandworkSecondaryButton(
                text = "速贴与保活设置",
                icon = Icons.Outlined.Tune,
                tintAccent = isRuntimeActive,
                onClick = onOpenSettings,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/**
 * 底部「速贴与保活设置」抽屉内容：
 * 集中管理轻量前台保活服务、边缘吸附悬浮速贴球、无障碍焦点输入框直填引导与通知栏「Puar 速贴」快捷磁贴说明。
 */
@Composable
private fun QuickPasteSettingsSheetContent(
    bgEnabled: Boolean,
    hasNotifPermission: Boolean,
    bubbleActive: Boolean,
    canDrawOverlay: Boolean,
    a11yActive: Boolean,
    onToggleBackgroundService: (Boolean) -> Unit,
    onOpenAppNotificationSettings: () -> Unit,
    onToggleFloatingBubble: (Boolean) -> Unit,
    onRequestOverlayPermission: () -> Unit,
    onPreviewOverlayPanel: () -> Unit,
    onOpenAccessibilitySettings: () -> Unit,
    onClose: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 20.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        HandworkSectionHeader(
            title = "速贴与保活设置",
            subtitle = "管理跨端后台常驻同步、双层微光悬浮速贴球与光标直填辅助",
            trailing = {
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Close,
                    contentDescription = "关闭设置面板",
                    onClick = onClose,
                )
            },
        )

        Spacer(Modifier.height(2.dp))

        // 1. 轻量前台保活服务开关（含 Android 13+ 通知权限引导）
        HandworkCard(contentPadding = PaddingValues(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.NotificationsActive,
                    tone = HandworkTone.ACCENT,
                )
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = "轻量前台保活服务",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        if (bgEnabled) {
                            HandworkBadge(text = "常驻中", tone = HandworkTone.ACCENT, showDot = true)
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "极低功耗 dataSync 常驻连接，切后台自动同步剪贴板，并在通知栏提供一键投送与速贴球开关。",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                    )
                }
                HandworkSwitch(
                    checked = bgEnabled,
                    onCheckedChange = onToggleBackgroundService,
                )
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotifPermission) {
                Spacer(Modifier.height(10.dp))
                HandworkStatusBanner(
                    message = "Android 13+ 需允许通知权限，才能在通知栏展示常驻同步卡片与快捷投送按钮。",
                    tone = HandworkTone.WARNING,
                    actionTitle = "通知设置",
                    onAction = onOpenAppNotificationSettings,
                )
            }
        }

        // 2. 边缘吸附悬浮速贴球开关（含悬浮窗权限引导与「立即展开速贴面板预览」快捷测试按钮）
        HandworkCard(contentPadding = PaddingValues(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.BubbleChart,
                    tone = HandworkTone.ACCENT,
                )
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = "边缘吸附悬浮速贴球",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        if (bubbleActive) {
                            HandworkBadge(text = "已启用", tone = HandworkTone.ACCENT, showDot = true)
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "双层微光胶囊悬浮球，闲置 3 秒自动贴边半透明缩进；在任意应用输入时轻触即可展开跨端速贴面板。",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                    )
                }
                HandworkSwitch(
                    checked = bubbleActive,
                    onCheckedChange = onToggleFloatingBubble,
                )
            }

            if (!canDrawOverlay) {
                Spacer(Modifier.height(10.dp))
                HandworkStatusBanner(
                    message = "需授予「显示在其他应用上层」悬浮窗权限，方可展示全局边缘悬浮速贴球。",
                    tone = HandworkTone.WARNING,
                    actionTitle = "去授权",
                    onAction = onRequestOverlayPermission,
                )
            } else {
                Spacer(Modifier.height(10.dp))
                HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)
                Spacer(Modifier.height(9.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = "悬浮窗权限已就绪，可立即唤出预览效果",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(8.dp))
                    HandworkSecondaryButton(
                        text = "立即展开速贴面板预览",
                        icon = Icons.AutoMirrored.Outlined.OpenInNew,
                        compact = true,
                        tintAccent = true,
                        onClick = onPreviewOverlayPanel,
                    )
                }
            }
        }

        // 3. 无障碍焦点输入框直填引导卡
        HandworkCard(contentPadding = PaddingValues(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.AccessibilityNew,
                    tone = if (a11yActive) HandworkTone.SNIPPET else HandworkTone.INFO,
                )
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = "无障碍焦点输入框直填",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        HandworkBadge(
                            text = if (a11yActive) "已启用" else "未启用",
                            tone = if (a11yActive) HandworkTone.SNIPPET else HandworkTone.NEUTRAL,
                            showDot = a11yActive,
                        )
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = if (a11yActive) {
                            "点击速贴面板中的任意文本或片段，将直接上屏填入微信、备忘录等当前光标输入框，零后台隐私采集。"
                        } else {
                            "开启后点选速贴条目可直接填入当前光标输入框；未开启时自动写入系统剪贴板并提示长按粘贴。"
                        },
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                    )
                }
                HandworkSecondaryButton(
                    text = if (a11yActive) "系统设置" else "去开启",
                    compact = true,
                    tintAccent = !a11yActive,
                    onClick = onOpenAccessibilitySettings,
                )
            }
        }

        // 4. 通知栏下拉「Puar 速贴」快捷磁贴使用说明微卡片
        HandworkCard(
            containerColor = hw.surfaceElevated,
            contentPadding = PaddingValues(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.Widgets,
                    tone = HandworkTone.PURPLE,
                )
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = "控制中心「Puar 速贴」快捷磁贴",
                            color = hw.textPrimary,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        HandworkBadge(
                            text = "免常驻唤起",
                            tone = HandworkTone.PURPLE,
                        )
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "不想常驻悬浮球？下拉系统通知栏控制中心，点击编辑开关并将「Puar 速贴」磁贴拖入面板，即可随时一键呼出跨端速贴。",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                    )
                }
            }
        }
    }
}

/**
 * 桌面端 ClipPalette 同款智能语义剪贴板卡片：
 * 根据 `ClipContentClassifier.classify(entry)` 自动分流渲染颜色色卡、网页链接、代码片段、图文视频媒体与纯文本卡片。
 */
@Composable
private fun SemanticClipEntryCard(
    entry: SyncClipEntry,
    workspace: PuarWorkspaceContainer,
    isDownloadingMedia: Boolean,
    onCopyEntry: () -> Unit,
    onCopyPlainText: (text: String, toastMessage: String) -> Unit,
    onSaveAsNote: () -> Unit,
    onOpenWebLink: (String) -> Unit,
    onPreviewMedia: () -> Unit,
) {
    val semanticKind = remember(entry.id, entry.kind, entry.text) {
        ClipContentClassifier.classify(entry)
    }
    val timeLabel = remember(entry.createdAt) {
        formatSmartRelativeTime(entry.createdAt)
    }

    when (semanticKind) {
        is ClipSemanticKind.ColorSwatch -> {
            ColorSwatchClipCard(
                entry = entry,
                swatchKind = semanticKind,
                timeLabel = timeLabel,
                onCopyHex = {
                    onCopyPlainText(
                        semanticKind.swatch.hexLabel,
                        "已复制 HEX 色值 ${semanticKind.swatch.hexLabel}",
                    )
                },
                onCopyRgb = {
                    onCopyPlainText(
                        semanticKind.swatch.rgbLabel,
                        "已复制 ${semanticKind.swatch.rgbLabel}",
                    )
                },
            )
        }

        is ClipSemanticKind.WebLink -> {
            WebLinkClipCard(
                entry = entry,
                linkKind = semanticKind,
                timeLabel = timeLabel,
                onCopyLink = {
                    onCopyPlainText(semanticKind.url, "链接已复制到系统剪贴板")
                },
                onOpenBrowser = {
                    onOpenWebLink(semanticKind.url)
                },
            )
        }

        is ClipSemanticKind.CodeSnippet -> {
            CodeSnippetClipCard(
                entry = entry,
                codeKind = semanticKind,
                timeLabel = timeLabel,
                onCopyCode = onCopyEntry,
                onSaveAsNote = onSaveAsNote,
            )
        }

        ClipSemanticKind.Image, ClipSemanticKind.Video -> {
            MediaClipCard(
                entry = entry,
                isVideo = semanticKind == ClipSemanticKind.Video,
                mediaDir = workspace.clipboardMediaDir,
                timeLabel = timeLabel,
                isDownloadingMedia = isDownloadingMedia,
                onPreviewMedia = onPreviewMedia,
                onCopyMedia = onCopyEntry,
            )
        }

        ClipSemanticKind.PlainText -> {
            PlainTextClipCard(
                entry = entry,
                timeLabel = timeLabel,
                onCopyText = onCopyEntry,
                onSaveAsNote = onSaveAsNote,
            )
        }
    }
}

/**
 * 1. 颜色色卡语义卡片：
 * 左侧 48x48.dp 真实圆角色块（支持棋盘格透明底），右侧颜色徽章、粗体等宽 HEX、次行 RGB、来源设备与相对时间及复制 HEX/RGB 快捷胶囊。
 */
@Composable
private fun ColorSwatchClipCard(
    entry: SyncClipEntry,
    swatchKind: ClipSemanticKind.ColorSwatch,
    timeLabel: String,
    onCopyHex: () -> Unit,
    onCopyRgb: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val swatch = swatchKind.swatch
    val previewColor = remember(swatch.argbLong) { Color(swatch.argbLong) }

    HandworkCard(
        contentPadding = PaddingValues(14.dp),
        onClick = onCopyHex,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            HandworkCheckerboardSwatch(
                color = previewColor,
                hasTransparency = swatch.hasTransparency,
                modifier = Modifier.size(48.dp),
                cornerRadius = 12.dp,
            )

            Column(modifier = Modifier.weight(1f)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    HandworkBadge(
                        text = "颜色",
                        tone = HandworkTone.PURPLE,
                        showDot = true,
                    )
                    ClipDeviceAndTimeMeta(
                        deviceName = entry.deviceName,
                        timeLabel = timeLabel,
                    )
                }

                Spacer(Modifier.height(5.dp))

                Text(
                    text = swatch.hexLabel,
                    color = hw.textPrimary,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Bold,
                    fontSize = 15.5.sp,
                    maxLines = 1,
                )
                Text(
                    text = swatch.rgbLabel,
                    color = hw.textSecondary,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.sp,
                    maxLines = 1,
                )
            }
        }

        Spacer(Modifier.height(10.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkSecondaryButton(
                text = "复制 HEX",
                icon = Icons.Outlined.ContentCopy,
                compact = true,
                tintAccent = true,
                onClick = onCopyHex,
            )
            Spacer(Modifier.width(8.dp))
            HandworkSecondaryButton(
                text = "复制 RGB",
                compact = true,
                onClick = onCopyRgb,
            )
        }
    }
}

/**
 * 2. 网页链接语义卡片：
 * 靛蓝色调「链接」徽章 + 域名高亮徽章 + 完整 URL 展示 +「复制链接」与「浏览器打开」快捷按钮。
 */
@Composable
private fun WebLinkClipCard(
    entry: SyncClipEntry,
    linkKind: ClipSemanticKind.WebLink,
    timeLabel: String,
    onCopyLink: () -> Unit,
    onOpenBrowser: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val linkBoxShape = RoundedCornerShape(10.dp)

    HandworkCard(
        contentPadding = PaddingValues(14.dp),
        onClick = onCopyLink,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.weight(1f),
            ) {
                HandworkBadge(
                    text = "链接",
                    tone = HandworkTone.LINK,
                    icon = Icons.Outlined.Link,
                )
                HandworkBadge(
                    text = linkKind.host,
                    tone = HandworkTone.INFO,
                )
            }
            Spacer(Modifier.width(6.dp))
            ClipDeviceAndTimeMeta(
                deviceName = entry.deviceName,
                timeLabel = timeLabel,
            )
        }

        Spacer(Modifier.height(9.dp))

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(linkBoxShape)
                .background(hw.linkTint.copy(alpha = if (hw.isDark) 0.48f else 0.62f))
                .border(0.8.dp, hw.linkInk.copy(alpha = 0.20f), linkBoxShape)
                .padding(horizontal = 11.dp, vertical = 9.dp),
        ) {
            Text(
                text = linkKind.url,
                color = hw.linkInk,
                fontSize = 13.5.sp,
                lineHeight = 19.sp,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }

        Spacer(Modifier.height(10.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkSecondaryButton(
                text = "复制链接",
                icon = Icons.Outlined.ContentCopy,
                compact = true,
                tintAccent = true,
                onClick = onCopyLink,
            )
            Spacer(Modifier.width(8.dp))
            HandworkSecondaryButton(
                text = "浏览器打开",
                icon = Icons.AutoMirrored.Outlined.OpenInNew,
                compact = true,
                onClick = onOpenBrowser,
            )
        }
    }
}

/**
 * 3. 代码片段语义卡片：
 * 森绿色调语言提示徽章 + 柔和代码块衬底等宽字体预览 +「复制代码」与「存为笔记」快捷按钮。
 */
@Composable
private fun CodeSnippetClipCard(
    entry: SyncClipEntry,
    codeKind: ClipSemanticKind.CodeSnippet,
    timeLabel: String,
    onCopyCode: () -> Unit,
    onSaveAsNote: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val codeBoxShape = RoundedCornerShape(10.dp)
    val previewCode = remember(entry.text) {
        stripCodeFenceForPreview(entry.text.orEmpty())
    }

    HandworkCard(
        contentPadding = PaddingValues(14.dp),
        onClick = onCopyCode,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            HandworkBadge(
                text = codeKind.languageHint,
                tone = HandworkTone.SNIPPET,
                icon = Icons.Outlined.Code,
            )
            ClipDeviceAndTimeMeta(
                deviceName = entry.deviceName,
                timeLabel = timeLabel,
            )
        }

        Spacer(Modifier.height(9.dp))

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(codeBoxShape)
                .background(if (hw.isDark) Color(0xFF171C1A) else Color(0xFFF3F6F4))
                .border(0.8.dp, hw.snippetInk.copy(alpha = 0.22f), codeBoxShape)
                .padding(horizontal = 11.dp, vertical = 9.dp),
        ) {
            Text(
                text = previewCode,
                color = hw.textPrimary,
                fontFamily = FontFamily.Monospace,
                fontSize = 12.5.sp,
                lineHeight = 18.sp,
                maxLines = 8,
                overflow = TextOverflow.Ellipsis,
            )
        }

        Spacer(Modifier.height(10.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkSecondaryButton(
                text = "复制代码",
                icon = Icons.Outlined.ContentCopy,
                compact = true,
                tintAccent = true,
                onClick = onCopyCode,
            )
            Spacer(Modifier.width(8.dp))
            HandworkSecondaryButton(
                text = "存为笔记",
                icon = Icons.AutoMirrored.Outlined.NoteAdd,
                compact = true,
                onClick = onSaveAsNote,
            )
        }
    }
}

/**
 * 4. 图片 / 视频媒体语义卡片：
 * 暖琥珀色调徽章 + 高清圆角预览图（叠加容量大小胶囊；视频叠加播放标识）+ 点击预览图按需下载原图并打开双指缩放全屏灯箱 +「复制图片到剪贴板」按钮。
 */
@Composable
private fun MediaClipCard(
    entry: SyncClipEntry,
    isVideo: Boolean,
    mediaDir: File,
    timeLabel: String,
    isDownloadingMedia: Boolean,
    onPreviewMedia: () -> Unit,
    onCopyMedia: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val previewShape = RoundedCornerShape(12.dp)

    // 先解码轻量 Base64 缩略图立即上屏，若本地已有高清原图文件则在 IO 线程采样升级预览清晰度
    val inlineThumbBitmap = remember(entry.id, entry.thumbnailBase64) {
        decodeBase64Thumbnail(entry.thumbnailBase64)
    }
    var localHdThumb by remember(entry.id, entry.mediaId) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(entry.id, entry.mediaId, isDownloadingMedia) {
        if (!isVideo) {
            val safeId = entry.mediaId?.takeIf { PuarFormatters.isSafeMediaFileName(it) } ?: return@LaunchedEffect
            val localFile = File(mediaDir, safeId)
            if (localFile.exists() && localFile.length() > 0L) {
                localHdThumb = withContext(Dispatchers.IO) {
                    decodeSampledFileBitmap(localFile, maxSide = 960)
                }
            }
        }
    }

    val displayBitmap = localHdThumb ?: inlineThumbBitmap

    HandworkCard(
        contentPadding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            HandworkBadge(
                text = if (isVideo) "视频" else "图片",
                tone = HandworkTone.IMAGE,
                icon = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
            )
            ClipDeviceAndTimeMeta(
                deviceName = entry.deviceName,
                timeLabel = timeLabel,
            )
        }

        Spacer(Modifier.height(9.dp))

        // 高清圆角预览容器（点击触发按需原图下载并打开全屏缩放灯箱或视频播放）
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(176.dp)
                .clip(previewShape)
                .background(hw.imageTint.copy(alpha = if (hw.isDark) 0.50f else 0.65f))
                .border(0.8.dp, hw.stroke, previewShape)
                .clickable(role = Role.Button, onClick = onPreviewMedia),
            contentAlignment = Alignment.Center,
        ) {
            if (displayBitmap != null) {
                Image(
                    bitmap = displayBitmap.asImageBitmap(),
                    contentDescription = entry.mediaFileName ?: "剪贴板媒体预览",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                        contentDescription = null,
                        tint = hw.imageInk,
                        modifier = Modifier.size(32.dp),
                    )
                    Text(
                        text = if (isVideo) "点击下载并播放视频" else "点击下载并查看高清原图",
                        color = hw.imageInk,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }

            // 视频居中叠加播放标识，下载中叠加加载进度环
            if (isDownloadingMedia) {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(Color(0xB8101413)),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(22.dp),
                        strokeWidth = 2.2.dp,
                        color = Color.White,
                    )
                }
            } else if (isVideo) {
                Box(
                    modifier = Modifier
                        .size(46.dp)
                        .clip(CircleShape)
                        .background(Color(0xAD101413))
                        .border(1.dp, Color.White.copy(alpha = 0.35f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.PlayArrow,
                        contentDescription = "播放视频",
                        tint = Color.White,
                        modifier = Modifier.size(26.dp),
                    )
                }
            }

            // 右下角叠加容量大小与灯箱提示胶囊
            val overlayMetaText = buildString {
                if (entry.mediaSize != null && entry.mediaSize > 0L) {
                    append(PuarFormatters.formatBytes(entry.mediaSize))
                    append(" · ")
                }
                append(if (isVideo) "点击播放" else "点击看原图")
            }
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(10.dp)
                    .clip(CircleShape)
                    .background(Color(0xB2121614))
                    .padding(horizontal = 9.dp, vertical = 4.dp),
            ) {
                Text(
                    text = overlayMetaText,
                    color = Color.White,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                )
            }
        }

        Spacer(Modifier.height(10.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = entry.mediaFileName?.takeIf { it.isNotBlank() }
                    ?: if (isVideo) "剪贴板视频" else "剪贴板图片",
                color = hw.textSecondary,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .padding(end = 8.dp),
            )

            HandworkSecondaryButton(
                text = if (isVideo) "复制媒体到剪贴板" else "复制图片到剪贴板",
                icon = Icons.Outlined.ContentCopy,
                compact = true,
                tintAccent = true,
                onClick = onCopyMedia,
            )
        }
    }
}

/**
 * 5. 纯文本语义卡片：
 * 主题松青色调「文本」徽章 + 来源设备名 + 智能相对时间 + 舒适排版正文 + 紧凑「复制」与「存为笔记」快捷操作。
 */
@Composable
private fun PlainTextClipCard(
    entry: SyncClipEntry,
    timeLabel: String,
    onCopyText: () -> Unit,
    onSaveAsNote: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val bodyText = entry.text?.takeIf { it.isNotBlank() }.orEmpty()

    HandworkCard(
        contentPadding = PaddingValues(14.dp),
        onClick = onCopyText,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            HandworkBadge(
                text = "文本",
                tone = HandworkTone.ACCENT,
            )
            ClipDeviceAndTimeMeta(
                deviceName = entry.deviceName,
                timeLabel = timeLabel,
            )
        }

        Spacer(Modifier.height(8.dp))

        Text(
            text = bodyText,
            color = hw.textPrimary,
            fontSize = 14.sp,
            lineHeight = 20.5.sp,
            maxLines = 6,
            overflow = TextOverflow.Ellipsis,
        )

        Spacer(Modifier.height(10.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = "${bodyText.length} 字符",
                color = hw.textTertiary,
                fontSize = 11.5.sp,
            )

            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "复制",
                    icon = Icons.Outlined.ContentCopy,
                    compact = true,
                    tintAccent = true,
                    onClick = onCopyText,
                )
                HandworkSecondaryButton(
                    text = "存为笔记",
                    icon = Icons.AutoMirrored.Outlined.NoteAdd,
                    compact = true,
                    onClick = onSaveAsNote,
                )
            }
        }
    }
}

/**
 * 常用片段森绿色调（`HandworkTone.SNIPPET`）高质感书签卡片，单击立即复制并轻提示。
 */
@Composable
private fun HandworkSnippetBookmarkCard(
    snippet: SyncSnippet,
    onCopy: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val bodyShape = RoundedCornerShape(10.dp)

    HandworkCard(
        borderColor = hw.snippetInk.copy(alpha = if (hw.isDark) 0.28f else 0.22f),
        contentPadding = PaddingValues(14.dp),
        onClick = onCopy,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
                modifier = Modifier.weight(1f),
            ) {
                HandworkBadge(
                    text = snippet.groupName.ifBlank { "常用片段" },
                    tone = HandworkTone.SNIPPET,
                    icon = Icons.Outlined.BookmarkBorder,
                )
                Text(
                    text = snippet.name,
                    color = hw.textPrimary,
                    fontSize = 14.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            Spacer(Modifier.width(8.dp))

            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(hw.snippetTint)
                    .padding(horizontal = 9.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(
                    imageVector = Icons.Outlined.ContentCopy,
                    contentDescription = "复制常用片段",
                    tint = hw.snippetInk,
                    modifier = Modifier.size(12.5.dp),
                )
                Text(
                    text = "复制",
                    color = hw.snippetInk,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }

        Spacer(Modifier.height(8.dp))

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(bodyShape)
                .background(hw.snippetTint.copy(alpha = if (hw.isDark) 0.36f else 0.55f))
                .border(0.8.dp, hw.snippetInk.copy(alpha = 0.16f), bodyShape)
                .padding(horizontal = 11.dp, vertical = 9.dp),
        ) {
            Text(
                text = snippet.text,
                color = hw.textPrimary,
                fontSize = 13.5.sp,
                lineHeight = 19.5.sp,
                maxLines = 5,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/**
 * 卡片右上角来源设备名与智能相对时间元信息标签。
 */
@Composable
private fun ClipDeviceAndTimeMeta(
    deviceName: String,
    timeLabel: String,
) {
    val hw = LocalHandworkColors.current
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = deviceName.ifBlank { "跨端设备" },
            color = hw.textSecondary,
            fontSize = 11.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = "·",
            color = hw.textTertiary,
            fontSize = 11.5.sp,
        )
        Text(
            text = timeLabel,
            color = hw.textTertiary,
            fontSize = 11.5.sp,
            maxLines = 1,
        )
    }
}

/**
 * 判断剪贴板条目是否命中搜索关键词（支持匹配原文本、色卡 HEX/RGB 及媒体文件名）。
 */
private fun matchesClipSearch(entry: SyncClipEntry, normalizedQuery: String): Boolean {
    if (normalizedQuery.isEmpty()) return true
    if (entry.text.orEmpty().lowercase(Locale.ROOT).contains(normalizedQuery)) return true
    if (entry.mediaFileName.orEmpty().lowercase(Locale.ROOT).contains(normalizedQuery)) return true
    if (entry.deviceName.lowercase(Locale.ROOT).contains(normalizedQuery)) return true
    val kind = ClipContentClassifier.classify(entry)
    if (kind is ClipSemanticKind.ColorSwatch) {
        if (kind.swatch.hexLabel.lowercase(Locale.ROOT).contains(normalizedQuery)) return true
        if (kind.swatch.rgbLabel.lowercase(Locale.ROOT).contains(normalizedQuery)) return true
    }
    return false
}

/**
 * 智能相对时间格式化（刚刚 / N 分钟前 / HH:mm / MM-dd）。
 */
private fun formatSmartRelativeTime(timestampMillis: Long): String {
    if (timestampMillis <= 0L) return "刚刚"
    val now = System.currentTimeMillis()
    val diffMillis = (now - timestampMillis).coerceAtLeast(0L)
    val diffMinutes = diffMillis / 60_000L

    if (diffMillis < 60_000L) return "刚刚"
    if (diffMinutes < 60L) return "${diffMinutes} 分钟前"

    val nowCal = Calendar.getInstance()
    val targetCal = Calendar.getInstance().apply { timeInMillis = timestampMillis }
    val sameYear = nowCal.get(Calendar.YEAR) == targetCal.get(Calendar.YEAR)
    val sameDay = sameYear && nowCal.get(Calendar.DAY_OF_YEAR) == targetCal.get(Calendar.DAY_OF_YEAR)

    return when {
        sameDay -> SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(timestampMillis))
        sameYear -> SimpleDateFormat("MM-dd", Locale.getDefault()).format(Date(timestampMillis))
        else -> SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).format(Date(timestampMillis))
    }
}

/**
 * 代码预览去除首尾 Markdown 围栏标记，保持卡片排版整洁。
 */
private fun stripCodeFenceForPreview(rawCode: String): String {
    val trimmed = rawCode.trim()
    if (!trimmed.startsWith("```") || !trimmed.endsWith("```")) return trimmed
    val lines = trimmed.lines()
    if (lines.size < 2) return trimmed
    return lines.subList(1, lines.lastIndex).joinToString("\n").ifBlank { trimmed }
}

/**
 * 安全解码 Base64 缩略图为 Bitmap。
 */
private fun decodeBase64Thumbnail(rawBase64: String?): Bitmap? {
    val clean = rawBase64?.takeIf { it.isNotBlank() } ?: return null
    return runCatching {
        val bytes = Base64.decode(clean, Base64.DEFAULT)
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }.getOrNull()
}

/**
 * 按目标最大边长采样解码本地原图，避免超大图占用过多内存。
 */
private fun decodeSampledFileBitmap(file: File, maxSide: Int): Bitmap? {
    return runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (bounds.outWidth / sample > maxSide || bounds.outHeight / sample > maxSide) {
            sample *= 2
        }
        BitmapFactory.decodeFile(
            file.absolutePath,
            BitmapFactory.Options().apply { inSampleSize = sample },
        )
    }.getOrNull()
}

/**
 * 检查 Android 13+ 通知权限是否已授予（低版本系统默认视为已具备通知展示权限）。
 */
private fun checkNotificationPermissionGranted(context: android.content.Context): Boolean {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    } else {
        true
    }
}

/**
 * 跳转当前应用的系统通知权限详情页。
 */
private fun openAppNotificationSettings(context: android.content.Context) {
    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        }
    } else {
        Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:${context.packageName}"),
        )
    }
    runCatching {
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/**
 * 使用外部浏览器打开指定 URL 链接。
 */
private fun openUrlInBrowser(
    context: android.content.Context,
    url: String,
    onError: (String) -> Unit,
) {
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }.onFailure {
        onError("无法调用系统浏览器打开该链接")
    }
}
