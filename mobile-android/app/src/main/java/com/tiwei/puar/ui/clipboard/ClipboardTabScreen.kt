package com.tiwei.puar.ui.clipboard

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import android.util.LruCache
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Bookmarks
import androidx.compose.material.icons.outlined.BubbleChart
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPasteGo
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.tiwei.puar.clipboard.ClipContentClassifier
import com.tiwei.puar.clipboard.ClipSemanticKind
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.service.FloatingQuickPasteManager
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCheckerboardSwatch
import com.tiwei.puar.ui.components.HandworkCompactSearchField
import com.tiwei.puar.ui.components.HandworkFilterPill
import com.tiwei.puar.ui.components.HandworkFullscreenImageViewer
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkHeaderIconButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSegmentOption
import com.tiwei.puar.ui.components.HandworkSegmentedControl
import com.tiwei.puar.ui.components.HandworkTabHeader
import com.tiwei.puar.ui.components.TransferIncomingFloatStrip
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * 剪贴板来源分段枚举：电脑 / 手机 / 常用片段。
 */
private enum class ClipPaletteSubTab {
    MAC,
    PHONE,
    SNIPPETS,
}

/**
 * 全屏高清原图灯箱目标模型。
 */
private data class ClipLightboxTarget(
    val file: File,
    val title: String,
)

/**
 * 剪贴板高清原图内存缓存（上限约 24MB，避免列表滑动重复解码闪烁）。
 */
private object ClipImageMemoryCache {
    private val cache = object : LruCache<String, Bitmap>(24 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int = (value.byteCount / 1024).coerceAtLeast(1)
    }

    fun get(key: String): Bitmap? = cache.get(key)

    fun put(key: String, bitmap: Bitmap) {
        cache.put(key, bitmap)
    }
}

/** 限制并发从局域网拉取高清原图的协程数，避免瞬间发起过多连接。 */
private val clipImageDownloadSemaphore = Semaphore(3)

/**
 * Puar 消费级极简剪贴板页面（对标 Paste / Maccy / Raycast，85%+ 屏效给内容卡片）：
 * - 极简顶栏（大标题 + 一键投送当前剪贴板 + 无感快传入口 + 设置入口）；
 * - 单行来源分段（电脑 / 手机 / 常用片段）+ 44dp 全圆角无边框搜索栏；
 * - 单击文本/代码/链接/色卡/常用片段直接复制并轻触感提示，点击图片/视频全屏预览；
 * - 电脑同步图片自动在局域网后台静默拉取高清原图并高分辨率解码展示，清晰锐利可读；
 * - 每张卡片右上角极轻 `···` 更多菜单（同时支持长按呼出）：复制、复制 RGB、浏览器打开、存为笔记、发送到电脑、删除。
 */
@Composable
fun ClipboardTabScreen(
    workspace: PuarWorkspaceContainer,
    onOpenSettings: () -> Unit,
    onRequestPairSheet: () -> Unit,
    pendingTransferCount: Int = 0,
    activeTransferJobCount: Int = 0,
    onOpenTransfer: () -> Unit = {},
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    val connectionState by workspace.connectionState.collectAsState()
    val config by workspace.clipboardConfig.collectAsState()
    val allClips by workspace.allClipEntries.collectAsState()
    val snippetGroups by workspace.snippetGroups.collectAsState()
    val snippets by workspace.snippets.collectAsState()
    val bubbleEnabled by workspace.floatingBubbleEnabled.collectAsState()

    var selectedSubTab by rememberSaveable { mutableStateOf(ClipPaletteSubTab.MAC) }
    var searchQuery by remember { mutableStateOf("") }
    var selectedGroupId by remember { mutableStateOf<String?>(null) }
    var lightboxTarget by remember { mutableStateOf<ClipLightboxTarget?>(null) }
    var loadingMediaClipId by remember { mutableStateOf<String?>(null) }
    var dismissedBubbleHint by rememberSaveable { mutableStateOf(false) }

    var canDrawOverlay by remember { mutableStateOf(FloatingQuickPasteManager.canDrawOverlays(context)) }
    DisposableEffect(lifecycleOwner, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                canDrawOverlay = FloatingQuickPasteManager.canDrawOverlays(context)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val bubbleActive = bubbleEnabled && canDrawOverlay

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

    val showUnpairedNotice = connectionState is PuarConnectionState.Unpaired ||
        connectionState is PuarConnectionState.AuthRevoked
    val showDisabledNotice = !showUnpairedNotice && !config.enabled

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
    ) {
        // 1. 极简原生顶栏：「剪贴板」 + 一键投送当前剪贴板 + 无感快传入口 + 设置
        HandworkTabHeader(
            title = "剪贴板",
            connectionState = connectionState,
            onOpenSettings = onOpenSettings,
            pendingTransferCount = pendingTransferCount,
            hasActiveTransfer = activeTransferJobCount > 0,
            onOpenTransfer = onOpenTransfer,
            actions = {
                HandworkHeaderIconButton(
                    icon = Icons.Outlined.ContentPasteGo,
                    contentDescription = "投送当前剪贴板到电脑",
                    tint = hw.inkAccent,
                    onClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        workspace.pushCurrentSystemClipboard(silent = false)
                    },
                )
            },
        )

        // 2. 紧凑头部：单行来源分段 + 紧贴下方的 44dp 全圆角无边框搜索栏
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            TransferIncomingFloatStrip(
                pendingOutboxCount = pendingTransferCount,
                activeJobCount = activeTransferJobCount,
                onOpenTransfer = onOpenTransfer,
            )

            HandworkSegmentedControl(
                options = listOf(
                    HandworkSegmentOption(
                        value = ClipPaletteSubTab.MAC,
                        title = "电脑",
                        count = macClips.size,
                    ),
                    HandworkSegmentOption(
                        value = ClipPaletteSubTab.PHONE,
                        title = "手机",
                        count = phoneClips.size,
                    ),
                    HandworkSegmentOption(
                        value = ClipPaletteSubTab.SNIPPETS,
                        title = "常用片段",
                        count = snippetTotalForTab,
                    ),
                ),
                selectedValue = selectedSubTab,
                onSelect = { selectedSubTab = it },
            )

            HandworkCompactSearchField(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                placeholder = "搜索文字、链接、色值或常用片段…",
            )
        }

        // 3. 主体卡片流（20dp 无框浮卡，间距 10dp）
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(start = 16.dp, top = 10.dp, end = 16.dp, bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 条件性单行 40dp 轻提示：仅未绑定 / 信任变更 / 电脑端未开启时出现
            if (showUnpairedNotice) {
                item(key = "clip_unpaired_notice") {
                    ClipboardInlineNoticeBar(
                        message = if (connectionState is PuarConnectionState.AuthRevoked) {
                            "电脑信任已变更，重新扫码即可恢复剪贴板互通"
                        } else {
                            "未绑定电脑，绑定后自动双向同步剪贴板"
                        },
                        actionLabel = "去绑定",
                        isWarning = connectionState is PuarConnectionState.AuthRevoked,
                        onClick = onRequestPairSheet,
                    )
                }
            } else if (showDisabledNotice) {
                item(key = "clip_disabled_notice") {
                    ClipboardInlineNoticeBar(
                        message = "电脑端未开启跨端剪贴板同步，请在 Mac 端设置开启",
                        actionLabel = "查看设置",
                        isWarning = true,
                        onClick = onOpenSettings,
                    )
                }
            }

            when (selectedSubTab) {
                ClipPaletteSubTab.MAC, ClipPaletteSubTab.PHONE -> {
                    val isMacTab = selectedSubTab == ClipPaletteSubTab.MAC
                    val entries = if (isMacTab) macClips else phoneClips
                    if (entries.isEmpty()) {
                        item(key = if (isMacTab) "mac_empty" else "phone_empty") {
                            ClipboardCleanEmptyState(
                                icon = if (normalizedQuery.isNotEmpty()) {
                                    Icons.Outlined.Search
                                } else if (isMacTab) {
                                    Icons.Outlined.LaptopMac
                                } else {
                                    Icons.Outlined.PhoneAndroid
                                },
                                title = when {
                                    normalizedQuery.isNotEmpty() -> "没有匹配的剪贴板记录"
                                    isMacTab -> "暂无电脑同步的剪贴板"
                                    else -> "暂无手机剪贴板记录"
                                },
                                subtitle = when {
                                    normalizedQuery.isNotEmpty() -> "试试换个关键词，或清空搜索查看全部。"
                                    isMacTab -> "同局域网连接后，电脑复制的文本、代码、色值、链接与图片会自动同步至此。"
                                    else -> "点击右上角投送图标，可将手机当前系统剪贴板秒传电脑。"
                                },
                                actionTitle = if (normalizedQuery.isNotEmpty()) {
                                    "清空搜索"
                                } else if (isMacTab) {
                                    "同步一次"
                                } else {
                                    "投送当前剪贴板"
                                },
                                onAction = {
                                    if (normalizedQuery.isNotEmpty()) {
                                        searchQuery = ""
                                    } else if (isMacTab) {
                                        scope.launch { workspace.syncClipboardNow(silent = false) }
                                    } else {
                                        workspace.pushCurrentSystemClipboard(silent = false)
                                    }
                                },
                            )
                        }
                    } else {
                        items(items = entries, key = { "${it.origin}_${it.id}" }) { clip ->
                            DirectUseClipCard(
                                entry = clip,
                                workspace = workspace,
                                isDownloadingMedia = loadingMediaClipId == clip.id,
                                onCopyEntry = {
                                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    scope.launch {
                                        val outcome = workspace.quickUseClipEntry(clip, preferDirectInsert = false)
                                        workspace.postToast(outcome.feedbackMessage)
                                    }
                                },
                                onCopyPlainText = { textToCopy, toastLabel ->
                                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    workspace.quickUsePlainText(textToCopy, preferDirectInsert = false)
                                    workspace.postToast(toastLabel)
                                },
                                onSaveAsNote = {
                                    workspace.saveClipTextAsNote(clip.text.orEmpty(), clip.deviceName)
                                },
                                onSendToComputer = { text ->
                                    workspace.sendQuickTextToComputer(text)
                                },
                                onOpenWebLink = { url ->
                                    openUrlInBrowser(context, url) { errMsg ->
                                        workspace.postToast(errMsg)
                                    }
                                },
                                onPreviewMedia = {
                                    if (loadingMediaClipId != null) return@DirectUseClipCard
                                    scope.launch {
                                        loadingMediaClipId = clip.id
                                        val localFile = try {
                                            workspace.ensureClipboardMediaDownloaded(clip)
                                        } finally {
                                            loadingMediaClipId = null
                                        }
                                        if (localFile == null || !localFile.exists()) {
                                            workspace.postToast("未获取到原文件，请确认已连接电脑")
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
                                onDeleteEntry = {
                                    workspace.deleteClipEntry(clip.id)
                                },
                            )
                        }
                    }
                }

                ClipPaletteSubTab.SNIPPETS -> {
                    if (!config.syncSnippets) {
                        item(key = "snippets_off") {
                            ClipboardCleanEmptyState(
                                icon = Icons.Outlined.Bookmarks,
                                title = "电脑端未开启常用片段同步",
                                subtitle = "在 Mac 端 Puar 剪贴板设置中勾选同步常用片段后，即可在此随点随用。",
                                actionTitle = "重新同步检查",
                                onAction = { scope.launch { workspace.syncClipboardNow(silent = false) } },
                            )
                        }
                    } else {
                        if (snippetGroups.isNotEmpty()) {
                            item(key = "snippet_group_filter_row") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .horizontalScroll(rememberScrollState()),
                                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    HandworkFilterPill(
                                        label = "全部",
                                        selected = selectedGroupId == null,
                                        selectedFill = hw.snippetTint,
                                        selectedInk = hw.snippetInk,
                                        onClick = { selectedGroupId = null },
                                    )
                                    snippetGroups.forEach { group ->
                                        HandworkFilterPill(
                                            label = group.name,
                                            selected = selectedGroupId == group.id,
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
                            item(key = "snippets_empty") {
                                ClipboardCleanEmptyState(
                                    icon = if (normalizedQuery.isNotEmpty()) Icons.Outlined.Search else Icons.Outlined.Bookmarks,
                                    title = if (normalizedQuery.isNotEmpty() || selectedGroupId != null) {
                                        "当前筛选下暂无常用片段"
                                    } else {
                                        "暂无电脑端常用片段"
                                    },
                                    subtitle = if (normalizedQuery.isNotEmpty() || selectedGroupId != null) {
                                        "可切换到全部分组或清空搜索关键词。"
                                    } else {
                                        "在 Mac 端添加常用回复、命令或地址模板后，会自动同步至此。"
                                    },
                                    actionTitle = if (normalizedQuery.isNotEmpty() || selectedGroupId != null) {
                                        "重置筛选"
                                    } else {
                                        "同步片段"
                                    },
                                    onAction = {
                                        if (normalizedQuery.isNotEmpty() || selectedGroupId != null) {
                                            searchQuery = ""
                                            selectedGroupId = null
                                        } else {
                                            scope.launch { workspace.syncClipboardNow(silent = false) }
                                        }
                                    },
                                )
                            }
                        } else {
                            items(items = filteredSnippets, key = { "snip_${it.id}" }) { snippet ->
                                CleanSnippetItemCard(
                                    snippet = snippet,
                                    onClickCopy = {
                                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        workspace.quickUsePlainText(snippet.text, preferDirectInsert = false)
                                        workspace.postToast("已复制「${snippet.name}」")
                                    },
                                    onSaveAsNote = {
                                        workspace.saveClipTextAsNote(snippet.text, "常用片段 · ${snippet.name}")
                                    },
                                    onSendToComputer = {
                                        workspace.sendQuickTextToComputer(snippet.text)
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // 列表最底部极克制、可关闭的悬浮速贴球轻引导条（仅未开启悬浮球时出现，绝不放顶部）
            if (!bubbleActive && !dismissedBubbleHint) {
                item(key = "bottom_floating_bubble_hint") {
                    val hintShape = RoundedCornerShape(18.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 6.dp)
                            .shadow(
                                elevation = if (hw.isDark) 0.dp else 1.5.dp,
                                shape = hintShape,
                                ambientColor = Color.Black.copy(alpha = 0.04f),
                                spotColor = Color.Black.copy(alpha = 0.04f),
                            )
                            .clip(hintShape)
                            .background(hw.surface)
                            .let { mod ->
                                if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.055f), hintShape) else mod
                            }
                            .clickable(role = Role.Button, onClick = onOpenSettings)
                            .padding(start = 14.dp, end = 8.dp, top = 11.dp, bottom = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.BubbleChart,
                            contentDescription = null,
                            tint = hw.inkAccent,
                            modifier = Modifier.size(16.dp),
                        )
                        Text(
                            text = "想在其他 App 一键速贴？去设置开启悬浮球 →",
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Close,
                            contentDescription = "关闭引导提示",
                            size = 26.dp,
                            onClick = { dismissedBubbleHint = true },
                        )
                    }
                }
            }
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
 * 顶部条件性 40dp 单行轻提示条。
 */
@Composable
private fun ClipboardInlineNoticeBar(
    message: String,
    actionLabel: String,
    isWarning: Boolean,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(18.dp)
    val bg = if (isWarning) hw.warningSoft else hw.surface

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .shadow(
                elevation = if (hw.isDark) 0.dp else 1.5.dp,
                shape = shape,
                ambientColor = Color.Black.copy(alpha = 0.04f),
                spotColor = Color.Black.copy(alpha = 0.04f),
            )
            .clip(shape)
            .background(bg)
            .let { mod ->
                if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.055f), shape) else mod
            }
            .clickable(role = Role.Button, onClick = onClick)
            .padding(start = 14.dp, end = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = message,
            color = if (isWarning) hw.warningInk else hw.textSecondary,
            fontSize = 12.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Box(
            modifier = Modifier
                .clip(CircleShape)
                .background(if (isWarning) hw.warning.copy(alpha = 0.16f) else hw.softAccent)
                .padding(horizontal = 9.dp, vertical = 3.dp),
        ) {
            Text(
                text = actionLabel,
                color = if (isWarning) hw.warningInk else hw.inkAccent,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

/**
 * 极简空态。
 */
@Composable
private fun ClipboardCleanEmptyState(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    subtitle: String,
    actionTitle: String,
    onAction: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 24.dp, vertical = 64.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(64.dp)
                .clip(CircleShape)
                .background(hw.softAccent.copy(alpha = 0.65f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = hw.inkAccent,
                modifier = Modifier.size(28.dp),
            )
        }
        Text(
            text = title,
            color = hw.textPrimary,
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )
        Text(
            text = subtitle,
            color = hw.textSecondary,
            fontSize = 13.sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(4.dp))
        HandworkSecondaryButton(
            text = actionTitle,
            compact = true,
            tintAccent = true,
            onClick = onAction,
        )
    }
}

/**
 * 单击即用的 5 语义高辨识度剪贴板卡片：
 * - 点击文本/代码/链接/色卡直接复制；点击图片/视频全屏高清灯箱预览；
 * - 右上角极轻 `···` 更多菜单（同时支持长按呼出）：复制、复制 RGB、浏览器打开、存为笔记、发送到电脑、删除。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun DirectUseClipCard(
    entry: SyncClipEntry,
    workspace: PuarWorkspaceContainer,
    isDownloadingMedia: Boolean,
    onCopyEntry: () -> Unit,
    onCopyPlainText: (text: String, toastMessage: String) -> Unit,
    onSaveAsNote: () -> Unit,
    onSendToComputer: (String) -> Unit,
    onOpenWebLink: (String) -> Unit,
    onPreviewMedia: () -> Unit,
    onDeleteEntry: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    val semanticKind = remember(entry.id, entry.kind, entry.text) {
        ClipContentClassifier.classify(entry)
    }
    val timeLabel = remember(entry.createdAt) { formatSmartRelativeTime(entry.createdAt) }
    var showMenu by remember { mutableStateOf(false) }

    val primaryAction: () -> Unit = when (semanticKind) {
        is ClipSemanticKind.ColorSwatch -> ({
            onCopyPlainText(semanticKind.swatch.hexLabel, "已复制色值 ${semanticKind.swatch.hexLabel}")
        })
        is ClipSemanticKind.WebLink -> ({
            onCopyPlainText(semanticKind.url, "已复制链接")
        })
        ClipSemanticKind.Image, ClipSemanticKind.Video -> onPreviewMedia
        is ClipSemanticKind.CodeSnippet, ClipSemanticKind.PlainText -> onCopyEntry
    }

    val shape = RoundedCornerShape(20.dp)

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(
                    elevation = if (hw.isDark) 0.dp else 1.5.dp,
                    shape = shape,
                    ambientColor = Color.Black.copy(alpha = 0.04f),
                    spotColor = Color.Black.copy(alpha = 0.04f),
                )
                .clip(shape)
                .background(hw.surface)
                .let { mod ->
                    if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.05f), shape) else mod
                }
                .combinedClickable(
                    onClick = primaryAction,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        showMenu = true
                    },
                )
                .padding(start = 16.dp, end = 12.dp, top = 13.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            when (semanticKind) {
                is ClipSemanticKind.ColorSwatch -> {
                    val swatch = semanticKind.swatch
                    val previewColor = remember(swatch.argbLong) { Color(swatch.argbLong) }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(13.dp),
                    ) {
                        HandworkCheckerboardSwatch(
                            color = previewColor,
                            hasTransparency = swatch.hasTransparency,
                            modifier = Modifier.size(46.dp),
                            cornerRadius = 13.dp,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = swatch.hexLabel,
                                color = hw.textPrimary,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.Bold,
                                fontSize = 15.5.sp,
                                maxLines = 1,
                            )
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = "${swatch.rgbLabel} · $timeLabel",
                                color = hw.textSecondary,
                                fontFamily = FontFamily.Monospace,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        ClipMoreMenuAnchor(
                            expanded = showMenu,
                            onOpen = { showMenu = true },
                            onDismiss = { showMenu = false },
                            semanticKind = semanticKind,
                            entry = entry,
                            onCopyPrimary = primaryAction,
                            onCopyRgb = {
                                onCopyPlainText(swatch.rgbLabel, "已复制 ${swatch.rgbLabel}")
                            },
                            onOpenWebLink = onOpenWebLink,
                            onSaveAsNote = onSaveAsNote,
                            onSendToComputer = onSendToComputer,
                            onDeleteEntry = onDeleteEntry,
                        )
                    }
                }

                is ClipSemanticKind.WebLink -> {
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
                                text = semanticKind.host,
                                tone = HandworkTone.LINK,
                                icon = Icons.Outlined.Link,
                            )
                            Text(
                                text = timeLabel,
                                color = hw.textTertiary,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                            )
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            HandworkGhostIconButton(
                                icon = Icons.AutoMirrored.Outlined.OpenInNew,
                                contentDescription = "浏览器打开",
                                tint = hw.linkInk,
                                size = 30.dp,
                                onClick = { onOpenWebLink(semanticKind.url) },
                            )
                            ClipMoreMenuAnchor(
                                expanded = showMenu,
                                onOpen = { showMenu = true },
                                onDismiss = { showMenu = false },
                                semanticKind = semanticKind,
                                entry = entry,
                                onCopyPrimary = primaryAction,
                                onCopyRgb = null,
                                onOpenWebLink = onOpenWebLink,
                                onSaveAsNote = onSaveAsNote,
                                onSendToComputer = onSendToComputer,
                                onDeleteEntry = onDeleteEntry,
                            )
                        }
                    }
                    Text(
                        text = semanticKind.url,
                        color = hw.linkInk,
                        fontSize = 14.sp,
                        lineHeight = 20.5.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(end = 4.dp),
                    )
                }

                is ClipSemanticKind.CodeSnippet -> {
                    val previewCode = remember(entry.text) {
                        stripCodeFenceForPreview(entry.text.orEmpty())
                    }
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
                                text = semanticKind.languageHint,
                                tone = HandworkTone.SNIPPET,
                                icon = Icons.Outlined.Code,
                            )
                            Text(
                                text = "${entry.deviceName} · $timeLabel",
                                color = hw.textTertiary,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        ClipMoreMenuAnchor(
                            expanded = showMenu,
                            onOpen = { showMenu = true },
                            onDismiss = { showMenu = false },
                            semanticKind = semanticKind,
                            entry = entry,
                            onCopyPrimary = primaryAction,
                            onCopyRgb = null,
                            onOpenWebLink = onOpenWebLink,
                            onSaveAsNote = onSaveAsNote,
                            onSendToComputer = onSendToComputer,
                            onDeleteEntry = onDeleteEntry,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(end = 4.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(if (hw.isDark) Color(0xFF131416) else Color(0xFFF2F2F2))
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                    ) {
                        Text(
                            text = previewCode,
                            color = hw.textPrimary,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 12.5.sp,
                            lineHeight = 18.5.sp,
                            maxLines = 6,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                ClipSemanticKind.Image, ClipSemanticKind.Video -> {
                    val isVideo = semanticKind == ClipSemanticKind.Video
                    MediaClipCardBody(
                        entry = entry,
                        isVideo = isVideo,
                        workspace = workspace,
                        timeLabel = timeLabel,
                        isDownloadingMedia = isDownloadingMedia,
                        onCopyMedia = onCopyEntry,
                        moreMenuSlot = {
                            ClipMoreMenuAnchor(
                                expanded = showMenu,
                                onOpen = { showMenu = true },
                                onDismiss = { showMenu = false },
                                semanticKind = semanticKind,
                                entry = entry,
                                onCopyPrimary = onCopyEntry,
                                onCopyRgb = null,
                                onOpenWebLink = onOpenWebLink,
                                onSaveAsNote = onSaveAsNote,
                                onSendToComputer = onSendToComputer,
                                onDeleteEntry = onDeleteEntry,
                            )
                        },
                    )
                }

                ClipSemanticKind.PlainText -> {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .padding(top = 1.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = entry.text.orEmpty().trim(),
                                color = hw.textPrimary,
                                fontSize = 15.sp,
                                lineHeight = 22.sp,
                                maxLines = 4,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "${entry.deviceName} · $timeLabel",
                                color = hw.textTertiary,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        ClipMoreMenuAnchor(
                            expanded = showMenu,
                            onOpen = { showMenu = true },
                            onDismiss = { showMenu = false },
                            semanticKind = semanticKind,
                            entry = entry,
                            onCopyPrimary = primaryAction,
                            onCopyRgb = null,
                            onOpenWebLink = onOpenWebLink,
                            onSaveAsNote = onSaveAsNote,
                            onSendToComputer = onSendToComputer,
                            onDeleteEntry = onDeleteEntry,
                        )
                    }
                }
            }
        }
    }
}

/**
 * 剪贴板图片/视频卡片内容区：
 * - 图片类型：优先读取内存缓存或本地原图文件，若尚未下载则在后台静默通过局域网拉取高清原图落盘，
 *   以 maxSide = 1280px 高分辨率解码展示，彻底告别低清缩略图马赛克；
 * - 极简视觉：去掉图片顶部多余暖黄色 `[图片]` 徽章药丸，直接展示大圆角高清原图 + 底部极简信息与复制/更多操作。
 */
@Composable
private fun MediaClipCardBody(
    entry: SyncClipEntry,
    isVideo: Boolean,
    workspace: PuarWorkspaceContainer,
    timeLabel: String,
    isDownloadingMedia: Boolean,
    onCopyMedia: () -> Unit,
    moreMenuSlot: @Composable () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val previewShape = RoundedCornerShape(14.dp)
    val safeMediaId = remember(entry.mediaId) {
        entry.mediaId?.takeIf { PuarFormatters.isSafeMediaFileName(it) }
    }
    val cacheKey = remember(entry.id, safeMediaId) { "${entry.id}_${safeMediaId.orEmpty()}" }

    val inlineThumbBitmap = remember(entry.id, entry.thumbnailBase64) {
        decodeBase64Thumbnail(entry.thumbnailBase64)
    }
    var localHdBitmap by remember(cacheKey) {
        mutableStateOf(if (!isVideo) ClipImageMemoryCache.get(cacheKey) else null)
    }
    var autoLoadingHd by remember(cacheKey) { mutableStateOf(false) }

    // 图片条目自动静默拉取局域网高清原图并按 1280px 清晰解码
    LaunchedEffect(entry.id, safeMediaId, isDownloadingMedia) {
        if (isVideo || safeMediaId == null) return@LaunchedEffect
        val cached = ClipImageMemoryCache.get(cacheKey)
        if (cached != null) {
            localHdBitmap = cached
            return@LaunchedEffect
        }

        val mediaDir = workspace.clipboardMediaDir
        val existingFile = File(mediaDir, safeMediaId)
        val readyFile = if (existingFile.exists() && existingFile.length() > 0L) {
            existingFile
        } else {
            autoLoadingHd = true
            try {
                clipImageDownloadSemaphore.withPermit {
                    workspace.ensureClipboardMediaDownloaded(entry)
                }
            } finally {
                autoLoadingHd = false
            }
        }

        if (readyFile != null && readyFile.exists() && readyFile.length() > 0L) {
            val decoded = withContext(Dispatchers.IO) {
                decodeSampledFileBitmap(readyFile, maxSide = 1280)
            }
            if (decoded != null) {
                ClipImageMemoryCache.put(cacheKey, decoded)
                localHdBitmap = decoded
            }
        }
    }

    val displayBitmap = localHdBitmap ?: inlineThumbBitmap

    // 计算高清图片自适应宽高比（限制 0.9..2.2，配合 max 220dp 与 Fit 完整展示清晰文字）
    val imageAspectRatio = remember(displayBitmap) {
        val bmp = displayBitmap
        if (bmp != null && bmp.width > 0 && bmp.height > 0) {
            (bmp.width.toFloat() / bmp.height.toFloat()).coerceIn(0.95f, 2.2f)
        } else {
            1.65f
        }
    }

    // 媒体画布区：直接呈现清晰的大圆角高清原图 / 视频封面
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(end = 4.dp)
            .then(
                if (isVideo) {
                    Modifier.height(176.dp)
                } else {
                    Modifier
                        .heightIn(min = 112.dp, max = 220.dp)
                        .aspectRatio(imageAspectRatio, matchHeightConstraintsFirst = imageAspectRatio < 1.35f)
                },
            )
            .clip(previewShape)
            .background(if (hw.isDark) Color(0xFF131416) else Color(0xFFF1F1F1)),
        contentAlignment = Alignment.Center,
    ) {
        if (displayBitmap != null) {
            Image(
                bitmap = displayBitmap.asImageBitmap(),
                contentDescription = entry.mediaFileName ?: "剪贴板媒体",
                contentScale = if (isVideo) ContentScale.Crop else ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Icon(
                imageVector = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                contentDescription = null,
                tint = hw.textTertiary,
                modifier = Modifier.size(30.dp),
            )
        }

        if (isDownloadingMedia) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(Color(0xB8101413)),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(20.dp),
                    strokeWidth = 2.dp,
                    color = Color.White,
                )
            }
        } else if (isVideo) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(Color(0xA6101413)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.PlayArrow,
                    contentDescription = "播放视频",
                    tint = Color.White,
                    modifier = Modifier.size(25.dp),
                )
            }
        } else if (autoLoadingHd) {
            // 原图静默加载过渡期：在右下角展示极克制的微加载圆点，不遮挡预览
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(8.dp)
                    .size(24.dp)
                    .clip(CircleShape)
                    .background(Color(0x99101413)),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(12.dp),
                    strokeWidth = 1.6.dp,
                    color = Color.White,
                )
            }
        }
    }

    // 底部极简一行元信息（大小 · 时间）+ 复制图标 + 更多菜单
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
            modifier = Modifier.weight(1f),
        ) {
            if (isVideo) {
                Icon(
                    imageVector = Icons.Outlined.Videocam,
                    contentDescription = null,
                    tint = hw.textTertiary,
                    modifier = Modifier.size(14.dp),
                )
            }
            val sizePart = entry.mediaSize?.takeIf { it > 0L }?.let { "${PuarFormatters.formatBytes(it)} · " }.orEmpty()
            Text(
                text = if (isVideo) "视频 · $sizePart$timeLabel" else "$sizePart$timeLabel",
                color = hw.textTertiary,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(hw.subtleSurface)
                    .clickable(role = Role.Button, onClick = onCopyMedia),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.ContentCopy,
                    contentDescription = if (isVideo) "复制视频" else "复制原图",
                    tint = hw.textSecondary,
                    modifier = Modifier.size(15.dp),
                )
            }
            moreMenuSlot()
        }
    }
}

/**
 * 剪贴板卡片右上角极轻 `···` 更多菜单。
 */
@Composable
private fun ClipMoreMenuAnchor(
    expanded: Boolean,
    onOpen: () -> Unit,
    onDismiss: () -> Unit,
    semanticKind: ClipSemanticKind,
    entry: SyncClipEntry,
    onCopyPrimary: () -> Unit,
    onCopyRgb: (() -> Unit)?,
    onOpenWebLink: (String) -> Unit,
    onSaveAsNote: () -> Unit,
    onSendToComputer: (String) -> Unit,
    onDeleteEntry: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val plainText = entry.text?.trim().orEmpty()
    val isMedia = semanticKind == ClipSemanticKind.Image || semanticKind == ClipSemanticKind.Video

    Box {
        HandworkGhostIconButton(
            icon = Icons.Outlined.MoreHoriz,
            contentDescription = "更多操作",
            size = 30.dp,
            onClick = onOpen,
        )
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = onDismiss,
            modifier = Modifier.background(hw.surfaceElevated),
        ) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = when (semanticKind) {
                            is ClipSemanticKind.ColorSwatch -> "复制 HEX"
                            is ClipSemanticKind.WebLink -> "复制链接"
                            ClipSemanticKind.Image -> "复制原图"
                            ClipSemanticKind.Video -> "复制视频"
                            else -> "复制内容"
                        },
                        color = hw.textPrimary,
                        fontSize = 13.5.sp,
                    )
                },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.ContentCopy,
                        contentDescription = null,
                        tint = hw.inkAccent,
                        modifier = Modifier.size(17.dp),
                    )
                },
                onClick = {
                    onDismiss()
                    onCopyPrimary()
                },
            )

            if (onCopyRgb != null) {
                DropdownMenuItem(
                    text = { Text("复制 RGB", color = hw.textPrimary, fontSize = 13.5.sp) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.Outlined.ContentCopy,
                            contentDescription = null,
                            tint = hw.textSecondary,
                            modifier = Modifier.size(17.dp),
                        )
                    },
                    onClick = {
                        onDismiss()
                        onCopyRgb()
                    },
                )
            }

            if (semanticKind is ClipSemanticKind.WebLink) {
                DropdownMenuItem(
                    text = { Text("浏览器打开", color = hw.textPrimary, fontSize = 13.5.sp) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.AutoMirrored.Outlined.OpenInNew,
                            contentDescription = null,
                            tint = hw.linkInk,
                            modifier = Modifier.size(17.dp),
                        )
                    },
                    onClick = {
                        onDismiss()
                        onOpenWebLink(semanticKind.url)
                    },
                )
            }

            if (!isMedia && plainText.isNotEmpty()) {
                DropdownMenuItem(
                    text = { Text("存为笔记", color = hw.textPrimary, fontSize = 13.5.sp) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.AutoMirrored.Outlined.NoteAdd,
                            contentDescription = null,
                            tint = hw.textSecondary,
                            modifier = Modifier.size(17.dp),
                        )
                    },
                    onClick = {
                        onDismiss()
                        onSaveAsNote()
                    },
                )
                DropdownMenuItem(
                    text = { Text("发送到电脑", color = hw.textPrimary, fontSize = 13.5.sp) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.AutoMirrored.Outlined.Send,
                            contentDescription = null,
                            tint = hw.textSecondary,
                            modifier = Modifier.size(17.dp),
                        )
                    },
                    onClick = {
                        onDismiss()
                        onSendToComputer(plainText)
                    },
                )
            }

            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
            DropdownMenuItem(
                text = { Text("删除条目", color = hw.dangerInk, fontSize = 13.5.sp) },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = null,
                        tint = hw.dangerInk,
                        modifier = Modifier.size(17.dp),
                    )
                },
                onClick = {
                    onDismiss()
                    onDeleteEntry()
                },
            )
        }
    }
}

/**
 * 常用片段单击即复制卡片（右上角 `···` 与长按提供存为笔记/发送到电脑）。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CleanSnippetItemCard(
    snippet: SyncSnippet,
    onClickCopy: () -> Unit,
    onSaveAsNote: () -> Unit,
    onSendToComputer: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    var showMenu by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(20.dp)

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(
                    elevation = if (hw.isDark) 0.dp else 1.5.dp,
                    shape = shape,
                    ambientColor = Color.Black.copy(alpha = 0.04f),
                    spotColor = Color.Black.copy(alpha = 0.04f),
                )
                .clip(shape)
                .background(hw.surface)
                .let { mod ->
                    if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.05f), shape) else mod
                }
                .combinedClickable(
                    onClick = onClickCopy,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        showMenu = true
                    },
                )
                .padding(start = 16.dp, end = 12.dp, top = 13.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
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
                        text = snippet.groupName.ifBlank { "片段" },
                        tone = HandworkTone.SNIPPET,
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

                Box {
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.MoreHoriz,
                        contentDescription = "更多操作",
                        size = 30.dp,
                        onClick = { showMenu = true },
                    )
                    DropdownMenu(
                        expanded = showMenu,
                        onDismissRequest = { showMenu = false },
                        modifier = Modifier.background(hw.surfaceElevated),
                    ) {
                        DropdownMenuItem(
                            text = { Text("复制片段", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.Outlined.ContentCopy,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onClickCopy()
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("存为笔记", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.AutoMirrored.Outlined.NoteAdd,
                                    contentDescription = null,
                                    tint = hw.textSecondary,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onSaveAsNote()
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("发送到电脑", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.AutoMirrored.Outlined.Send,
                                    contentDescription = null,
                                    tint = hw.textSecondary,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onSendToComputer()
                            },
                        )
                    }
                }
            }

            Text(
                text = snippet.text,
                color = hw.textSecondary,
                fontSize = 13.sp,
                lineHeight = 19.sp,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(end = 6.dp),
            )
        }
    }
}

// ==================== 辅助工具：搜索匹配、解码、外链打开与时间格式 ====================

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

private fun stripCodeFenceForPreview(raw: String): String {
    val trimmed = raw.trim()
    if (!trimmed.startsWith("```") || !trimmed.endsWith("```")) return trimmed
    val lines = trimmed.lines()
    return if (lines.size >= 2) {
        lines.subList(1, lines.lastIndex).joinToString("\n").ifBlank { trimmed }
    } else {
        trimmed
    }
}

private fun decodeBase64Thumbnail(base64: String?): Bitmap? {
    val raw = base64?.takeIf { it.isNotBlank() } ?: return null
    return runCatching {
        val bytes = Base64.decode(raw, Base64.DEFAULT)
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }.getOrNull()
}

private fun decodeSampledFileBitmap(file: File, maxSide: Int): Bitmap? {
    return runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@runCatching null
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

private fun openUrlInBrowser(context: Context, url: String, onError: (String) -> Unit) {
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }.onFailure {
        onError("无法调起浏览器打开链接")
    }
}

private fun formatSmartRelativeTime(timestampMillis: Long): String {
    if (timestampMillis <= 0L) return "刚刚"
    val diff = (System.currentTimeMillis() - timestampMillis).coerceAtLeast(0L)
    if (diff < 60_000L) return "刚刚"
    val mins = diff / 60_000L
    if (mins < 60L) return "${mins}分钟前"

    val nowCal = Calendar.getInstance()
    val clipCal = Calendar.getInstance().apply { timeInMillis = timestampMillis }
    val sameYear = nowCal.get(Calendar.YEAR) == clipCal.get(Calendar.YEAR)
    val sameDay = sameYear && nowCal.get(Calendar.DAY_OF_YEAR) == clipCal.get(Calendar.DAY_OF_YEAR)
    return when {
        sameDay -> SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(timestampMillis))
        sameYear -> SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(timestampMillis))
        else -> SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).format(Date(timestampMillis))
    }
}
