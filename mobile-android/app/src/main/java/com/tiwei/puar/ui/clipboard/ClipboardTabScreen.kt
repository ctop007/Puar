package com.tiwei.puar.ui.clipboard

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccessibilityNew
import androidx.compose.material.icons.outlined.BubbleChart
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPasteGo
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.service.FloatingQuickPasteManager
import com.tiwei.puar.service.PuarQuickInputAccessibilityService
import com.tiwei.puar.ui.theme.HandworkCard
import com.tiwei.puar.ui.theme.HandworkPillBadge
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.launch

/**
 * 跨端剪贴板、电脑端常用片段同步、Android 前台保活与边缘悬浮速贴控制台页面。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ClipboardTabScreen(
    workspace: PuarWorkspaceContainer,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val config by workspace.clipboardConfig.collectAsState()
    val allClips by workspace.allClipEntries.collectAsState()
    val snippetGroups by workspace.snippetGroups.collectAsState()
    val snippets by workspace.snippets.collectAsState()
    val bgEnabled by workspace.backgroundServiceEnabled.collectAsState()
    val bubbleEnabled by workspace.floatingBubbleEnabled.collectAsState()
    val a11yRunning by PuarQuickInputAccessibilityService.isServiceRunning.collectAsState()

    var selectedSubTab by remember { mutableIntStateOf(0) } // 0:电脑剪贴板 1:本机历史 2:常用片段
    var searchQuery by remember { mutableStateOf("") }
    var selectedGroupId by remember { mutableStateOf<String?>(null) }
    var showConsoleExpanded by remember { mutableStateOf(true) }

    // Android 13+ 通知权限申请器（用于常驻前台服务通知卡片）
    val notifPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { _ ->
        workspace.setBackgroundServiceEnabled(true)
    }

    // 悬浮窗权限授权返回后自动开启悬浮速贴球
    val overlaySettingLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        if (FloatingQuickPasteManager.canDrawOverlays(context)) {
            workspace.setFloatingBubbleEnabled(true)
        }
    }

    val macClips = remember(allClips, searchQuery) {
        val q = searchQuery.trim().lowercase()
        allClips.filter { it.origin == SyncClipEntry.ORIGIN_MAC }
            .filter { q.isEmpty() || it.text.orEmpty().lowercase().contains(q) || it.mediaFileName.orEmpty().lowercase().contains(q) }
    }
    val phoneClips = remember(allClips, searchQuery) {
        val q = searchQuery.trim().lowercase()
        allClips.filter { it.origin == SyncClipEntry.ORIGIN_PHONE }
            .filter { q.isEmpty() || it.text.orEmpty().lowercase().contains(q) || it.mediaFileName.orEmpty().lowercase().contains(q) }
    }
    val filteredSnippets = remember(snippets, searchQuery, selectedGroupId) {
        val q = searchQuery.trim().lowercase()
        snippets.filter { s ->
            val groupMatch = selectedGroupId == null || s.groupId == selectedGroupId
            val queryMatch = q.isEmpty() ||
                s.name.lowercase().contains(q) ||
                s.groupName.lowercase().contains(q) ||
                s.text.lowercase().contains(q)
            groupMatch && queryMatch
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // 1. 后台保活、悬浮速贴球与无障碍直填控制台
        item {
            HandworkCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("跨端剪贴板与悬浮速贴", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                        Text("在任意 App 输入时点按悬浮球，一键填入电脑剪贴板与常用片段", fontSize = 12.sp, color = hw.inkSecondary)
                    }
                    OutlinedButton(
                        onClick = { showConsoleExpanded = !showConsoleExpanded },
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Text(if (showConsoleExpanded) "收起设置" else "保活设置", fontSize = 11.5.sp)
                    }
                }

                // 电脑端主控配置状态展示胶囊
                Spacer(Modifier.height(10.dp))
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    HandworkPillBadge(text = "上限 ${config.normalizedMaxCount} 条")
                    val enabledTypes = buildList {
                        if (config.syncText) add("文本")
                        if (config.syncImage) add("图片")
                        if (config.syncVideo) add("视频")
                    }
                    HandworkPillBadge(
                        text = if (!config.enabled || enabledTypes.isEmpty()) "电脑已关闭同步" else "类型：${enabledTypes.joinToString("/")}",
                    )
                    HandworkPillBadge(
                        text = if (config.syncSnippets) "常用片段已开启" else "常用片段未开启",
                        backgroundColor = hw.subtleSurface,
                        contentColor = hw.inkSecondary,
                    )
                }

                if (showConsoleExpanded) {
                    Spacer(Modifier.height(12.dp))
                    HorizontalDivider(color = hw.cardBorder)
                    Spacer(Modifier.height(10.dp))

                    // 开关 1：轻量后台常驻前台服务
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Outlined.NotificationsActive, contentDescription = null, tint = hw.pineAccent, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(10.dp))
                            Column {
                                Text("轻量前台服务后台保活", fontWeight = FontWeight.Medium, fontSize = 14.sp, color = hw.inkPrimary)
                                Text("极低功耗 dataSync 常驻，通知栏一键同步剪贴板与开关速贴球", fontSize = 11.5.sp, color = hw.inkSecondary)
                            }
                        }
                        Switch(
                            checked = bgEnabled,
                            onCheckedChange = { checked ->
                                if (checked && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                    ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                                ) {
                                    notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                } else {
                                    workspace.setBackgroundServiceEnabled(checked)
                                }
                            },
                        )
                    }

                    Spacer(Modifier.height(10.dp))

                    // 开关 2：边缘吸附悬浮速贴球
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Outlined.BubbleChart, contentDescription = null, tint = hw.pineAccent, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(10.dp))
                            Column {
                                Text("边缘吸附轻量悬浮速贴球", fontWeight = FontWeight.Medium, fontSize = 14.sp, color = hw.inkPrimary)
                                Text("任意界面点击展开半透明速贴面板，也可从通知栏「Puar 速贴」磁贴唤起", fontSize = 11.5.sp, color = hw.inkSecondary)
                            }
                        }
                        Switch(
                            checked = bubbleEnabled && FloatingQuickPasteManager.canDrawOverlays(context),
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
                    }

                    Spacer(Modifier.height(10.dp))

                    // 开关 3：可选无障碍焦点输入框直接填入服务
                    val a11yEnabled = a11yRunning || PuarQuickInputAccessibilityService.isEnabledInSettings(context)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Outlined.AccessibilityNew, contentDescription = null, tint = hw.pineAccent, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(10.dp))
                            Column {
                                Text("无障碍焦点输入框直填（可选）", fontWeight = FontWeight.Medium, fontSize = 14.sp, color = hw.inkPrimary)
                                Text(
                                    if (a11yEnabled) "已启用 · 点击速贴面板条目直接上屏填入" else "未开启时自动写入剪贴板并提示粘贴",
                                    fontSize = 11.5.sp,
                                    color = if (a11yEnabled) hw.pineAccent else hw.inkSecondary,
                                )
                            }
                        }
                        FilledTonalButton(
                            onClick = {
                                context.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                            },
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                        ) {
                            Text(if (a11yEnabled) "已开启" else "去开启", fontSize = 12.sp)
                        }
                    }
                }

                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Button(
                        onClick = { workspace.pushCurrentSystemClipboard(silent = false) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.Outlined.ContentPasteGo, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("发送当前剪贴板到电脑")
                    }
                    OutlinedButton(
                        onClick = { scope.launch { workspace.syncClipboardNow(silent = false) } },
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.Outlined.Sync, contentDescription = "拉取电脑剪贴板", modifier = Modifier.size(18.dp))
                    }
                }
            }
        }

        // 2. 搜索与「电脑剪贴板 / 本机历史 / 常用片段」切换
        item {
            OutlinedTextField(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                placeholder = { Text("搜索电脑剪贴板、手机历史或常用片段…", fontSize = 13.sp) },
                leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null) },
                singleLine = true,
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier.fillMaxWidth(),
            )
        }

        item {
            TabRow(
                selectedTabIndex = selectedSubTab,
                containerColor = hw.cardSurface,
                contentColor = hw.pineAccent,
                modifier = Modifier.clip(RoundedCornerShape(12.dp)),
            ) {
                Tab(
                    selected = selectedSubTab == 0,
                    onClick = { selectedSubTab = 0 },
                    text = { Text("电脑 (${macClips.size})", fontSize = 13.sp) },
                )
                Tab(
                    selected = selectedSubTab == 1,
                    onClick = { selectedSubTab = 1 },
                    text = { Text("手机 (${phoneClips.size})", fontSize = 13.sp) },
                )
                Tab(
                    selected = selectedSubTab == 2,
                    onClick = { selectedSubTab = 2 },
                    text = { Text("常用片段 (${snippets.size})", fontSize = 13.sp) },
                )
            }
        }

        when (selectedSubTab) {
            0 -> {
                if (macClips.isEmpty()) {
                    item {
                        HandworkCard {
                            Text("暂无电脑端同步的剪贴板内容。连接电脑后会自动拉取电脑最新复制的文字与图片。", fontSize = 13.sp, color = hw.inkSecondary)
                        }
                    }
                } else {
                    items(macClips, key = { it.id }) { clip ->
                        ClipEntryCard(
                            entry = clip,
                            onCopy = {
                                scope.launch {
                                    val outcome = workspace.quickUseClipEntry(clip, preferDirectInsert = false)
                                    workspace.postToast(outcome.feedbackMessage)
                                }
                            },
                        )
                    }
                }
            }

            1 -> {
                if (phoneClips.isEmpty()) {
                    item {
                        HandworkCard {
                            Text("暂无手机剪贴板历史，点击上方「发送当前剪贴板到电脑」即可采集并同步到 Mac。", fontSize = 13.sp, color = hw.inkSecondary)
                        }
                    }
                } else {
                    items(phoneClips, key = { it.id }) { clip ->
                        ClipEntryCard(
                            entry = clip,
                            onCopy = {
                                scope.launch {
                                    val outcome = workspace.quickUseClipEntry(clip, preferDirectInsert = false)
                                    workspace.postToast(outcome.feedbackMessage)
                                }
                            },
                        )
                    }
                }
            }

            2 -> {
                if (!config.syncSnippets) {
                    item {
                        HandworkCard {
                            Text("电脑端当前未开启「同步常用片段」，可在 Mac 端 Puar「设置 → 剪贴板 → 手机剪贴板互通」中按需开启。", fontSize = 13.sp, color = hw.inkSecondary)
                        }
                    }
                } else {
                    if (snippetGroups.isNotEmpty()) {
                        item {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                FilterChip(
                                    selected = selectedGroupId == null,
                                    onClick = { selectedGroupId = null },
                                    label = { Text("全部分组", fontSize = 12.sp) },
                                )
                                snippetGroups.forEach { g ->
                                    FilterChip(
                                        selected = selectedGroupId == g.id,
                                        onClick = { selectedGroupId = if (selectedGroupId == g.id) null else g.id },
                                        label = { Text(g.name, fontSize = 12.sp) },
                                    )
                                }
                            }
                        }
                    }
                    if (filteredSnippets.isEmpty()) {
                        item {
                            HandworkCard {
                                Text("暂无匹配的常用片段。", fontSize = 13.sp, color = hw.inkSecondary)
                            }
                        }
                    } else {
                        items(filteredSnippets, key = { it.id }) { snip ->
                            SnippetItemCard(
                                snippet = snip,
                                onCopy = {
                                    val outcome = workspace.quickUsePlainText(snip.text, preferDirectInsert = false)
                                    workspace.postToast(outcome.feedbackMessage)
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ClipEntryCard(
    entry: SyncClipEntry,
    onCopy: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val thumbBitmap = remember(entry.thumbnailBase64) {
        entry.thumbnailBase64?.takeIf { it.isNotBlank() }?.let { b64 ->
            runCatching {
                val bytes = Base64.decode(b64, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            }.getOrNull()
        }
    }

    HandworkCard(contentPadding = 14.dp, onClick = onCopy) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                HandworkPillBadge(
                    text = when (entry.kind) {
                        SyncClipEntry.KIND_IMAGE -> "图片"
                        SyncClipEntry.KIND_VIDEO -> "视频"
                        else -> "文本"
                    },
                )
                Text(entry.deviceName, fontSize = 12.sp, color = hw.inkSecondary)
                if (entry.mediaSize != null && entry.mediaSize > 0) {
                    Text("· ${PuarFormatters.formatBytes(entry.mediaSize)}", fontSize = 11.5.sp, color = hw.inkSecondary)
                }
            }
            Icon(Icons.Outlined.ContentCopy, contentDescription = "复制使用", tint = hw.pineAccent, modifier = Modifier.size(17.dp))
        }

        Spacer(Modifier.height(8.dp))
        if (thumbBitmap != null) {
            Image(
                bitmap = thumbBitmap.asImageBitmap(),
                contentDescription = "剪贴板媒体预览",
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(140.dp)
                    .clip(RoundedCornerShape(10.dp)),
            )
            if (!entry.mediaFileName.isNullOrBlank()) {
                Spacer(Modifier.height(4.dp))
                Text(entry.mediaFileName, fontSize = 12.sp, color = hw.inkSecondary)
            }
        } else {
            Text(
                text = entry.text?.takeIf { it.isNotBlank() } ?: entry.mediaFileName ?: "多媒体剪贴板条目",
                fontSize = 14.sp,
                color = hw.inkPrimary,
                maxLines = 5,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun SnippetItemCard(
    snippet: SyncSnippet,
    onCopy: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    HandworkCard(contentPadding = 14.dp, onClick = onCopy) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (snippet.groupName.isNotBlank()) {
                    HandworkPillBadge(text = snippet.groupName)
                }
                Text(snippet.name, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp, color = hw.inkPrimary)
            }
            Icon(Icons.Outlined.ContentCopy, contentDescription = "一键复制片段", tint = hw.pineAccent, modifier = Modifier.size(17.dp))
        }
        Spacer(Modifier.height(6.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(hw.subtleSurface)
                .padding(10.dp),
        ) {
            Text(
                text = snippet.text,
                fontSize = 13.5.sp,
                color = hw.inkPrimary,
                maxLines = 4,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
