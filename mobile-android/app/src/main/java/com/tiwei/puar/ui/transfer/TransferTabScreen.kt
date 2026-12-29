package com.tiwei.puar.ui.transfer

import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.MediaController
import android.widget.VideoView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.WifiTethering
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.tiwei.puar.data.TransferHistoryEntity
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.OutboxFileItem
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.TransferDirection
import com.tiwei.puar.protocol.TransferJobItem
import com.tiwei.puar.protocol.TransferJobStatus
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkEmptyState
import com.tiwei.puar.ui.components.HandworkFullscreenImageViewer
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkIconBadge
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSectionHeader
import com.tiwei.puar.ui.components.HandworkSegmentOption
import com.tiwei.puar.ui.components.HandworkSegmentedControl
import com.tiwei.puar.ui.components.HandworkSoftInput
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * 收发动态时间线分段筛选枚举。
 */
private enum class TransferHistoryFilter {
    ALL,
    RECEIVED,
    SENT,
}

/**
 * 按文件扩展名推导的 Handwork 视觉色调与图标规格。
 */
@Immutable
private data class FileCategoryVisual(
    val icon: ImageVector,
    val tone: HandworkTone,
    val badgeLabel: String,
    val isImage: Boolean,
    val isVideo: Boolean,
)

/**
 * Puar 跨端双向高速流式文件快传工作台：
 * 1. 顶部跨端连接速览英雄条（自动感应附近嗅探到的 Mac 或展示当前工作舱目录状态）；
 * 2. 2x2 Bento 便当盒四维投送矩阵（原画相册视频、任意文档、本机剪贴板直推、沉浸式多行便签闪传抽屉）；
 * 3. 实时流式传输进度卡片与电脑发来待收收件箱（支持图片缩略图、在线灯箱/音视频预览与一键 ZIP 归档下载）；
 * 4. 收发动态时间线（支持分段计数筛选、本地原图双指缩放全屏查看、本地视频弹窗直接播放以及打开/分享/删除操作）。
 */
@Composable
fun TransferTabScreen(
    workspace: PuarWorkspaceContainer,
    onRequestPairSheet: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val connectionState by workspace.connectionState.collectAsState()
    val discoveredComputers by workspace.discoveredComputers.collectAsState()
    val outboxItems by workspace.outboxItems.collectAsState()
    val jobs by workspace.transferJobs.collectAsState()
    val history by workspace.transferHistory.collectAsState()

    var historyFilter by rememberSaveable { mutableStateOf(TransferHistoryFilter.ALL) }
    var showQuickTextSheet by rememberSaveable { mutableStateOf(false) }
    var quickTextDraft by rememberSaveable { mutableStateOf("") }

    var previewingOutboxItem by remember { mutableStateOf<OutboxFileItem?>(null) }
    var viewingLocalImage by remember { mutableStateOf<Pair<File, TransferHistoryEntity>?>(null) }
    var playingLocalVideo by remember { mutableStateOf<Pair<File, TransferHistoryEntity>?>(null) }

    // 系统相册原图与 4K 原画视频多选器
    val mediaPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(maxItems = 50),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    // 系统任意大文件与文档多选器
    val documentPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    // 实时活跃或异常的传输队列任务（已完成任务自动沉淀至下方收发动态时间线）
    val activeOrFailedJobs = remember(jobs) {
        jobs.filter {
            it.status == TransferJobStatus.RUNNING ||
                it.status == TransferJobStatus.QUEUED ||
                it.status == TransferJobStatus.FAILED
        }
    }

    val receivedCount = remember(history) {
        history.count { it.direction == TransferDirection.DOWNLOAD.name }
    }
    val sentCount = remember(history) {
        history.count { it.direction == TransferDirection.UPLOAD.name }
    }
    val filteredHistory = remember(history, historyFilter) {
        when (historyFilter) {
            TransferHistoryFilter.ALL -> history
            TransferHistoryFilter.RECEIVED -> history.filter { it.direction == TransferDirection.DOWNLOAD.name }
            TransferHistoryFilter.SENT -> history.filter { it.direction == TransferDirection.UPLOAD.name }
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // ① 顶部跨端连接速览英雄条
        item(key = "hero_connection_bar") {
            ConnectionOverviewHeroBar(
                connectionState = connectionState,
                discoveredComputers = discoveredComputers,
                onOpenPairSheet = onRequestPairSheet,
                onRefreshOutbox = {
                    scope.launch { workspace.refreshOutbox(silent = false) }
                },
                onResumePaused = {
                    workspace.togglePauseConnection(false)
                },
            )
        }

        // ② 2x2 Bento 便当盒四维投送矩阵
        item(key = "bento_send_matrix") {
            BentoFourDimensionMatrix(
                onPickPhotosAndVideos = {
                    mediaPickerLauncher.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
                    )
                },
                onPickDocuments = {
                    documentPickerLauncher.launch(arrayOf("*/*"))
                },
                onPushSystemClipboard = {
                    workspace.pushCurrentSystemClipboard(silent = false)
                },
                onOpenQuickTextSheet = {
                    showQuickTextSheet = true
                },
            )
        }

        // 实时传输队列进度卡片区
        if (activeOrFailedJobs.isNotEmpty()) {
            item(key = "active_jobs_header") {
                HandworkSectionHeader(
                    title = "实时传输队列",
                    count = activeOrFailedJobs.size,
                    subtitle = "流式分块传输 · 零内存膨胀",
                )
            }
            items(activeOrFailedJobs, key = { "job_${it.id}" }) { job ->
                RealtimeTransferJobCard(
                    job = job,
                    onDismissFailed = { workspace.deleteTransferHistoryItem(job.id) },
                )
            }
        }

        // ③ 电脑发来待收收件箱（Mac Outbox）
        item(key = "mac_outbox_section") {
            MacOutboxInboxSection(
                outboxItems = outboxItems,
                resolveThumbUrl = { id -> workspace.getOutboxThumbUrl(id) },
                onRefresh = { scope.launch { workspace.refreshOutbox(silent = false) } },
                onDownloadSingle = { item -> workspace.downloadOutboxItem(item) },
                onDownloadAllZip = { workspace.downloadAllOutboxAsArchive() },
                onPreviewItem = { item -> previewingOutboxItem = item },
            )
        }

        // ④ 收发动态时间线标题与分段筛选器
        item(key = "timeline_header_and_filter") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                HandworkSectionHeader(
                    title = "收发动态时间线",
                    count = history.size,
                    trailing = {
                        if (history.isNotEmpty()) {
                            HandworkSecondaryButton(
                                text = "清空历史",
                                icon = Icons.Outlined.DeleteOutline,
                                compact = true,
                                onClick = { workspace.clearAllTransferHistory() },
                            )
                        }
                    },
                )

                HandworkSegmentedControl(
                    options = listOf(
                        HandworkSegmentOption(
                            value = TransferHistoryFilter.ALL,
                            title = "全部动态",
                            count = history.size,
                        ),
                        HandworkSegmentOption(
                            value = TransferHistoryFilter.RECEIVED,
                            title = "已接收",
                            count = receivedCount,
                        ),
                        HandworkSegmentOption(
                            value = TransferHistoryFilter.SENT,
                            title = "已发送",
                            count = sentCount,
                        ),
                    ),
                    selectedValue = historyFilter,
                    onSelect = { historyFilter = it },
                )
            }
        }

        // 收发动态列表或精致空状态
        if (filteredHistory.isEmpty()) {
            item(key = "timeline_empty_state") {
                val (emptyTitle, emptyDetail) = when (historyFilter) {
                    TransferHistoryFilter.ALL ->
                        "尚无跨端快传动态" to "点选上方四维投送卡片即可将原画照片、视频或任意文档直传 Mac，电脑发来的文件也会在此留存。"
                    TransferHistoryFilter.RECEIVED ->
                        "暂无已接收文件记录" to "在 Mac 端将文件拖入 Puar 快传窗口，手机端接收落盘后即可在此直接预览原图与视频。"
                    TransferHistoryFilter.SENT ->
                        "暂无已发送文件记录" to "可从上方选择照片视频、文档，或在其他应用中点击「分享 → Puar」极速投送至电脑。"
                }
                HandworkCard(contentPadding = PaddingValues(8.dp)) {
                    HandworkEmptyState(
                        icon = Icons.Outlined.SwapHoriz,
                        title = emptyTitle,
                        detail = emptyDetail,
                    )
                }
            }
        } else {
            items(filteredHistory, key = { "hist_${it.id}" }) { record ->
                TransferTimelineRecordCard(
                    record = record,
                    workspace = workspace,
                    onPrimaryClick = { localFile, visual ->
                        when {
                            localFile != null && visual.isImage -> {
                                viewingLocalImage = localFile to record
                            }
                            localFile != null && visual.isVideo -> {
                                playingLocalVideo = localFile to record
                            }
                            else -> {
                                workspace.openTransferredFile(context, record.savedPath, record.fileName)
                            }
                        }
                    },
                    onOpenFile = {
                        workspace.openTransferredFile(context, record.savedPath, record.fileName)
                    },
                    onShareFile = {
                        workspace.shareTransferredFile(context, record.savedPath, record.fileName)
                    },
                    onDeleteRecord = {
                        workspace.deleteTransferHistoryItem(record.id)
                    },
                )
            }
        }

        item(key = "bottom_safe_spacer") {
            Spacer(Modifier.height(12.dp))
        }
    }

    // 沉浸式圆角便签底部抽屉（闪传文字 / 链接）
    if (showQuickTextSheet) {
        QuickTextNoteBottomSheet(
            draft = quickTextDraft,
            onDraftChange = { quickTextDraft = it },
            onPasteAndSend = {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                val clipText = cm?.primaryClip
                    ?.takeIf { it.itemCount > 0 }
                    ?.getItemAt(0)
                    ?.coerceToText(context)
                    ?.toString()
                    ?.trim()
                    .orEmpty()
                if (clipText.isNotEmpty()) {
                    workspace.sendQuickTextToComputer(clipText)
                    showQuickTextSheet = false
                } else {
                    workspace.postToast("系统剪贴板暂无可发送的文本内容")
                }
            },
            onSendNow = {
                val content = quickTextDraft.trim()
                if (content.isNotEmpty()) {
                    workspace.sendQuickTextToComputer(content)
                    quickTextDraft = ""
                    showQuickTextSheet = false
                }
            },
            onDismiss = { showQuickTextSheet = false },
        )
    }

    // 电脑待收收件箱在线图片灯箱 / 音视频预览弹窗
    previewingOutboxItem?.let { item ->
        val previewUrl = workspace.getOutboxPreviewUrl(item.id)
        if (previewUrl != null) {
            OutboxMediaPreviewDialog(
                item = item,
                previewUrl = previewUrl,
                onDownload = {
                    workspace.downloadOutboxItem(item)
                    previewingOutboxItem = null
                },
                onDismiss = { previewingOutboxItem = null },
            )
        } else {
            previewingOutboxItem = null
        }
    }

    // 已接收本地高清原图双指缩放全屏查看器
    viewingLocalImage?.let { (file, rec) ->
        HandworkFullscreenImageViewer(
            imageFile = file,
            title = rec.fileName,
            onShare = {
                workspace.shareTransferredFile(context, rec.savedPath, rec.fileName)
            },
            onDismiss = { viewingLocalImage = null },
        )
    }

    // 已接收本地视频直接播放弹窗
    playingLocalVideo?.let { (file, rec) ->
        LocalVideoPlayerDialog(
            videoFile = file,
            title = rec.fileName,
            onShare = {
                workspace.shareTransferredFile(context, rec.savedPath, rec.fileName)
            },
            onDismiss = { playingLocalVideo = null },
        )
    }
}

/**
 * ① 顶部跨端连接速览英雄条：
 * - 未连接但发现附近 Mac 时贴心引导「发现附近 Mac：xxx · 点此一键连接」；
 * - 未发现时引导扫码极速绑定或管理守候状态；
 * - 已连接时清爽呈现目标 Mac 在线绿点、保存目录徽章、刷新待收箱与控制舱入口。
 */
@Composable
private fun ConnectionOverviewHeroBar(
    connectionState: PuarConnectionState,
    discoveredComputers: List<DiscoveredComputer>,
    onOpenPairSheet: () -> Unit,
    onRefreshOutbox: () -> Unit,
    onResumePaused: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val pulseTransition = rememberInfiniteTransition(label = "hero_online_pulse")
    val pulseAlpha by pulseTransition.animateFloat(
        initialValue = 0.24f,
        targetValue = 0.72f,
        animationSpec = infiniteRepeatable(
            animation = tween(1300, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "hero_halo_alpha",
    )

    when (connectionState) {
        is PuarConnectionState.Connected -> {
            HandworkCard(
                containerColor = hw.surface,
                borderColor = hw.accent.copy(alpha = 0.34f),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                onClick = onOpenPairSheet,
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier
                            .weight(1f)
                            .padding(end = 8.dp),
                    ) {
                        Box(contentAlignment = Alignment.BottomEnd) {
                            HandworkIconBadge(
                                icon = Icons.Outlined.Computer,
                                tone = HandworkTone.ACCENT,
                                size = 40.dp,
                                cornerRadius = 12.dp,
                                iconSize = 20.dp,
                            )
                            Box(
                                modifier = Modifier
                                    .size(12.dp)
                                    .clip(CircleShape)
                                    .background(hw.surface),
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(11.dp)
                                        .clip(CircleShape)
                                        .background(hw.onlineGreen.copy(alpha = pulseAlpha * 0.45f)),
                                )
                                Box(
                                    modifier = Modifier
                                        .size(7.dp)
                                        .clip(CircleShape)
                                        .background(hw.onlineGreen),
                                )
                            }
                        }

                        Column {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = connectionState.computer.deviceName,
                                    color = hw.textPrimary,
                                    fontSize = 14.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Spacer(Modifier.height(3.dp))
                            HandworkBadge(
                                text = "保存至 ${connectionState.computer.saveDirName.ifBlank { "Downloads" }}",
                                tone = HandworkTone.ACCENT,
                                icon = Icons.Outlined.Folder,
                            )
                        }
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Refresh,
                            contentDescription = "刷新电脑待收队列",
                            tint = hw.inkAccent,
                            active = true,
                            size = 33.dp,
                            onClick = onRefreshOutbox,
                        )
                        HandworkSecondaryButton(
                            text = "控制舱",
                            icon = Icons.Outlined.Tune,
                            compact = true,
                            tintAccent = true,
                            onClick = onOpenPairSheet,
                        )
                    }
                }
            }
        }

        else -> {
            val firstNearbyMac = discoveredComputers.firstOrNull()
            if (firstNearbyMac != null) {
                // 未连接但嗅探到附近在线 Mac：高亮贴心提示一键连接
                HandworkCard(
                    elevated = true,
                    containerColor = hw.softAccent,
                    borderColor = hw.accent.copy(alpha = 0.45f),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 13.dp),
                    onClick = onOpenPairSheet,
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(11.dp),
                            modifier = Modifier
                                .weight(1f)
                                .padding(end = 8.dp),
                        ) {
                            HandworkIconBadge(
                                icon = Icons.Outlined.WifiTethering,
                                tone = HandworkTone.ACCENT,
                                size = 40.dp,
                                cornerRadius = 12.dp,
                                iconSize = 20.dp,
                            )
                            Column {
                                Text(
                                    text = "发现附近 Mac：${firstNearbyMac.deviceName} · 点此一键连接",
                                    color = hw.inkAccent,
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Spacer(Modifier.height(2.dp))
                                val extraNote = if (discoveredComputers.size > 1) {
                                    "当前局域网共发现 ${discoveredComputers.size} 台在线 Mac"
                                } else {
                                    "${firstNearbyMac.host}:${firstNearbyMac.port} · " +
                                        if (firstNearbyMac.requiresPasscode) "支持扫码或密码绑定" else "支持免密直连"
                                }
                                Text(
                                    text = extraNote,
                                    color = hw.textSecondary,
                                    fontSize = 11.5.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        HandworkPrimaryButton(
                            text = "一键连接",
                            compact = true,
                            onClick = onOpenPairSheet,
                        )
                    }
                }
            } else {
                // 未发现附近 Mac 时，按具体状态贴心引导扫码极速绑定或恢复
                when (connectionState) {
                    is PuarConnectionState.Paused -> {
                        HandworkCard(
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                            onClick = onOpenPairSheet,
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    modifier = Modifier.weight(1f),
                                ) {
                                    HandworkIconBadge(
                                        icon = Icons.Outlined.Computer,
                                        tone = HandworkTone.NEUTRAL,
                                        size = 38.dp,
                                    )
                                    Column {
                                        Text(
                                            text = "跨端自动连接已暂停",
                                            color = hw.textPrimary,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                        Text(
                                            text = "恢复后同局域网自动无感重连电脑",
                                            color = hw.textSecondary,
                                            fontSize = 11.5.sp,
                                        )
                                    }
                                }
                                HandworkPrimaryButton(
                                    text = "恢复连接",
                                    compact = true,
                                    onClick = onResumePaused,
                                )
                            }
                        }
                    }

                    is PuarConnectionState.Searching,
                    is PuarConnectionState.Verifying,
                    -> {
                        val targetName = when (connectionState) {
                            is PuarConnectionState.Searching -> connectionState.paired.deviceName
                            is PuarConnectionState.Verifying -> connectionState.paired.deviceName
                            else -> "已绑定 Mac"
                        }
                        HandworkCard(
                            containerColor = hw.surface,
                            borderColor = hw.warning.copy(alpha = 0.35f),
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                            onClick = onOpenPairSheet,
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    modifier = Modifier
                                        .weight(1f)
                                        .padding(end = 8.dp),
                                ) {
                                    HandworkIconBadge(
                                        icon = Icons.Outlined.WifiTethering,
                                        tone = HandworkTone.WARNING,
                                        size = 38.dp,
                                    )
                                    Column {
                                        Text(
                                            text = "正在守候「$targetName」上线…",
                                            color = hw.textPrimary,
                                            fontSize = 13.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = "接入同一 Wi-Fi 后自动无感互通，也可扫码切换电脑",
                                            color = hw.textSecondary,
                                            fontSize = 11.5.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                HandworkSecondaryButton(
                                    text = "配对中心",
                                    compact = true,
                                    tintAccent = true,
                                    onClick = onOpenPairSheet,
                                )
                            }
                        }
                    }

                    is PuarConnectionState.AuthRevoked -> {
                        HandworkCard(
                            containerColor = hw.dangerSoft.copy(alpha = if (hw.isDark) 0.5f else 0.78f),
                            borderColor = hw.danger.copy(alpha = 0.36f),
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                            onClick = onOpenPairSheet,
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    modifier = Modifier
                                        .weight(1f)
                                        .padding(end = 8.dp),
                                ) {
                                    HandworkIconBadge(
                                        icon = Icons.Outlined.WarningAmber,
                                        tone = HandworkTone.DANGER,
                                        size = 38.dp,
                                    )
                                    Column {
                                        Text(
                                            text = "「${connectionState.previous.deviceName}」信任已变更",
                                            color = hw.dangerInk,
                                            fontSize = 13.5.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = "请点此重新扫码完成信任授权",
                                            color = hw.textSecondary,
                                            fontSize = 11.5.sp,
                                        )
                                    }
                                }
                                HandworkPrimaryButton(
                                    text = "重新绑定",
                                    compact = true,
                                    onClick = onOpenPairSheet,
                                )
                            }
                        }
                    }

                    else -> {
                        HandworkCard(
                            elevated = true,
                            containerColor = hw.surface,
                            borderColor = hw.accent.copy(alpha = 0.30f),
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 13.dp),
                            onClick = onOpenPairSheet,
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                                    modifier = Modifier
                                        .weight(1f)
                                        .padding(end = 8.dp),
                                ) {
                                    HandworkIconBadge(
                                        icon = Icons.Outlined.QrCodeScanner,
                                        tone = HandworkTone.ACCENT,
                                        size = 40.dp,
                                        cornerRadius = 12.dp,
                                        iconSize = 20.dp,
                                    )
                                    Column {
                                        Text(
                                            text = "扫码极速绑定 Mac 电脑",
                                            color = hw.textPrimary,
                                            fontSize = 14.5.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                        Spacer(Modifier.height(2.dp))
                                        Text(
                                            text = "首次绑定后同局域网永久自动重连 · 原画零压缩",
                                            color = hw.textSecondary,
                                            fontSize = 11.5.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                HandworkPrimaryButton(
                                    text = "扫码绑定",
                                    compact = true,
                                    onClick = onOpenPairSheet,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * ② 2x2 Bento 便当盒四维投送矩阵（两行两列等宽精致 `HandworkCard` 网格）。
 */
@Composable
private fun BentoFourDimensionMatrix(
    onPickPhotosAndVideos: () -> Unit,
    onPickDocuments: () -> Unit,
    onPushSystemClipboard: () -> Unit,
    onOpenQuickTextSheet: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 左上：照片与原画视频
            BentoActionTile(
                title = "照片与原画视频",
                subtitle = "原图 · 4K 视频直传",
                tagText = "零压缩",
                icon = Icons.Outlined.PhotoLibrary,
                tone = HandworkTone.ACCENT,
                onClick = onPickPhotosAndVideos,
                modifier = Modifier.weight(1f),
            )
            // 右上：任意文件与文档
            BentoActionTile(
                title = "任意文件与文档",
                subtitle = "文档 · 压缩包 · APK",
                tagText = "流式直传",
                icon = Icons.Outlined.FolderOpen,
                tone = HandworkTone.LINK,
                onClick = onPickDocuments,
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 左下：投送本机剪贴板
            BentoActionTile(
                title = "投送本机剪贴板",
                subtitle = "一键推送刚复制的图文",
                tagText = "瞬时共享",
                icon = Icons.Outlined.ContentPaste,
                tone = HandworkTone.IMAGE,
                onClick = onPushSystemClipboard,
                modifier = Modifier.weight(1f),
            )
            // 右下：闪传文字 / 链接
            BentoActionTile(
                title = "闪传文字 / 链接",
                subtitle = "多行便签直达电脑",
                tagText = "便签快投",
                icon = Icons.Outlined.Edit,
                tone = HandworkTone.PURPLE,
                onClick = onOpenQuickTextSheet,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/**
 * 单张 Bento 便当盒功能卡片。
 */
@Composable
private fun BentoActionTile(
    title: String,
    subtitle: String,
    tagText: String,
    icon: ImageVector,
    tone: HandworkTone,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    HandworkCard(
        modifier = modifier,
        elevated = true,
        contentPadding = PaddingValues(14.dp),
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.Top,
        ) {
            HandworkIconBadge(
                icon = icon,
                tone = tone,
                size = 42.dp,
                cornerRadius = 13.dp,
                iconSize = 21.dp,
            )
            HandworkBadge(
                text = tagText,
                tone = tone,
            )
        }
        Spacer(Modifier.height(14.dp))
        Text(
            text = title,
            color = hw.textPrimary,
            fontSize = 14.5.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(3.dp))
        Text(
            text = subtitle,
            color = hw.textSecondary,
            fontSize = 11.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * 沉浸式圆角便签底部抽屉（支持多行 `HandworkSoftInput` 输入、「粘贴剪贴板并发送」与「立即发送」）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun QuickTextNoteBottomSheet(
    draft: String,
    onDraftChange: (String) -> Unit,
    onPasteAndSend: () -> Unit,
    onSendNow: () -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val focusRequester = remember { FocusRequester() }

    LaunchedEffect(Unit) {
        runCatching { focusRequester.requestFocus() }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = hw.canvas,
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        dragHandle = {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 12.dp, bottom = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .width(38.dp)
                        .height(4.dp)
                        .clip(CircleShape)
                        .background(hw.strokeStrong),
                )
            }
        },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .imePadding()
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.Edit,
                        tone = HandworkTone.PURPLE,
                        size = 38.dp,
                        cornerRadius = 11.dp,
                        iconSize = 19.dp,
                    )
                    Column {
                        Text(
                            text = "闪传文字 / 链接到电脑",
                            color = hw.textPrimary,
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = "直达 Mac 快传面板并同步写入跨端剪贴板",
                            color = hw.textSecondary,
                            fontSize = 11.5.sp,
                        )
                    }
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    HandworkBadge(
                        text = "${draft.length} 字",
                        tone = HandworkTone.PURPLE,
                    )
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.Close,
                        contentDescription = "关闭便签抽屉",
                        onClick = onDismiss,
                    )
                }
            }

            HandworkSoftInput(
                value = draft,
                onValueChange = onDraftChange,
                placeholder = "在此输入或粘贴多行文本、网址链接、会议纪要或代码片段…",
                singleLine = false,
                minHeight = 152.dp,
                fontSize = 14.sp,
                containerColor = hw.surface,
                focusRequester = focusRequester,
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "粘贴剪贴板并发送",
                    icon = Icons.Outlined.ContentPaste,
                    tintAccent = true,
                    onClick = onPasteAndSend,
                    modifier = Modifier.weight(1.1f),
                )
                HandworkPrimaryButton(
                    text = "立即发送",
                    icon = Icons.AutoMirrored.Outlined.Send,
                    enabled = draft.isNotBlank(),
                    onClick = onSendNow,
                    modifier = Modifier.weight(0.9f),
                )
            }

            Spacer(Modifier.height(10.dp))
        }
    }
}

/**
 * 实时流式传输任务卡片（展示上传/下载速率与丝滑圆角进度条）。
 */
@Composable
private fun RealtimeTransferJobCard(
    job: TransferJobItem,
    onDismissFailed: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val isFailed = job.status == TransferJobStatus.FAILED
    val isUpload = job.direction == TransferDirection.UPLOAD
    val tone = when {
        isFailed -> HandworkTone.DANGER
        isUpload -> HandworkTone.ACCENT
        else -> HandworkTone.LINK
    }
    val percentInt = (job.progress * 100f).toInt().coerceIn(0, 100)

    HandworkCard(
        borderColor = if (isFailed) hw.danger.copy(alpha = 0.38f) else hw.accent.copy(alpha = 0.30f),
        contentPadding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .weight(1f)
                    .padding(end = 8.dp),
            ) {
                HandworkIconBadge(
                    icon = if (isUpload) Icons.Outlined.CloudUpload else Icons.Outlined.CloudDownload,
                    tone = tone,
                    size = 36.dp,
                    cornerRadius = 10.dp,
                    iconSize = 18.dp,
                )
                Column {
                    Text(
                        text = job.fileName,
                        color = hw.textPrimary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = job.errorMessage
                            ?: "${if (isUpload) "正在发往 Mac" else "正在接收落盘"} · ${PuarFormatters.formatBytes(job.transferredBytes)} / ${PuarFormatters.formatBytes(job.totalBytes)}",
                        color = if (isFailed) hw.dangerInk else hw.textSecondary,
                        fontSize = 11.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                val badgeText = when (job.status) {
                    TransferJobStatus.QUEUED -> "排队中"
                    TransferJobStatus.RUNNING -> PuarFormatters.formatSpeed(job.bytesPerSecond)
                    TransferJobStatus.FAILED -> "传输中断"
                    TransferJobStatus.COMPLETED -> "已完成"
                }
                HandworkBadge(
                    text = badgeText,
                    tone = tone,
                )
                if (isFailed) {
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.Close,
                        contentDescription = "移除失败项",
                        size = 28.dp,
                        onClick = onDismissFailed,
                    )
                }
            }
        }

        if (!isFailed) {
            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                LinearProgressIndicator(
                    progress = { job.progress },
                    modifier = Modifier
                        .weight(1f)
                        .height(6.dp)
                        .clip(CircleShape),
                    color = hw.accent,
                    trackColor = hw.subtleSurface,
                )
                Text(
                    text = "$percentInt%",
                    color = hw.inkAccent,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                )
            }
        }
    }
}

/**
 * ③ 电脑发来待收收件箱（Mac Outbox）：
 * - 非空时醒目高亮展示，支持图片缩略图、彩色文件类型徽章、在线灯箱预览与多文件一键打包 ZIP 全部接收；
 * - 为空时收起为一行温润轻提示，保持首屏紧凑清爽。
 */
@Composable
private fun MacOutboxInboxSection(
    outboxItems: List<OutboxFileItem>,
    resolveThumbUrl: (String) -> String?,
    onRefresh: () -> Unit,
    onDownloadSingle: (OutboxFileItem) -> Unit,
    onDownloadAllZip: () -> Unit,
    onPreviewItem: (OutboxFileItem) -> Unit,
) {
    val hw = LocalHandworkColors.current

    if (outboxItems.isEmpty()) {
        // 为空时收起为单行温润轻提示卡片
        HandworkCard(
            containerColor = hw.surfaceElevated,
            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                    modifier = Modifier
                        .weight(1f)
                        .padding(end = 8.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.Inbox,
                        tone = HandworkTone.NEUTRAL,
                        size = 30.dp,
                        cornerRadius = 9.dp,
                        iconSize = 16.dp,
                    )
                    Text(
                        text = "电脑待收箱暂无新文件 · 在 Mac 端拖入文件即可在此秒收",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Refresh,
                    contentDescription = "刷新电脑待收箱",
                    size = 30.dp,
                    onClick = onRefresh,
                )
            }
        }
    } else {
        // 非空时醒目高亮展示待收箱卡片
        HandworkCard(
            elevated = true,
            containerColor = hw.surface,
            borderColor = hw.accent.copy(alpha = 0.45f),
            contentPadding = PaddingValues(15.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.Inbox,
                        tone = HandworkTone.ACCENT,
                        size = 36.dp,
                        cornerRadius = 10.dp,
                        iconSize = 18.dp,
                    )
                    Column {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = "电脑发来待收箱",
                                color = hw.textPrimary,
                                fontSize = 15.5.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            HandworkBadge(
                                text = "${outboxItems.size} 项待收",
                                tone = HandworkTone.ACCENT,
                                showDot = true,
                            )
                        }
                        Text(
                            text = "可在线预览原画媒体或直接流式接收至本机",
                            color = hw.textSecondary,
                            fontSize = 11.5.sp,
                        )
                    }
                }

                HandworkGhostIconButton(
                    icon = Icons.Outlined.Refresh,
                    contentDescription = "刷新待收队列",
                    tint = hw.inkAccent,
                    active = true,
                    size = 32.dp,
                    onClick = onRefresh,
                )
            }

            if (outboxItems.size > 1) {
                Spacer(Modifier.height(11.dp))
                HandworkPrimaryButton(
                    text = "一键打包 ZIP 全部接收（共 ${PuarFormatters.formatBytes(outboxItems.sumOf { it.size })}）",
                    icon = Icons.Outlined.Archive,
                    compact = true,
                    onClick = onDownloadAllZip,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            Spacer(Modifier.height(12.dp))

            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                outboxItems.forEach { item ->
                    val thumbUrl = if (item.isImage) resolveThumbUrl(item.id) else null
                    OutboxPendingFileRow(
                        item = item,
                        thumbUrl = thumbUrl,
                        onPreview = { onPreviewItem(item) },
                        onDownload = { onDownloadSingle(item) },
                    )
                }
            }
        }
    }
}

/**
 * 电脑待收收件箱单条文件行（支持图片实时缩略图与按扩展名区分的彩色图标徽章）。
 */
@Composable
private fun OutboxPendingFileRow(
    item: OutboxFileItem,
    thumbUrl: String?,
    onPreview: () -> Unit,
    onDownload: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val visual = remember(item.fileName, item.mimeType) {
        resolveFileCategoryVisual(item.fileName, item.mimeType)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(hw.softAccent.copy(alpha = if (hw.isDark) 0.28f else 0.45f))
            .border(0.8.dp, hw.accent.copy(alpha = 0.22f), RoundedCornerShape(12.dp))
            .clickable(
                enabled = item.isMediaPreviewable,
                role = Role.Button,
                onClick = onPreview,
            )
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (thumbUrl != null) {
            RemoteBitmapThumbnail(
                url = thumbUrl,
                fallbackVisual = visual,
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(role = Role.Button, onClick = onPreview),
            )
        } else {
            HandworkIconBadge(
                icon = visual.icon,
                tone = visual.tone,
                size = 44.dp,
                cornerRadius = 11.dp,
                iconSize = 21.dp,
            )
        }

        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = item.fileName,
                color = hw.textPrimary,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(3.dp))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                HandworkBadge(
                    text = visual.badgeLabel,
                    tone = visual.tone,
                )
                Text(
                    text = PuarFormatters.formatBytes(item.size),
                    color = hw.textSecondary,
                    fontSize = 11.5.sp,
                )
            }
        }

        if (item.isMediaPreviewable) {
            HandworkGhostIconButton(
                icon = Icons.Outlined.Visibility,
                contentDescription = "在线预览媒体",
                tint = hw.inkAccent,
                size = 32.dp,
                onClick = onPreview,
            )
        }

        HandworkPrimaryButton(
            text = "接收",
            icon = Icons.Outlined.CloudDownload,
            compact = true,
            onClick = onDownload,
        )
    }
}

/**
 * ④ 收发动态时间线单条交互卡片：
 * - 点击已接收本地图片直接弹出全屏双指缩放灯箱；
 * - 点击已接收本地视频直接弹出本地播放器弹窗；
 * - 点击其他文件调用系统关联应用打开；
 * - 配备精致紧凑的「打开」「分享」「删除记录」按钮组。
 */
@Composable
private fun TransferTimelineRecordCard(
    record: TransferHistoryEntity,
    workspace: PuarWorkspaceContainer,
    onPrimaryClick: (File?, FileCategoryVisual) -> Unit,
    onOpenFile: () -> Unit,
    onShareFile: () -> Unit,
    onDeleteRecord: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val isReceived = record.direction == TransferDirection.DOWNLOAD.name
    val localFile = remember(record.savedPath) {
        workspace.resolveLocalTransferFile(record.savedPath)
    }
    val visual = remember(record.fileName) {
        resolveFileCategoryVisual(record.fileName, PuarFormatters.guessMimeType(record.fileName))
    }
    val formattedTime = remember(record.completedAt) {
        formatFriendlyTransferTime(record.completedAt)
    }

    HandworkCard(
        contentPadding = PaddingValues(13.dp),
        onClick = { onPrimaryClick(localFile, visual) },
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            // 左侧：本地图片展示真实采样微缩图，本地视频叠加播放角标，其他展示彩色类型底座
            if (localFile != null && visual.isImage) {
                LocalImageThumbnailBox(
                    file = localFile,
                    fallbackVisual = visual,
                    modifier = Modifier
                        .size(44.dp)
                        .clip(RoundedCornerShape(11.dp)),
                )
            } else if (localFile != null && visual.isVideo) {
                Box(contentAlignment = Alignment.BottomEnd) {
                    HandworkIconBadge(
                        icon = visual.icon,
                        tone = visual.tone,
                        size = 44.dp,
                        cornerRadius = 11.dp,
                        iconSize = 21.dp,
                    )
                    Box(
                        modifier = Modifier
                            .size(16.dp)
                            .clip(CircleShape)
                            .background(hw.accent),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.PlayArrow,
                            contentDescription = null,
                            tint = hw.onAccent,
                            modifier = Modifier.size(11.dp),
                        )
                    }
                }
            } else {
                HandworkIconBadge(
                    icon = visual.icon,
                    tone = visual.tone,
                    size = 44.dp,
                    cornerRadius = 11.dp,
                    iconSize = 21.dp,
                )
            }

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = record.fileName,
                    color = hw.textPrimary,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    HandworkBadge(
                        text = if (isReceived) "已接收" else "已发送",
                        tone = if (isReceived) HandworkTone.ACCENT else HandworkTone.LINK,
                    )
                    Text(
                        text = "${PuarFormatters.formatBytes(record.sizeBytes)} · ${record.peerDeviceName} · $formattedTime",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        HorizontalDivider(
            thickness = 0.6.dp,
            color = hw.stroke.copy(alpha = 0.72f),
            modifier = Modifier.padding(top = 10.dp, bottom = 8.dp),
        )

        // 底部紧凑操作栏：左侧可预览轻提示，右侧「打开」「分享」「删除记录」按钮组
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            val quickHint = when {
                localFile != null && visual.isImage -> "点击卡片缩放预览原图"
                localFile != null && visual.isVideo -> "点击卡片直接播放视频"
                localFile != null -> "已保存至本机快传目录"
                isReceived -> "本地文件已移动"
                else -> "已直传至电脑端"
            }
            Text(
                text = quickHint,
                color = hw.textTertiary,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .padding(end = 6.dp),
            )

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                TimelineCompactActionPill(
                    label = "打开",
                    icon = Icons.Outlined.FolderOpen,
                    tone = HandworkTone.ACCENT,
                    onClick = onOpenFile,
                )
                TimelineCompactActionPill(
                    label = "分享",
                    icon = Icons.Outlined.Share,
                    tone = HandworkTone.NEUTRAL,
                    onClick = onShareFile,
                )
                TimelineCompactActionPill(
                    label = "删除记录",
                    icon = Icons.Outlined.DeleteOutline,
                    tone = HandworkTone.DANGER,
                    onClick = onDeleteRecord,
                )
            }
        }
    }
}

/**
 * 历史记录卡片专用的高颜值紧凑操作微胶囊按钮。
 */
@Composable
private fun TimelineCompactActionPill(
    label: String,
    icon: ImageVector,
    tone: HandworkTone,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val fill = tone.fillColor(hw)
    val ink = tone.inkColor(hw)
    val shape = RoundedCornerShape(8.dp)

    Row(
        modifier = Modifier
            .clip(shape)
            .background(fill)
            .border(0.7.dp, ink.copy(alpha = 0.20f), shape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.5.dp),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = label,
            tint = ink,
            modifier = Modifier.size(12.5.dp),
        )
        Text(
            text = label,
            color = ink,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/**
 * 异步采样加载本地图片微缩图（防止原画大图撑爆内存）。
 */
@Composable
private fun LocalImageThumbnailBox(
    file: File,
    fallbackVisual: FileCategoryVisual,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val thumbBitmap by produceState<Bitmap?>(initialValue = null, key1 = file.absolutePath) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                var sample = 1
                while (bounds.outWidth / sample > 180 || bounds.outHeight / sample > 180) {
                    sample *= 2
                }
                BitmapFactory.decodeFile(
                    file.absolutePath,
                    BitmapFactory.Options().apply { inSampleSize = sample },
                )
            }.getOrNull()
        }
    }

    val bmp = thumbBitmap
    if (bmp != null) {
        Image(
            bitmap = bmp.asImageBitmap(),
            contentDescription = file.name,
            contentScale = ContentScale.Crop,
            modifier = modifier
                .background(hw.subtleSurface)
                .border(0.8.dp, hw.stroke, RoundedCornerShape(11.dp)),
        )
    } else {
        HandworkIconBadge(
            icon = fallbackVisual.icon,
            tone = fallbackVisual.tone,
            size = 44.dp,
            cornerRadius = 11.dp,
            iconSize = 21.dp,
        )
    }
}

/**
 * 异步加载电脑 Outbox 远端缩略图（`/api/outbox/thumb/<id>`）。
 */
@Composable
private fun RemoteBitmapThumbnail(
    url: String,
    fallbackVisual: FileCategoryVisual,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    var loadFailed by remember(url) { mutableStateOf(false) }
    val bitmap by produceState<Bitmap?>(initialValue = null, key1 = url) {
        val loaded = withContext(Dispatchers.IO) {
            runCatching {
                val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 4_000
                    readTimeout = 8_000
                }
                try {
                    if (conn.responseCode == 200) {
                        conn.inputStream.use { BitmapFactory.decodeStream(it) }
                    } else {
                        null
                    }
                } finally {
                    conn.disconnect()
                }
            }.getOrNull()
        }
        if (loaded == null) loadFailed = true
        value = loaded
    }

    val bmp = bitmap
    when {
        bmp != null -> {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = modifier
                    .background(hw.surface)
                    .border(0.8.dp, hw.stroke, RoundedCornerShape(10.dp)),
            )
        }
        loadFailed -> {
            HandworkIconBadge(
                icon = fallbackVisual.icon,
                tone = fallbackVisual.tone,
                size = 44.dp,
                cornerRadius = 10.dp,
                iconSize = 21.dp,
            )
        }
        else -> {
            Box(
                modifier = modifier.background(hw.surface),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(16.dp),
                    strokeWidth = 2.dp,
                    color = hw.accent,
                )
            }
        }
    }
}

/**
 * 电脑 Outbox 在线图片灯箱（支持双指缩放）与音视频流媒体预览弹窗（`/api/outbox/preview/<id>`）。
 */
@Composable
private fun OutboxMediaPreviewDialog(
    item: OutboxFileItem,
    previewUrl: String,
    onDownload: () -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    val remoteBitmap by produceState<Bitmap?>(initialValue = null, key1 = previewUrl, key2 = item.isImage) {
        if (!item.isImage) {
            value = null
            return@produceState
        }
        value = withContext(Dispatchers.IO) {
            runCatching {
                val conn = (URL(previewUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 5_000
                    readTimeout = 12_000
                }
                try {
                    if (conn.responseCode == 200) {
                        conn.inputStream.use { BitmapFactory.decodeStream(it) }
                    } else {
                        null
                    }
                } finally {
                    conn.disconnect()
                }
            }.getOrNull()
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        HandworkCard(
            modifier = Modifier.fillMaxWidth(0.94f),
            elevated = true,
            cornerRadius = 20.dp,
            contentPadding = PaddingValues(16.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .padding(end = 8.dp),
                ) {
                    Text(
                        text = item.fileName,
                        color = hw.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "${PuarFormatters.formatBytes(item.size)} · 电脑端在线直览",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                    )
                }
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Close,
                    contentDescription = "关闭预览",
                    onClick = onDismiss,
                )
            }

            Spacer(Modifier.height(12.dp))

            if (item.isImage) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(340.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(hw.canvas)
                        .pointerInput(previewUrl) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                scale = (scale * zoom).coerceIn(1f, 4f)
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
                    val bmp = remoteBitmap
                    if (bmp != null) {
                        Image(
                            bitmap = bmp.asImageBitmap(),
                            contentDescription = item.fileName,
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
                        CircularProgressIndicator(
                            modifier = Modifier.size(26.dp),
                            strokeWidth = 2.4.dp,
                            color = hw.accent,
                        )
                    }
                }
            } else {
                AndroidView(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(260.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.Black),
                    factory = { ctx ->
                        VideoView(ctx).apply {
                            val controller = MediaController(ctx)
                            controller.setAnchorView(this)
                            setMediaController(controller)
                            setVideoURI(Uri.parse(previewUrl))
                            setOnPreparedListener { mp -> mp.start() }
                        }
                    },
                )
            }

            Spacer(Modifier.height(14.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "关闭",
                    onClick = onDismiss,
                )
                Spacer(Modifier.width(10.dp))
                HandworkPrimaryButton(
                    text = "接收保存到手机",
                    icon = Icons.Outlined.CloudDownload,
                    onClick = onDownload,
                )
            }
        }
    }
}

/**
 * 已接收本地视频直接播放弹窗（内置播放控制条、一键分享与关闭按钮）。
 */
@Composable
private fun LocalVideoPlayerDialog(
    videoFile: File,
    title: String,
    onShare: () -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        HandworkCard(
            modifier = Modifier.fillMaxWidth(0.94f),
            elevated = true,
            cornerRadius = 20.dp,
            contentPadding = PaddingValues(16.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .padding(end = 8.dp),
                ) {
                    Text(
                        text = title,
                        color = hw.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "${PuarFormatters.formatBytes(videoFile.length())} · 本机原画播放",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                    )
                }
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Close,
                    contentDescription = "关闭播放器",
                    onClick = onDismiss,
                )
            }

            Spacer(Modifier.height(12.dp))

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(280.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color.Black),
                contentAlignment = Alignment.Center,
            ) {
                AndroidView(
                    modifier = Modifier.fillMaxSize(),
                    factory = { ctx ->
                        VideoView(ctx).apply {
                            val controller = MediaController(ctx)
                            controller.setAnchorView(this)
                            setMediaController(controller)
                            setVideoURI(Uri.fromFile(videoFile))
                            setOnPreparedListener { mp -> mp.start() }
                        }
                    },
                )
            }

            Spacer(Modifier.height(14.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "分享导出",
                    icon = Icons.Outlined.Share,
                    tintAccent = true,
                    onClick = onShare,
                )
                Spacer(Modifier.width(10.dp))
                HandworkPrimaryButton(
                    text = "完成",
                    onClick = onDismiss,
                )
            }
        }
    }
}

/**
 * 根据文件名扩展名与 MIME 类型匹配对应的彩色图标徽章规格。
 */
private fun resolveFileCategoryVisual(fileName: String, mimeType: String): FileCategoryVisual {
    val ext = fileName.substringAfterLast('.', "").lowercase(Locale.ROOT)
    return when {
        mimeType.startsWith("image/", ignoreCase = true) ||
            ext in setOf("jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "svg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Image,
                tone = HandworkTone.IMAGE,
                badgeLabel = ext.uppercase(Locale.ROOT).ifBlank { "图片" },
                isImage = true,
                isVideo = false,
            )

        mimeType.startsWith("video/", ignoreCase = true) ||
            ext in setOf("mp4", "mov", "m4v", "mkv", "webm", "avi", "3gp") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Videocam,
                tone = HandworkTone.PURPLE,
                badgeLabel = ext.uppercase(Locale.ROOT).ifBlank { "视频" },
                isImage = false,
                isVideo = true,
            )

        mimeType.startsWith("audio/", ignoreCase = true) ||
            ext in setOf("mp3", "m4a", "wav", "flac", "aac", "ogg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.MusicNote,
                tone = HandworkTone.PURPLE,
                badgeLabel = ext.uppercase(Locale.ROOT).ifBlank { "音频" },
                isImage = false,
                isVideo = false,
            )

        ext == "pdf" || mimeType.equals("application/pdf", ignoreCase = true) ->
            FileCategoryVisual(
                icon = Icons.Outlined.PictureAsPdf,
                tone = HandworkTone.DANGER,
                badgeLabel = "PDF",
                isImage = false,
                isVideo = false,
            )

        ext in setOf("zip", "rar", "7z", "tar", "gz", "bz2", "xz", "dmg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Archive,
                tone = HandworkTone.WARNING,
                badgeLabel = ext.uppercase(Locale.ROOT),
                isImage = false,
                isVideo = false,
            )

        ext in setOf("kt", "kts", "swift", "java", "py", "js", "ts", "tsx", "json", "yaml", "yml", "sh", "html", "css", "sql", "md") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Code,
                tone = HandworkTone.SNIPPET,
                badgeLabel = ext.uppercase(Locale.ROOT),
                isImage = false,
                isVideo = false,
            )

        else ->
            FileCategoryVisual(
                icon = Icons.Outlined.Description,
                tone = HandworkTone.LINK,
                badgeLabel = ext.uppercase(Locale.ROOT).take(6).ifBlank { "文件" },
                isImage = false,
                isVideo = false,
            )
    }
}

private val TIME_ONLY_FORMATTER: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")
private val DATE_TIME_FORMATTER: DateTimeFormatter = DateTimeFormatter.ofPattern("MM-dd HH:mm")

/**
 * 将完成时间戳格式化为温润易读的中文时间标签。
 */
private fun formatFriendlyTransferTime(epochMillis: Long): String {
    if (epochMillis <= 0L) return "刚刚"
    val now = System.currentTimeMillis()
    val diffSec = (now - epochMillis) / 1000L
    if (diffSec < 45L) return "刚刚"
    if (diffSec < 3600L) return "${(diffSec / 60L).coerceAtLeast(1L)} 分钟前"

    return runCatching {
        val zone = ZoneId.systemDefault()
        val zdt = Instant.ofEpochMilli(epochMillis).atZone(zone)
        val today = LocalDate.now(zone)
        val targetDate = zdt.toLocalDate()
        when (targetDate) {
            today -> "今天 ${zdt.format(TIME_ONLY_FORMATTER)}"
            today.minusDays(1) -> "昨天 ${zdt.format(TIME_ONLY_FORMATTER)}"
            else -> zdt.format(DATE_TIME_FORMATTER)
        }
    }.getOrDefault("最近")
}
