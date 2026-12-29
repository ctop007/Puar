package com.tiwei.puar.ui.transfer

import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.MediaController
import android.widget.VideoView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.tiwei.puar.data.TransferHistoryEntity
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.OutboxFileItem
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.TransferDirection
import com.tiwei.puar.protocol.TransferJobItem
import com.tiwei.puar.protocol.TransferJobStatus
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkFullscreenImageViewer
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkHeaderIconButton
import com.tiwei.puar.ui.components.HandworkIconBadge
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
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
 * 收发记录极轻筛选枚举。
 */
private enum class TransferHistoryFilter(val label: String) {
    ALL("全部"),
    RECEIVED("收到"),
    SENT("发出"),
}

/**
 * 文件扩展名视觉图标与柔和色阶规格。
 */
@Immutable
private data class FileCategoryVisual(
    val icon: ImageVector,
    val tone: HandworkTone,
    val isImage: Boolean,
    val isVideo: Boolean,
)

/**
 * Puar 按需进入的全屏二级「跨端快传」页面：
 * - 平时收起隐藏在全站顶栏无感入口内，需要传文件或收到电脑文件时一键直达；
 * - 顶部返回键 + 大气「快传」标题 + 仅在有记录/待收时的更多菜单（无底栏干扰）；
 * - 主体为待接收队列、实时传输进度与 20dp 无框浮卡收发流，底部停靠整体悬浮 28dp 大胶囊快传坞。
 */
@Composable
fun TransferTabScreen(
    workspace: PuarWorkspaceContainer,
    onBack: () -> Unit,
    onRequestPairSheet: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val connectionState by workspace.connectionState.collectAsState()
    val outboxItems by workspace.outboxItems.collectAsState()
    val jobs by workspace.transferJobs.collectAsState()
    val history by workspace.transferHistory.collectAsState()

    var historyFilter by rememberSaveable { mutableStateOf(TransferHistoryFilter.ALL) }
    var showQuickTextSheet by rememberSaveable { mutableStateOf(false) }
    var quickTextDraft by rememberSaveable { mutableStateOf("") }
    var showTopMoreMenu by remember { mutableStateOf(false) }

    var previewingOutboxItem by remember { mutableStateOf<OutboxFileItem?>(null) }
    var viewingLocalImage by remember { mutableStateOf<Pair<File, TransferHistoryEntity>?>(null) }
    var playingLocalVideo by remember { mutableStateOf<Pair<File, TransferHistoryEntity>?>(null) }

    BackHandler(onBack = onBack)

    // 系统相册原图与原画视频多选器
    val mediaPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(maxItems = 50),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    // 系统任意文件多选器
    val documentPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    val activeOrFailedJobs = remember(jobs) {
        jobs.filter {
            it.status == TransferJobStatus.RUNNING ||
                it.status == TransferJobStatus.QUEUED ||
                it.status == TransferJobStatus.FAILED
        }
    }

    val filteredHistory = remember(history, historyFilter) {
        when (historyFilter) {
            TransferHistoryFilter.ALL -> history
            TransferHistoryFilter.RECEIVED -> history.filter { it.direction == TransferDirection.DOWNLOAD.name }
            TransferHistoryFilter.SENT -> history.filter { it.direction == TransferDirection.UPLOAD.name }
        }
    }

    val peerMacName = when (val st = connectionState) {
        is PuarConnectionState.Connected -> st.computer.deviceName
        is PuarConnectionState.Searching -> st.paired.deviceName
        is PuarConnectionState.Verifying -> st.paired.deviceName
        else -> "电脑"
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas)
            .navigationBarsPadding(),
    ) {
        // 1. 全屏二级页极简顶栏（返回键 + 「快传」标题 + 仅在有记录或待收时显示更多操作）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .height(58.dp)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.weight(1f),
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
                Text(
                    text = "快传",
                    color = hw.textPrimary,
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.4).sp,
                    maxLines = 1,
                )
            }

            if (history.isNotEmpty() || outboxItems.isNotEmpty()) {
                Box {
                    HandworkHeaderIconButton(
                        icon = Icons.Outlined.MoreHoriz,
                        contentDescription = "快传更多操作",
                        onClick = { showTopMoreMenu = true },
                    )
                    DropdownMenu(
                        expanded = showTopMoreMenu,
                        onDismissRequest = { showTopMoreMenu = false },
                        modifier = Modifier.background(hw.surfaceElevated),
                    ) {
                        DropdownMenuItem(
                            text = { Text("刷新待接收队列", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.Outlined.Refresh,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(18.dp),
                                )
                            },
                            onClick = {
                                showTopMoreMenu = false
                                scope.launch { workspace.refreshOutbox(silent = false) }
                            },
                        )
                        if (history.isNotEmpty()) {
                            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                            DropdownMenuItem(
                                text = { Text("清空收发记录", color = hw.dangerInk, fontSize = 13.5.sp) },
                                leadingIcon = {
                                    Icon(
                                        imageVector = Icons.Outlined.DeleteOutline,
                                        contentDescription = null,
                                        tint = hw.dangerInk,
                                        modifier = Modifier.size(18.dp),
                                    )
                                },
                                onClick = {
                                    showTopMoreMenu = false
                                    workspace.clearAllTransferHistory()
                                },
                            )
                        }
                    }
                }
            }
        }

        // 2. 主体内容流（占 85%+ 屏幕空间）
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 条件性单行轻提示：仅 Unpaired 或 AuthRevoked 时显示，已连接/重连中完全不占空间
            if (connectionState is PuarConnectionState.Unpaired || connectionState is PuarConnectionState.AuthRevoked) {
                item(key = "unpaired_inline_notice") {
                    TransferPairingInlineNotice(
                        isRevoked = connectionState is PuarConnectionState.AuthRevoked,
                        onOpenPairSheet = onRequestPairSheet,
                    )
                }
            }

            // 条件性「待接收队列」卡片（仅电脑有待发文件时自然浮现）
            if (outboxItems.isNotEmpty()) {
                item(key = "pending_outbox_card") {
                    PendingOutboxQueueCard(
                        macName = peerMacName,
                        outboxItems = outboxItems,
                        resolveThumbUrl = { id -> workspace.getOutboxThumbUrl(id) },
                        onDownloadSingle = { item -> workspace.downloadOutboxItem(item) },
                        onDownloadAllZip = { workspace.downloadAllOutboxAsArchive() },
                        onPreviewItem = { item -> previewingOutboxItem = item },
                    )
                }
            }

            // 条件性「传输中」紧凑进度条
            if (activeOrFailedJobs.isNotEmpty()) {
                items(activeOrFailedJobs, key = { "job_${it.id}" }) { job ->
                    CompactTransferJobRow(
                        job = job,
                        onDismissFailed = { workspace.deleteTransferHistoryItem(job.id) },
                    )
                }
            }

            // 收发记录筛选栏（无边框软胶囊，仅存在记录时出现）
            if (history.isNotEmpty()) {
                item(key = "history_filter_row") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TransferHistoryFilter.entries.forEach { filter ->
                                val selected = historyFilter == filter
                                Box(
                                    modifier = Modifier
                                        .height(32.dp)
                                        .let { mod ->
                                            if (!selected && !hw.isDark) {
                                                mod.shadow(
                                                    elevation = 1.5.dp,
                                                    shape = CircleShape,
                                                    ambientColor = Color.Black.copy(alpha = 0.04f),
                                                    spotColor = Color.Black.copy(alpha = 0.04f),
                                                )
                                            } else {
                                                mod
                                            }
                                        }
                                        .clip(CircleShape)
                                        .background(if (selected) hw.softAccent else hw.surface)
                                        .clickable(role = Role.Tab) { historyFilter = filter }
                                        .padding(horizontal = 14.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        text = filter.label,
                                        color = if (selected) hw.inkAccent else hw.textSecondary,
                                        fontSize = 12.5.sp,
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                        maxLines = 1,
                                    )
                                }
                            }
                        }

                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Refresh,
                            contentDescription = "刷新待收队列",
                            size = 32.dp,
                            onClick = { scope.launch { workspace.refreshOutbox(silent = false) } },
                        )
                    }
                }
            }

            // 收发记录列表或空气感温柔空态
            if (filteredHistory.isEmpty()) {
                item(key = "transfer_clean_empty") {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 28.dp, vertical = 84.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        // 双层柔和主题色弥散光晕圆环
                        Box(
                            modifier = Modifier.size(96.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Canvas(modifier = Modifier.fillMaxSize()) {
                                drawCircle(
                                    brush = Brush.radialGradient(
                                        colors = listOf(
                                            hw.softAccent.copy(alpha = if (hw.isDark) 0.72f else 0.95f),
                                            hw.softAccent.copy(alpha = 0f),
                                        ),
                                        center = Offset(size.width / 2f, size.height / 2f),
                                        radius = size.minDimension / 2f,
                                    ),
                                )
                            }
                            Box(
                                modifier = Modifier
                                    .size(64.dp)
                                    .clip(CircleShape)
                                    .background(hw.softAccent.copy(alpha = if (hw.isDark) 0.55f else 0.78f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.SwapHoriz,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(28.dp),
                                )
                            }
                        }

                        Text(
                            text = when (historyFilter) {
                                TransferHistoryFilter.ALL -> "局域网极速直传"
                                TransferHistoryFilter.RECEIVED -> "暂无收到的文件"
                                TransferHistoryFilter.SENT -> "暂无发出的文件"
                            },
                            color = hw.textPrimary,
                            fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold,
                            textAlign = TextAlign.Center,
                        )

                        Text(
                            text = when (historyFilter) {
                                TransferHistoryFilter.ALL -> "相册原图、视频、文件与文字，同网秒达电脑"
                                TransferHistoryFilter.RECEIVED -> "在电脑端发送的文件会自动出现在这里"
                                TransferHistoryFilter.SENT -> "使用下方快传坞即可一键直传至电脑"
                            },
                            color = hw.textSecondary,
                            fontSize = 13.5.sp,
                            lineHeight = 20.sp,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            } else {
                items(filteredHistory, key = { "hist_${it.id}" }) { record ->
                    CleanTransferHistoryRowCard(
                        record = record,
                        workspace = workspace,
                        onPrimaryClick = { localFile, visual ->
                            when {
                                localFile != null && visual.isImage -> viewingLocalImage = localFile to record
                                localFile != null && visual.isVideo -> playingLocalVideo = localFile to record
                                else -> workspace.openTransferredFile(context, record.savedPath, record.fileName)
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

            item(key = "transfer_list_tail_spacer") {
                Spacer(Modifier.height(6.dp))
            }
        }

        // 3. 底部停靠式「快传操作栏」（紧贴底栏上方，高 ~58dp，3 按钮在 360dp 窄屏绝不换行）
        TransferBottomActionBar(
            onPickPhotosAndVideos = {
                mediaPickerLauncher.launch(
                    PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
                )
            },
            onPickFiles = {
                documentPickerLauncher.launch(arrayOf("*/*"))
            },
            onSendText = {
                showQuickTextSheet = true
            },
        )
    }

    // 极简「发一段文字给电脑」底部弹窗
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
                    workspace.postToast("系统剪贴板暂无可发送的文字")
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

    // 电脑待收文件在线图片灯箱 / 音视频预览弹窗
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

    // 已接收本地原图双指缩放全屏查看器
    viewingLocalImage?.let { (file, rec) ->
        HandworkFullscreenImageViewer(
            imageFile = file,
            title = rec.fileName,
            onShare = { workspace.shareTransferredFile(context, rec.savedPath, rec.fileName) },
            onDismiss = { viewingLocalImage = null },
        )
    }

    // 已接收本地视频直接播放弹窗
    playingLocalVideo?.let { (file, rec) ->
        LocalVideoPlayerDialog(
            videoFile = file,
            title = rec.fileName,
            onShare = { workspace.shareTransferredFile(context, rec.savedPath, rec.fileName) },
            onDismiss = { playingLocalVideo = null },
        )
    }
}

/**
 * 仅在未绑定或信任失效时出现的 44dp 单行圆角轻提示条。
 */
@Composable
private fun TransferPairingInlineNotice(
    isRevoked: Boolean,
    onOpenPairSheet: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(18.dp)
    val bg = if (isRevoked) hw.dangerSoft else hw.surface
    val message = if (isRevoked) {
        "电脑信任已变更 · 请重新扫码授权"
    } else {
        "未绑定电脑 · 扫码一次绑定，此后同网自动直连"
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .shadow(
                elevation = if (hw.isDark) 0.dp else 2.dp,
                shape = shape,
                ambientColor = Color.Black.copy(alpha = 0.05f),
                spotColor = Color.Black.copy(alpha = 0.05f),
            )
            .clip(shape)
            .background(bg)
            .let { mod ->
                if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.055f), shape) else mod
            }
            .clickable(role = Role.Button, onClick = onOpenPairSheet)
            .padding(start = 14.dp, end = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (isRevoked) {
            Icon(
                imageVector = Icons.Outlined.WarningAmber,
                contentDescription = null,
                tint = hw.dangerInk,
                modifier = Modifier.size(16.dp),
            )
        } else {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(hw.accent),
            )
        }
        Text(
            text = message,
            color = if (isRevoked) hw.dangerInk else hw.textSecondary,
            fontSize = 12.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Box(
            modifier = Modifier
                .clip(CircleShape)
                .background(if (isRevoked) hw.danger else hw.softAccent)
                .padding(horizontal = 10.dp, vertical = 4.dp),
        ) {
            Text(
                text = if (isRevoked) "去重绑" else "去绑定",
                color = if (isRevoked) Color.White else hw.inkAccent,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

/**
 * 条件性「待接收队列」卡片（来自 Mac 的待签收文件，多于 1 个提供打包 ZIP）。
 */
@Composable
private fun PendingOutboxQueueCard(
    macName: String,
    outboxItems: List<OutboxFileItem>,
    resolveThumbUrl: (String) -> String?,
    onDownloadSingle: (OutboxFileItem) -> Unit,
    onDownloadAllZip: () -> Unit,
    onPreviewItem: (OutboxFileItem) -> Unit,
) {
    val hw = LocalHandworkColors.current
    HandworkCard(
        elevated = true,
        cornerRadius = 20.dp,
        contentPadding = PaddingValues(15.dp),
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
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(hw.accent),
                )
                Text(
                    text = "来自 $macName · ${outboxItems.size} 个文件",
                    color = hw.textPrimary,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (outboxItems.size > 1) {
                Spacer(Modifier.width(8.dp))
                HandworkSecondaryButton(
                    text = "打包下载 ZIP",
                    icon = Icons.Outlined.Archive,
                    compact = true,
                    tintAccent = true,
                    onClick = onDownloadAllZip,
                )
            }
        }

        Spacer(Modifier.height(10.dp))

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            outboxItems.forEach { item ->
                val visual = remember(item.fileName, item.mimeType) {
                    resolveFileCategoryVisual(item.fileName, item.mimeType)
                }
                val thumbUrl = if (item.isImage) resolveThumbUrl(item.id) else null

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(11.dp))
                        .background(hw.canvas)
                        .clickable(
                            enabled = item.isMediaPreviewable,
                            role = Role.Button,
                            onClick = { onPreviewItem(item) },
                        )
                        .padding(9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (thumbUrl != null) {
                        RemoteBitmapThumbnail(
                            url = thumbUrl,
                            fallbackVisual = visual,
                            modifier = Modifier
                                .size(42.dp)
                                .clip(RoundedCornerShape(9.dp)),
                        )
                    } else {
                        HandworkIconBadge(
                            icon = visual.icon,
                            tone = visual.tone,
                            size = 42.dp,
                            cornerRadius = 10.dp,
                            iconSize = 20.dp,
                        )
                    }

                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = item.fileName,
                            color = hw.textPrimary,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = PuarFormatters.formatBytes(item.size) +
                                if (item.isMediaPreviewable) " · 点击预览" else "",
                            color = hw.textSecondary,
                            fontSize = 11.5.sp,
                            maxLines = 1,
                        )
                    }

                    HandworkPrimaryButton(
                        text = "接收",
                        compact = true,
                        onClick = { onDownloadSingle(item) },
                    )
                }
            }
        }
    }
}

/**
 * 条件性「传输中 / 失败」紧凑进度条卡片。
 */
@Composable
private fun CompactTransferJobRow(
    job: TransferJobItem,
    onDismissFailed: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val isFailed = job.status == TransferJobStatus.FAILED
    val progress = if (job.totalBytes > 0L) {
        (job.transferredBytes.toFloat() / job.totalBytes.toFloat()).coerceIn(0f, 1f)
    } else {
        0f
    }
    val pct = (progress * 100f).toInt().coerceIn(0, 100)
    val directionLabel = if (job.direction == TransferDirection.UPLOAD) "发送中" else "接收中"

    HandworkCard(
        borderColor = if (isFailed) hw.danger.copy(alpha = 0.32f) else hw.accent.copy(alpha = 0.28f),
        contentPadding = PaddingValues(horizontal = 13.dp, vertical = 10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = job.fileName,
                color = hw.textPrimary,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .padding(end = 8.dp),
            )
            if (isFailed) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = "失败",
                        color = hw.dangerInk,
                        fontSize = 11.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.Close,
                        contentDescription = "移除失败记录",
                        size = 24.dp,
                        onClick = onDismissFailed,
                    )
                }
            } else {
                val speedText = if (job.bytesPerSecond > 0.0) {
                    "${PuarFormatters.formatBytes(job.bytesPerSecond.toLong())}/s · "
                } else {
                    ""
                }
                Text(
                    text = "$directionLabel · $speedText$pct%",
                    color = hw.inkAccent,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
            }
        }

        Spacer(Modifier.height(6.dp))

        if (isFailed) {
            Text(
                text = job.errorMessage?.takeIf { it.isNotBlank() } ?: "传输中断，请确认局域网连接后重试",
                color = hw.dangerInk,
                fontSize = 11.5.sp,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        } else {
            LinearProgressIndicator(
                progress = { progress },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(4.dp)
                    .clip(CircleShape),
                color = hw.accent,
                trackColor = hw.subtleSurface,
            )
        }
    }
}

/**
 * 清爽单行高密度收发记录卡片：
 * 左侧 44dp 圆角真实缩略图或类型图标，中间文件名（最多 2 行）+ 大小·收/发方向·友好时间，右侧分享图标与更多菜单。
 */
@Composable
private fun CleanTransferHistoryRowCard(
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
    var showMenu by remember { mutableStateOf(false) }

    HandworkCard(
        cornerRadius = 20.dp,
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
        onClick = { onPrimaryClick(localFile, visual) },
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // 左侧 48dp 大圆角缩略图 / 视频播放角标 / 柔和类型图标
            if (localFile != null && visual.isImage) {
                LocalImageThumbnailBox(
                    file = localFile,
                    fallbackVisual = visual,
                    modifier = Modifier
                        .size(48.dp)
                        .clip(RoundedCornerShape(14.dp)),
                )
            } else if (localFile != null && visual.isVideo) {
                Box(contentAlignment = Alignment.BottomEnd) {
                    HandworkIconBadge(
                        icon = visual.icon,
                        tone = visual.tone,
                        size = 48.dp,
                        cornerRadius = 14.dp,
                        iconSize = 22.dp,
                    )
                    Box(
                        modifier = Modifier
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(hw.accent),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.PlayArrow,
                            contentDescription = null,
                            tint = hw.onAccent,
                            modifier = Modifier.size(12.dp),
                        )
                    }
                }
            } else {
                HandworkIconBadge(
                    icon = visual.icon,
                    tone = visual.tone,
                    size = 48.dp,
                    cornerRadius = 14.dp,
                    iconSize = 22.dp,
                )
            }

            // 中间：文件名（最多 2 行）+ 大小·方向·时间
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = record.fileName,
                    color = hw.textPrimary,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    lineHeight = 19.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(3.dp))
                val dirSymbol = if (isReceived) "收到" else "发出"
                Text(
                    text = "${PuarFormatters.formatBytes(record.sizeBytes)} · $dirSymbol · $formattedTime",
                    color = hw.textTertiary,
                    fontSize = 11.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            // 右侧极简分享图标 + 更多菜单
            Row(verticalAlignment = Alignment.CenterVertically) {
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Share,
                    contentDescription = "分享文件",
                    size = 32.dp,
                    onClick = onShareFile,
                )
                Box {
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.MoreHoriz,
                        contentDescription = "更多操作",
                        size = 32.dp,
                        onClick = { showMenu = true },
                    )
                    DropdownMenu(
                        expanded = showMenu,
                        onDismissRequest = { showMenu = false },
                        modifier = Modifier.background(hw.surfaceElevated),
                    ) {
                        DropdownMenuItem(
                            text = { Text("打开文件", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.Outlined.FolderOpen,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onOpenFile()
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("分享导出", color = hw.textPrimary, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.Outlined.Share,
                                    contentDescription = null,
                                    tint = hw.textSecondary,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onShareFile()
                            },
                        )
                        HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                        DropdownMenuItem(
                            text = { Text("删除记录", color = hw.dangerInk, fontSize = 13.5.sp) },
                            leadingIcon = {
                                Icon(
                                    imageVector = Icons.Outlined.DeleteOutline,
                                    contentDescription = null,
                                    tint = hw.dangerInk,
                                    modifier = Modifier.size(17.dp),
                                )
                            },
                            onClick = {
                                showMenu = false
                                onDeleteRecord()
                            },
                        )
                    }
                }
            }
        }
    }
}

/**
 * 底部整体悬浮圆角快传坞：
 * - 整合进悬浮于底栏上方的 28dp 全圆角纯白/深墨大胶囊底座（水平边距 16dp，带柔和微投影，内边距 6dp）；
 * - 左侧主题色实心主胶囊「照片视频」（带轻彩影），中间无边框轻柔触控区「文件」，右侧无边框轻柔触控区「发文字」；
 * - 360dp 窄屏与大字体下绝不换行挤压。
 */
@Composable
private fun TransferBottomActionBar(
    onPickPhotosAndVideos: () -> Unit,
    onPickFiles: () -> Unit,
    onSendText: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val dockShape = RoundedCornerShape(28.dp)

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(hw.canvas)
            .padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 10.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(
                    elevation = if (hw.isDark) 0.dp else 5.dp,
                    shape = dockShape,
                    ambientColor = Color.Black.copy(alpha = 0.06f),
                    spotColor = Color.Black.copy(alpha = 0.07f),
                )
                .clip(dockShape)
                .background(hw.surface)
                .let { mod ->
                    if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.06f), dockShape) else mod
                }
                .padding(6.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // 左侧主胶囊：照片视频（实心主题色 + 柔和彩影）
            Row(
                modifier = Modifier
                    .weight(1.24f)
                    .height(44.dp)
                    .shadow(
                        elevation = if (hw.isDark) 0.dp else 4.dp,
                        shape = CircleShape,
                        ambientColor = hw.accent.copy(alpha = 0.25f),
                        spotColor = hw.accent.copy(alpha = 0.35f),
                    )
                    .clip(CircleShape)
                    .background(
                        Brush.linearGradient(
                            colors = listOf(hw.accent, hw.accentHover),
                        ),
                    )
                    .clickable(role = Role.Button, onClick = onPickPhotosAndVideos)
                    .padding(horizontal = 10.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    imageVector = Icons.Outlined.PhotoLibrary,
                    contentDescription = null,
                    tint = hw.onAccent,
                    modifier = Modifier.size(17.dp),
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    text = "照片视频",
                    color = hw.onAccent,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    softWrap = false,
                )
            }

            // 中间无边框柔和触控区：文件
            Row(
                modifier = Modifier
                    .weight(0.88f)
                    .height(44.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onPickFiles)
                    .padding(horizontal = 8.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    imageVector = Icons.Outlined.FolderOpen,
                    contentDescription = null,
                    tint = hw.textPrimary,
                    modifier = Modifier.size(17.dp),
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    text = "文件",
                    color = hw.textPrimary,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    softWrap = false,
                )
            }

            // 极轻内分隔竖线
            Box(
                modifier = Modifier
                    .width(0.8.dp)
                    .height(18.dp)
                    .background(hw.stroke),
            )

            // 右侧无边框柔和触控区：发文字
            Row(
                modifier = Modifier
                    .weight(0.94f)
                    .height(44.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onSendText)
                    .padding(horizontal = 8.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    imageVector = Icons.Outlined.Edit,
                    contentDescription = null,
                    tint = hw.textPrimary,
                    modifier = Modifier.size(17.dp),
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    text = "发文字",
                    color = hw.textPrimary,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
    }
}

/**
 * 极简「发一段文字给电脑」底部弹窗（内置粘贴剪贴板并发送快捷动作）。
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
                    .padding(top = 10.dp, bottom = 4.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .width(36.dp)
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
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = "发一段文字给电脑",
                    color = hw.textPrimary,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(start = 4.dp),
                )
                HandworkGhostIconButton(
                    icon = Icons.Outlined.Close,
                    contentDescription = "关闭",
                    onClick = onDismiss,
                )
            }

            HandworkCard(
                cornerRadius = 20.dp,
                contentPadding = PaddingValues(14.dp),
            ) {
                HandworkSoftInput(
                    value = draft,
                    onValueChange = onDraftChange,
                    placeholder = "输入要发往电脑的文字、网址或验证码…",
                    singleLine = false,
                    borderless = true,
                    minHeight = 112.dp,
                    focusRequester = focusRequester,
                )
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "粘贴剪贴板并发送",
                    icon = Icons.Outlined.ContentPaste,
                    onClick = onPasteAndSend,
                    modifier = Modifier.weight(1.1f),
                )
                HandworkPrimaryButton(
                    text = "发送",
                    icon = Icons.AutoMirrored.Outlined.Send,
                    enabled = draft.trim().isNotEmpty(),
                    onClick = onSendNow,
                    modifier = Modifier.weight(0.75f),
                )
            }
        }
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
            modifier = modifier.background(hw.subtleSurface),
        )
    } else {
        HandworkIconBadge(
            icon = fallbackVisual.icon,
            tone = fallbackVisual.tone,
            size = 44.dp,
            cornerRadius = 10.dp,
            iconSize = 20.dp,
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
                modifier = modifier.background(hw.subtleSurface),
            )
        }
        loadFailed -> {
            HandworkIconBadge(
                icon = fallbackVisual.icon,
                tone = fallbackVisual.tone,
                size = 42.dp,
                cornerRadius = 10.dp,
                iconSize = 20.dp,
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
                        text = "${PuarFormatters.formatBytes(item.size)} · 电脑端在线预览",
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
 * 根据文件名扩展名与 MIME 类型匹配柔和视觉规格。
 */
private fun resolveFileCategoryVisual(fileName: String, mimeType: String): FileCategoryVisual {
    val ext = fileName.substringAfterLast('.', "").lowercase(Locale.ROOT)
    return when {
        mimeType.startsWith("image/", ignoreCase = true) ||
            ext in setOf("jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "svg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Image,
                tone = HandworkTone.IMAGE,
                isImage = true,
                isVideo = false,
            )

        mimeType.startsWith("video/", ignoreCase = true) ||
            ext in setOf("mp4", "mov", "m4v", "mkv", "webm", "avi", "3gp") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Videocam,
                tone = HandworkTone.PURPLE,
                isImage = false,
                isVideo = true,
            )

        mimeType.startsWith("audio/", ignoreCase = true) ||
            ext in setOf("mp3", "m4a", "wav", "flac", "aac", "ogg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.MusicNote,
                tone = HandworkTone.PURPLE,
                isImage = false,
                isVideo = false,
            )

        ext == "pdf" || mimeType.equals("application/pdf", ignoreCase = true) ->
            FileCategoryVisual(
                icon = Icons.Outlined.PictureAsPdf,
                tone = HandworkTone.DANGER,
                isImage = false,
                isVideo = false,
            )

        ext in setOf("zip", "rar", "7z", "tar", "gz", "bz2", "xz", "dmg") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Archive,
                tone = HandworkTone.WARNING,
                isImage = false,
                isVideo = false,
            )

        ext in setOf("kt", "kts", "swift", "java", "py", "js", "ts", "tsx", "json", "yaml", "yml", "sh", "html", "css", "sql", "md") ->
            FileCategoryVisual(
                icon = Icons.Outlined.Code,
                tone = HandworkTone.SNIPPET,
                isImage = false,
                isVideo = false,
            )

        else ->
            FileCategoryVisual(
                icon = Icons.Outlined.Description,
                tone = HandworkTone.LINK,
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
