package com.tiwei.puar.ui.transfer

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.MediaController
import android.widget.VideoView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.tiwei.puar.protocol.OutboxFileItem
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.TransferDirection
import com.tiwei.puar.protocol.TransferJobItem
import com.tiwei.puar.protocol.TransferJobStatus
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.theme.HandworkCard
import com.tiwei.puar.ui.theme.HandworkPillBadge
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

/**
 * 双向高速流式文件快传主页面：
 * - 手机发电脑：系统相册多选照片/原画视频、系统文件选择器多选任意大文件、快速发送纯文本；
 * - 电脑发手机：待收队列（含 `/api/outbox/thumb/<id>` 图片缩略图、`/api/outbox/preview/<id>` 在线灯箱与音视频预览、单文件流式下载与多文件无压缩 ZIP 归档下载）。
 */
@Composable
fun TransferTabScreen(
    workspace: PuarWorkspaceContainer,
    onRequestPairSheet: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val scope = rememberCoroutineScope()
    val outboxItems by workspace.outboxItems.collectAsState()
    val jobs by workspace.transferJobs.collectAsState()
    val history by workspace.transferHistory.collectAsState()

    var quickText by remember { mutableStateOf("") }
    var previewingItem by remember { mutableStateOf<OutboxFileItem?>(null) }

    // 系统相册原图与原画视频多选器
    val mediaPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(maxItems = 30),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    // 系统任意大文件多选器
    val documentPickerLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        if (uris.isNotEmpty()) {
            workspace.enqueueUploadUris(uris)
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // 1. 发送文件与原画媒体到电脑
        item {
            HandworkCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column {
                        Text("发送到 Mac 电脑", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                        Text("分块流式直传，支持 GB 级 4K 原画视频与多文件并发", fontSize = 12.sp, color = hw.inkSecondary)
                    }
                    HandworkPillBadge(text = "零内存膨胀")
                }
                Spacer(Modifier.height(14.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Button(
                        onClick = {
                            mediaPickerLauncher.launch(
                                PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
                            )
                        },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.Outlined.PhotoLibrary, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("照片 / 视频")
                    }
                    FilledTonalButton(
                        onClick = { documentPickerLauncher.launch(arrayOf("*/*")) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.Outlined.FolderOpen, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("任意文件")
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    OutlinedTextField(
                        value = quickText,
                        onValueChange = { quickText = it },
                        placeholder = { Text("输入链接或文字直达电脑剪贴板…", fontSize = 13.sp) },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(
                        enabled = quickText.isNotBlank(),
                        onClick = {
                            val textToSend = quickText
                            quickText = ""
                            workspace.sendQuickTextToComputer(textToSend)
                        },
                    ) {
                        Icon(Icons.AutoMirrored.Outlined.Send, contentDescription = "发送文字", tint = hw.pineAccent)
                    }
                }
            }
        }

        // 2. 电脑发往手机的待收文件队列
        item {
            HandworkCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("电脑待发文件（Outbox）", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                        Text("在电脑端将文件拖入 Puar 快传即可在此预览或接收", fontSize = 12.sp, color = hw.inkSecondary)
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (outboxItems.size > 1) {
                            TextButton(onClick = { workspace.downloadAllOutboxAsArchive() }) {
                                Icon(Icons.Outlined.Archive, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("全部归档下载")
                            }
                        }
                        IconButton(onClick = { scope.launch { workspace.refreshOutbox(silent = false) } }) {
                            Icon(Icons.Outlined.Refresh, contentDescription = "刷新待收队列", tint = hw.pineAccent)
                        }
                    }
                }

                Spacer(Modifier.height(8.dp))
                if (outboxItems.isEmpty()) {
                    Text(
                        text = "当前暂无电脑待发文件。也可在其他 App 点击「分享 → Puar」直接发送文件到电脑。",
                        fontSize = 12.5.sp,
                        color = hw.inkSecondary,
                    )
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        outboxItems.forEach { item ->
                            OutboxItemRow(
                                item = item,
                                thumbUrl = if (item.isImage) workspace.getOutboxThumbUrl(item.id) else null,
                                onPreview = { previewingItem = item },
                                onDownload = { workspace.downloadOutboxItem(item) },
                            )
                        }
                    }
                }
            }
        }

        // 3. 正在传输与本会话进度队列
        if (jobs.isNotEmpty()) {
            item {
                Text(
                    text = "传输进度（${jobs.size}）",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = hw.inkSecondary,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
            items(jobs, key = { it.id }) { job ->
                TransferJobCard(job)
            }
        }

        // 4. 最近传输历史记录
        if (history.isNotEmpty()) {
            item {
                Text(
                    text = "最近收发记录",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = hw.inkSecondary,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
            items(history.take(20), key = { it.id }) { rec ->
                HandworkCard(contentPadding = 12.dp) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = rec.fileName,
                                fontWeight = FontWeight.Medium,
                                color = hw.inkPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "${if (rec.direction == "UPLOAD") "发往" else "收自"} ${rec.peerDeviceName} · ${PuarFormatters.formatBytes(rec.sizeBytes)}",
                                fontSize = 11.5.sp,
                                color = hw.inkSecondary,
                            )
                        }
                        HandworkPillBadge(
                            text = if (rec.direction == "UPLOAD") "已发送" else "已落盘",
                        )
                    }
                }
            }
        }
    }

    // 在线媒体灯箱预览弹窗（/api/outbox/preview/<id>）
    previewingItem?.let { item ->
        val previewUrl = workspace.getOutboxPreviewUrl(item.id)
        if (previewUrl != null) {
            OutboxMediaPreviewDialog(
                item = item,
                previewUrl = previewUrl,
                onDownload = {
                    workspace.downloadOutboxItem(item)
                    previewingItem = null
                },
                onDismiss = { previewingItem = null },
            )
        }
    }
}

@Composable
private fun OutboxItemRow(
    item: OutboxFileItem,
    thumbUrl: String?,
    onPreview: () -> Unit,
    onDownload: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(hw.subtleSurface)
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (thumbUrl != null) {
            RemoteBitmapImage(
                url = thumbUrl,
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { onPreview() },
            )
            Spacer(Modifier.width(10.dp))
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = item.fileName,
                fontWeight = FontWeight.Medium,
                color = hw.inkPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = "${PuarFormatters.formatBytes(item.size)} · ${item.mimeType}",
                fontSize = 11.5.sp,
                color = hw.inkSecondary,
            )
        }
        if (item.isMediaPreviewable) {
            IconButton(onClick = onPreview) {
                Icon(Icons.Outlined.Visibility, contentDescription = "在线预览", tint = hw.inkSecondary)
            }
        }
        FilledTonalButton(
            onClick = onDownload,
            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
        ) {
            Icon(Icons.Outlined.CloudDownload, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
            Text("接收", fontSize = 12.5.sp)
        }
    }
}

@Composable
private fun TransferJobCard(job: TransferJobItem) {
    val hw = LocalHandworkColors.current
    HandworkCard(contentPadding = 14.dp) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                Icon(
                    imageVector = if (job.direction == TransferDirection.UPLOAD) Icons.Outlined.CloudUpload else Icons.Outlined.CloudDownload,
                    contentDescription = null,
                    tint = hw.pineAccent,
                    modifier = Modifier.size(20.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = job.fileName,
                    fontWeight = FontWeight.SemiBold,
                    color = hw.inkPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            val badgeText = when (job.status) {
                TransferJobStatus.QUEUED -> "排队中"
                TransferJobStatus.RUNNING -> PuarFormatters.formatSpeed(job.bytesPerSecond)
                TransferJobStatus.COMPLETED -> "已完成"
                TransferJobStatus.FAILED -> "失败"
            }
            HandworkPillBadge(
                text = badgeText,
                backgroundColor = if (job.status == TransferJobStatus.FAILED) Color(0xFFFDE8E9) else hw.pineSoft,
                contentColor = if (job.status == TransferJobStatus.FAILED) hw.dangerRed else hw.pineAccent,
            )
        }
        Spacer(Modifier.height(8.dp))
        LinearProgressIndicator(
            progress = { job.progress },
            modifier = Modifier
                .fillMaxWidth()
                .height(6.dp)
                .clip(RoundedCornerShape(3.dp)),
            color = hw.pineAccent,
            trackColor = hw.subtleSurface,
        )
        Spacer(Modifier.height(4.dp))
        Text(
            text = job.errorMessage ?: "${PuarFormatters.formatBytes(job.transferredBytes)} / ${PuarFormatters.formatBytes(job.totalBytes)}",
            fontSize = 11.5.sp,
            color = if (job.errorMessage != null) hw.dangerRed else hw.inkSecondary,
        )
    }
}

@Composable
private fun RemoteBitmapImage(
    url: String,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Crop,
) {
    val hw = LocalHandworkColors.current
    val bitmap by produceState<Bitmap?>(initialValue = null, key1 = url) {
        value = withContext(Dispatchers.IO) {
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
    }

    Box(
        modifier = modifier.background(hw.cardSurface),
        contentAlignment = Alignment.Center,
    ) {
        val bmp = bitmap
        if (bmp != null) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = null,
                contentScale = contentScale,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
        }
    }
}

@Composable
private fun OutboxMediaPreviewDialog(
    item: OutboxFileItem,
    previewUrl: String,
    onDownload: () -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth(0.94f)
                .clip(RoundedCornerShape(20.dp))
                .background(hw.cardSurface)
                .padding(16.dp),
        ) {
            Text(item.fileName, fontWeight = FontWeight.Bold, color = hw.inkPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(12.dp))
            if (item.isImage) {
                RemoteBitmapImage(
                    url = previewUrl,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(340.dp)
                        .clip(RoundedCornerShape(12.dp)),
                )
            } else {
                AndroidView(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(260.dp)
                        .clip(RoundedCornerShape(12.dp)),
                    factory = { ctx ->
                        VideoView(ctx).apply {
                            val controller = MediaController(ctx)
                            controller.setAnchorView(this)
                            setMediaController(controller)
                            setVideoURI(Uri.parse(previewUrl))
                            start()
                        }
                    },
                )
            }
            Spacer(Modifier.height(14.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
            ) {
                OutlinedButton(onClick = onDismiss) { Text("关闭") }
                Spacer(Modifier.width(10.dp))
                Button(onClick = onDownload) { Text("保存到手机") }
            }
        }
    }
}
