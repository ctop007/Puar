package com.tiwei.puar.ui.organizer

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.LruCache
import android.widget.MediaController
import android.widget.VideoView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items as staggeredItems
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckBox
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatQuote
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.HorizontalRule
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.KeyboardHide
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.ViewAgenda
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.SyncMediaRef
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkCompactSearchField
import com.tiwei.puar.ui.components.HandworkDestructiveButton
import com.tiwei.puar.ui.components.HandworkFilterPill
import com.tiwei.puar.ui.components.HandworkFullscreenImageViewer
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkHeaderIconButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkTabHeader
import com.tiwei.puar.ui.components.TransferIncomingFloatStrip
import com.tiwei.puar.ui.theme.HandworkExtendedColors
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.vault.MarkdownBlock
import com.tiwei.puar.vault.MarkdownMediaParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.UUID

/**
 * 列表排序策略枚举：支持按最近修改时间或按标题字母序切换（置顶笔记始终优先置顶）。
 */
private enum class NoteSortMode(val label: String) {
    RECENT_UPDATED("最近修改"),
    BY_TITLE("按标题");

    fun next(): NoteSortMode = when (this) {
        RECENT_UPDATED -> BY_TITLE
        BY_TITLE -> RECENT_UPDATED
    }
}

/**
 * 待授权后继续执行的相机拍摄动作类型。
 */
private enum class PendingCameraCaptureKind {
    PHOTO,
    VIDEO,
}

/**
 * 笔记草稿保存快照模型，用于精确判断文稿是否产生未落盘改动。
 */
@Immutable
private data class NoteDraftSnapshot(
    val id: String,
    val title: String,
    val body: String,
    val tags: List<String>,
    val pinned: Boolean,
    val persistedOnce: Boolean,
)

/**
 * 标签聚合计数项模型。
 */
@Immutable
private data class NoteTagStat(
    val tag: String,
    val count: Int,
)

/**
 * 图床缩略图与海报全局轻量内存缓存池（上限约 20MB，避免滑动列表重复解码并防止大图内存溢出）。
 */
private object VaultThumbnailMemoryCache {
    private const val MAX_CACHE_KB = 20 * 1024
    private val cache = object : LruCache<String, Bitmap>(MAX_CACHE_KB) {
        override fun sizeOf(key: String, value: Bitmap): Int {
            return (value.byteCount / 1024).coerceAtLeast(1)
        }
    }

    fun get(key: String): Bitmap? = synchronized(cache) { cache.get(key) }

    fun put(key: String, bitmap: Bitmap) {
        synchronized(cache) {
            cache.put(key, bitmap)
        }
    }
}

/**
 * 沉浸式跨端图床笔记主视图：
 * - 列表态：支持全文检索、排序切换、双向增量同步、标签计数胶囊筛选、纯文本清洗摘要与 68x68dp 图床封面缩略图；
 * - 详情态：全屏无边框沉浸式纸张画布，支持阅读与编辑丝滑切换、交互式标签流、图床媒体胶片条、悬浮毛玻璃创作栏、
 *   高颜值代码块一键复制、阅读态交互式任务复选框及高清原图/内联视频播放。
 */
@Composable
fun NotesTabScreen(
    workspace: PuarWorkspaceContainer,
    externalSelectedNoteId: String?,
    onClearExternalSelection: () -> Unit,
    onDetailModeChanged: (Boolean) -> Unit = {},
    pendingTransferCount: Int = 0,
    activeTransferJobCount: Int = 0,
    onOpenTransfer: () -> Unit = {},
    onOpenSettings: () -> Unit,
) {
    val connectionState by workspace.connectionState.collectAsState()
    val activeRecords by workspace.activeDeskRecords.collectAsState()
    val isSyncingNotes by workspace.isSyncingNotes.collectAsState()

    val allNotes = remember(activeRecords) {
        activeRecords.filter { it.kind == SyncDeskRecord.KIND_NOTE && it.deletedAt == null }
    }

    var searchQuery by remember { mutableStateOf("") }
    var selectedTag by remember { mutableStateOf<String?>(null) }
    var sortMode by remember { mutableStateOf(NoteSortMode.RECENT_UPDATED) }

    // 当前处于详情画布中的笔记基准对象与初始模式（为空时展示列表态）
    var openedNoteSeed by remember { mutableStateOf<SyncDeskRecord?>(null) }
    var openedPreferEdit by remember { mutableStateOf(false) }
    var openedIsFreshNew by remember { mutableStateOf(false) }

    LaunchedEffect(openedNoteSeed?.id) {
        onDetailModeChanged(openedNoteSeed != null)
    }

    // 统计所有笔记中的合并标签及每个标签下的文章篇数
    val tagStats = remember(allNotes) {
        val counter = linkedMapOf<String, Int>()
        allNotes.forEach { note ->
            val merged = MarkdownMediaParser.extractInlineTags(note.body, note.tags)
            merged.forEach { tag ->
                counter[tag] = (counter[tag] ?: 0) + 1
            }
        }
        counter.entries
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key.lowercase(Locale.ROOT) })
            .map { NoteTagStat(tag = it.key, count = it.value) }
    }

    // 若当前选中的筛选标签已无任何对应文章，自动回退至「全部」
    LaunchedEffect(tagStats, selectedTag) {
        val current = selectedTag ?: return@LaunchedEffect
        if (tagStats.none { it.tag == current }) {
            selectedTag = null
        }
    }

    // 响应来自待办关联笔记等外部传入的指定笔记打开请求
    LaunchedEffect(externalSelectedNoteId, allNotes) {
        val targetId = externalSelectedNoteId ?: return@LaunchedEffect
        val matched = allNotes.firstOrNull { it.id == targetId }
        if (matched != null) {
            openedNoteSeed = matched
            openedPreferEdit = matched.body.isBlank()
            openedIsFreshNew = false
            onClearExternalSelection()
        } else {
            delay(650L)
            val retryMatched = workspace.activeDeskRecords.value.firstOrNull {
                it.id == targetId && it.kind == SyncDeskRecord.KIND_NOTE && it.deletedAt == null
            }
            if (retryMatched != null) {
                openedNoteSeed = retryMatched
                openedPreferEdit = retryMatched.body.isBlank()
                openedIsFreshNew = false
            } else {
                workspace.postToast("未找到该关联笔记或已被移除")
            }
            onClearExternalSelection()
        }
    }

    val filteredNotes = remember(allNotes, searchQuery, selectedTag, sortMode) {
        val cleanQuery = searchQuery.trim()
        val tagQuery = cleanQuery.removePrefix("#").trim()
        val filtered = allNotes.filter { note ->
            val noteTags = MarkdownMediaParser.extractInlineTags(note.body, note.tags)
            val matchesTag = selectedTag == null || noteTags.any { it.equals(selectedTag, ignoreCase = false) }
            val matchesSearch = if (cleanQuery.isEmpty()) {
                true
            } else {
                note.title.contains(cleanQuery, ignoreCase = true) ||
                    note.body.contains(cleanQuery, ignoreCase = true) ||
                    (tagQuery.isNotEmpty() && noteTags.any { it.contains(tagQuery, ignoreCase = true) })
            }
            matchesTag && matchesSearch
        }

        when (sortMode) {
            NoteSortMode.RECENT_UPDATED -> filtered.sortedWith(
                compareByDescending<SyncDeskRecord> { it.pinned }
                    .thenByDescending { it.updated }
                    .thenBy { it.title.lowercase(Locale.ROOT) },
            )
            NoteSortMode.BY_TITLE -> filtered.sortedWith(
                compareByDescending<SyncDeskRecord> { it.pinned }
                    .thenBy { it.title.lowercase(Locale.ROOT) }
                    .thenByDescending { it.updated },
            )
        }
    }

    val activeSeed = openedNoteSeed
    AnimatedContent(
        targetState = activeSeed?.id,
        transitionSpec = {
            fadeIn(animationSpec = tween(200)) togetherWith fadeOut(animationSpec = tween(160))
        },
        label = "笔记列表与详情画布切换",
    ) { targetNoteId ->
        if (targetNoteId == null || activeSeed == null) {
            NotesCardStreamView(
                workspace = workspace,
                connectionState = connectionState,
                allNotesCount = allNotes.size,
                filteredNotes = filteredNotes,
                tagStats = tagStats,
                selectedTag = selectedTag,
                onSelectTag = { tag ->
                    selectedTag = if (selectedTag == tag) null else tag
                },
                searchQuery = searchQuery,
                onSearchQueryChange = { searchQuery = it },
                sortMode = sortMode,
                onSelectSortMode = { sortMode = it },
                isSyncingNotes = isSyncingNotes,
                pendingTransferCount = pendingTransferCount,
                activeTransferJobCount = activeTransferJobCount,
                onOpenTransfer = onOpenTransfer,
                onOpenSettings = onOpenSettings,
                onOpenNote = { note ->
                    openedNoteSeed = note
                    openedPreferEdit = false
                    openedIsFreshNew = false
                },
                onCreateNewNote = {
                    val now = System.currentTimeMillis()
                    val presetTags = selectedTag?.let { listOf(it) } ?: emptyList()
                    val fresh = SyncDeskRecord(
                        id = UUID.randomUUID().toString().lowercase(),
                        kind = SyncDeskRecord.KIND_NOTE,
                        title = "",
                        body = "",
                        created = now,
                        updated = now,
                        pinned = false,
                        tags = presetTags,
                    )
                    openedNoteSeed = fresh
                    openedPreferEdit = true
                    openedIsFreshNew = true
                },
                onResetFilters = {
                    searchQuery = ""
                    selectedTag = null
                },
            )
        } else {
            val latestRemote = allNotes.firstOrNull { it.id == targetNoteId }
            ImmersiveNoteDetailScreen(
                workspace = workspace,
                seedNote = activeSeed,
                latestRemoteNote = latestRemote,
                initialEditMode = openedPreferEdit,
                isFreshNewNote = openedIsFreshNew,
                onExitToStream = {
                    openedNoteSeed = null
                    openedIsFreshNew = false
                },
            )
        }
    }
}

// ==================== 一、列表态：图文并茂的笔记卡片流 ====================

/**
 * 列表展示布局模式：默认双列错落瀑布流画廊，支持一键切换清爽单列。
 */
private enum class NoteLayoutMode {
    STAGGERED_GRID,
    SINGLE_COLUMN,
}

/**
 * 列表态主容器（致敬并超越小米笔记 HyperOS Notes）：
 * - 大气 30sp 顶栏 + 双列瀑布流/清爽单列一键切换 + 排序同步菜单 + 设置入口；
 * - 44dp 全圆角无边框胶囊搜索栏与无框柔色标签筛选条；
 * - 默认双列错落瀑布流画廊（20dp 无框大圆角纯白浮卡 + 贴顶高清封面图 + 舒适排版）与 56dp 完美正圆悬浮新建按钮。
 */
@Composable
private fun NotesCardStreamView(
    workspace: PuarWorkspaceContainer,
    connectionState: PuarConnectionState,
    allNotesCount: Int,
    filteredNotes: List<SyncDeskRecord>,
    tagStats: List<NoteTagStat>,
    selectedTag: String?,
    onSelectTag: (String?) -> Unit,
    searchQuery: String,
    onSearchQueryChange: (String) -> Unit,
    sortMode: NoteSortMode,
    onSelectSortMode: (NoteSortMode) -> Unit,
    isSyncingNotes: Boolean,
    pendingTransferCount: Int,
    activeTransferJobCount: Int,
    onOpenTransfer: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenNote: (SyncDeskRecord) -> Unit,
    onCreateNewNote: () -> Unit,
    onResetFilters: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    var showMoreMenu by remember { mutableStateOf(false) }
    var layoutMode by rememberSaveable { mutableStateOf(NoteLayoutMode.STAGGERED_GRID) }

    val pinnedNotes = remember(filteredNotes) { filteredNotes.filter { it.pinned } }
    val regularNotes = remember(filteredNotes) { filteredNotes.filterNot { it.pinned } }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // 1. 极简大气 30sp 顶栏：「笔记」 + 更多（视图/排序/同步）+ 无感快传 + 设置
            HandworkTabHeader(
                title = "笔记",
                connectionState = connectionState,
                onOpenSettings = onOpenSettings,
                pendingTransferCount = pendingTransferCount,
                hasActiveTransfer = activeTransferJobCount > 0,
                onOpenTransfer = onOpenTransfer,
                actions = {
                    Box {
                        HandworkHeaderIconButton(
                            icon = Icons.Outlined.MoreHoriz,
                            contentDescription = "视图、排序与同步",
                            loading = isSyncingNotes,
                            onClick = { showMoreMenu = true },
                        )
                        DropdownMenu(
                            expanded = showMoreMenu,
                            onDismissRequest = { showMoreMenu = false },
                            modifier = Modifier.background(hw.surfaceElevated),
                        ) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = if (layoutMode == NoteLayoutMode.STAGGERED_GRID) {
                                            "切换为清爽列表"
                                        } else {
                                            "切换为双列瀑布流"
                                        },
                                        color = hw.textPrimary,
                                        fontSize = 13.5.sp,
                                    )
                                },
                                leadingIcon = {
                                    Icon(
                                        imageVector = if (layoutMode == NoteLayoutMode.STAGGERED_GRID) {
                                            Icons.Outlined.ViewAgenda
                                        } else {
                                            Icons.Outlined.GridView
                                        },
                                        contentDescription = null,
                                        tint = hw.textSecondary,
                                        modifier = Modifier.size(17.dp),
                                    )
                                },
                                onClick = {
                                    layoutMode = if (layoutMode == NoteLayoutMode.STAGGERED_GRID) {
                                        NoteLayoutMode.SINGLE_COLUMN
                                    } else {
                                        NoteLayoutMode.STAGGERED_GRID
                                    }
                                    showMoreMenu = false
                                },
                            )
                            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                            NoteSortMode.entries.forEach { mode ->
                                val active = sortMode == mode
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = "按${mode.label}排序",
                                            color = if (active) hw.inkAccent else hw.textPrimary,
                                            fontSize = 13.5.sp,
                                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                        )
                                    },
                                    trailingIcon = if (active) {
                                        {
                                            Icon(
                                                imageVector = Icons.Outlined.Check,
                                                contentDescription = null,
                                                tint = hw.accent,
                                                modifier = Modifier.size(16.dp),
                                            )
                                        }
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        onSelectSortMode(mode)
                                        showMoreMenu = false
                                    },
                                )
                            }
                            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = "立即同步图床笔记",
                                        color = hw.inkAccent,
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                },
                                leadingIcon = {
                                    Icon(
                                        imageVector = Icons.Outlined.Sync,
                                        contentDescription = null,
                                        tint = hw.inkAccent,
                                        modifier = Modifier.size(17.dp),
                                    )
                                },
                                onClick = {
                                    showMoreMenu = false
                                    coroutineScope.launch { workspace.syncNotesNow(silent = false) }
                                },
                            )
                        }
                    }
                },
            )

            // 条件性无感快传微提示条（平时完全 0dp 隐藏）
            TransferIncomingFloatStrip(
                pendingOutboxCount = pendingTransferCount,
                activeJobCount = activeTransferJobCount,
                onOpenTransfer = onOpenTransfer,
            )

            // 2. 全圆角无边框 44dp 胶囊搜索栏
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
            ) {
                HandworkCompactSearchField(
                    value = searchQuery,
                    onValueChange = onSearchQueryChange,
                    placeholder = "搜索笔记、正文或 #标签",
                )
            }

            // 3. 条件性横向无边框标签筛选条（无标签零占位）
            if (tagStats.isNotEmpty()) {
                LazyRow(
                    modifier = Modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 7.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    item(key = "__all_notes_pill__") {
                        HandworkFilterPill(
                            label = "全部",
                            selected = selectedTag == null,
                            onClick = { onSelectTag(null) },
                        )
                    }
                    items(
                        items = tagStats,
                        key = { "tag_${it.tag}" },
                    ) { stat ->
                        HandworkFilterPill(
                            label = "#${stat.tag}",
                            selected = selectedTag == stat.tag,
                            onClick = { onSelectTag(stat.tag) },
                        )
                    }
                }
            }

            // 4. 笔记画廊（默认双列错落瀑布流，可一键切换清爽单列）
            if (filteredNotes.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 24.dp, vertical = 64.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(64.dp)
                                .clip(CircleShape)
                                .background(hw.softAccent.copy(alpha = 0.65f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.BookmarkBorder,
                                contentDescription = null,
                                tint = hw.inkAccent,
                                modifier = Modifier.size(28.dp),
                            )
                        }
                        Text(
                            text = if (allNotesCount == 0) "开始记录灵感" else "没有匹配的笔记",
                            color = hw.textPrimary,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = if (allNotesCount == 0) {
                                "点击右下角悬浮笔写下第一篇笔记，自动与电脑双向同步"
                            } else {
                                "试试换个关键词，或清除当前筛选条件"
                            },
                            color = hw.textSecondary,
                            fontSize = 13.sp,
                        )
                        if (allNotesCount > 0) {
                            Spacer(Modifier.height(4.dp))
                            HandworkSecondaryButton(
                                text = "清除筛选",
                                compact = true,
                                tintAccent = true,
                                onClick = onResetFilters,
                            )
                        }
                    }
                }
            } else if (layoutMode == NoteLayoutMode.STAGGERED_GRID) {
                LazyVerticalStaggeredGrid(
                    columns = StaggeredGridCells.Fixed(2),
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = 96.dp,
                    ),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalItemSpacing = 10.dp,
                ) {
                    if (pinnedNotes.isNotEmpty()) {
                        item(
                            key = "grid_pinned_header",
                            span = StaggeredGridItemSpan.FullLine,
                        ) {
                            Text(
                                text = "置顶",
                                color = hw.textSecondary,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier.padding(start = 4.dp, top = 2.dp),
                            )
                        }
                        staggeredItems(
                            items = pinnedNotes,
                            key = { "grid_pinned_${it.id}" },
                        ) { note ->
                            NoteStaggeredGalleryCard(
                                note = note,
                                workspace = workspace,
                                onClick = { onOpenNote(note) },
                                onTogglePin = {
                                    workspace.saveDeskRecord(
                                        note.copy(pinned = !note.pinned, updated = System.currentTimeMillis()),
                                    )
                                },
                                onCopyMarkdown = {
                                    val full = "# ${note.title}\n\n${note.body}".trim()
                                    workspace.quickUsePlainText(full, preferDirectInsert = false)
                                    workspace.postToast("已复制 Markdown 全文")
                                },
                                onShareMarkdown = { workspace.shareMarkdownNote(context, note) },
                                onDeleteNote = { workspace.softDeleteDeskRecord(note.id) },
                            )
                        }
                    }

                    if (regularNotes.isNotEmpty()) {
                        if (pinnedNotes.isNotEmpty()) {
                            item(
                                key = "grid_regular_header",
                                span = StaggeredGridItemSpan.FullLine,
                            ) {
                                Text(
                                    text = "全部",
                                    color = hw.textSecondary,
                                    fontSize = 12.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.padding(start = 4.dp, top = 6.dp),
                                )
                            }
                        }
                        staggeredItems(
                            items = regularNotes,
                            key = { "grid_regular_${it.id}" },
                        ) { note ->
                            NoteStaggeredGalleryCard(
                                note = note,
                                workspace = workspace,
                                onClick = { onOpenNote(note) },
                                onTogglePin = {
                                    workspace.saveDeskRecord(
                                        note.copy(pinned = !note.pinned, updated = System.currentTimeMillis()),
                                    )
                                },
                                onCopyMarkdown = {
                                    val full = "# ${note.title}\n\n${note.body}".trim()
                                    workspace.quickUsePlainText(full, preferDirectInsert = false)
                                    workspace.postToast("已复制 Markdown 全文")
                                },
                                onShareMarkdown = { workspace.shareMarkdownNote(context, note) },
                                onDeleteNote = { workspace.softDeleteDeskRecord(note.id) },
                            )
                        }
                    }
                }
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = 96.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (pinnedNotes.isNotEmpty()) {
                        item(key = "section_pinned_header") {
                            Text(
                                text = "置顶",
                                color = hw.textSecondary,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier.padding(start = 4.dp, top = 2.dp),
                            )
                        }
                        items(
                            items = pinnedNotes,
                            key = { "pinned_${it.id}" },
                        ) { note ->
                            NoteSummaryCard(
                                note = note,
                                workspace = workspace,
                                activeFilterTag = selectedTag,
                                onTagClick = { clickedTag -> onSelectTag(clickedTag) },
                                onClick = { onOpenNote(note) },
                                onTogglePin = {
                                    workspace.saveDeskRecord(
                                        note.copy(pinned = !note.pinned, updated = System.currentTimeMillis()),
                                    )
                                },
                                onCopyMarkdown = {
                                    val full = "# ${note.title}\n\n${note.body}".trim()
                                    workspace.quickUsePlainText(full, preferDirectInsert = false)
                                    workspace.postToast("已复制 Markdown 全文")
                                },
                                onShareMarkdown = { workspace.shareMarkdownNote(context, note) },
                                onDeleteNote = { workspace.softDeleteDeskRecord(note.id) },
                            )
                        }
                    }

                    if (regularNotes.isNotEmpty()) {
                        if (pinnedNotes.isNotEmpty()) {
                            item(key = "section_regular_header") {
                                Text(
                                    text = "全部",
                                    color = hw.textSecondary,
                                    fontSize = 12.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.padding(start = 4.dp, top = 6.dp),
                                )
                            }
                        }
                        items(
                            items = regularNotes,
                            key = { "regular_${it.id}" },
                        ) { note ->
                            NoteSummaryCard(
                                note = note,
                                workspace = workspace,
                                activeFilterTag = selectedTag,
                                onTagClick = { clickedTag -> onSelectTag(clickedTag) },
                                onClick = { onOpenNote(note) },
                                onTogglePin = {
                                    workspace.saveDeskRecord(
                                        note.copy(pinned = !note.pinned, updated = System.currentTimeMillis()),
                                    )
                                },
                                onCopyMarkdown = {
                                    val full = "# ${note.title}\n\n${note.body}".trim()
                                    workspace.quickUsePlainText(full, preferDirectInsert = false)
                                    workspace.postToast("已复制 Markdown 全文")
                                },
                                onShareMarkdown = { workspace.shareMarkdownNote(context, note) },
                                onDeleteNote = { workspace.softDeleteDeskRecord(note.id) },
                            )
                        }
                    }
                }
            }
        }

        // 右下角小米笔记标志性 56dp 完美正圆主题色悬浮按钮
        FloatingCreateNoteButton(
            onClick = onCreateNewNote,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(end = 20.dp, bottom = 20.dp),
        )
    }
}

/**
 * 右下角 56dp 完美正圆主题色悬浮新建按钮（带同色系柔和弥散投影）。
 */
@Composable
private fun FloatingCreateNoteButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current

    Box(
        modifier = modifier
            .size(56.dp)
            .shadow(
                elevation = if (hw.isDark) 6.dp else 12.dp,
                shape = CircleShape,
                ambientColor = hw.accent.copy(alpha = 0.28f),
                spotColor = hw.accent.copy(alpha = 0.42f),
            )
            .clip(CircleShape)
            .background(
                Brush.linearGradient(
                    colors = listOf(hw.accent, hw.accentHover),
                ),
            )
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = Icons.Outlined.Edit,
            contentDescription = "写笔记",
            tint = hw.onAccent,
            modifier = Modifier.size(23.dp),
        )
    }
}

/**
 * 双列错落瀑布流画廊卡片（效仿并超越小米笔记经典卡片美学）：
 * - 20dp 连续大圆角无框纯白浮卡 + 柔和微阴影；
 * - 含图床图片/视频时贴顶满宽展示高清圆角封面图（视频右上角带毛玻璃播放标）；
 * - 正文区 14dp 舒适内边距，随正文长短自然形成错落瀑布流节奏，长按支持快捷菜单。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun NoteStaggeredGalleryCard(
    note: SyncDeskRecord,
    workspace: PuarWorkspaceContainer,
    onClick: () -> Unit,
    onTogglePin: () -> Unit,
    onCopyMarkdown: () -> Unit,
    onShareMarkdown: () -> Unit,
    onDeleteNote: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    var showLongPressMenu by remember { mutableStateOf(false) }

    val cleanSummary = remember(note.body) {
        MarkdownMediaParser.extractCleanSummary(note.body, maxLength = 150)
    }
    val allMediaRefs = remember(note.body, note.mediaRefs) {
        if (note.mediaRefs.isNotEmpty()) {
            note.mediaRefs
        } else {
            MarkdownMediaParser.extractMediaRefs(note.body, workspace.notesVault.mediaDir)
        }
    }
    val coverRef = remember(note.id, note.updated, note.body) {
        MarkdownMediaParser.findCoverMediaRef(note, workspace.notesVault.mediaDir)
    }
    val coverFile = remember(coverRef?.fileName, note.updated) {
        coverRef?.let { ref ->
            workspace.notesVault.resolveMediaFile(ref.fileName)?.takeIf { it.exists() && it.isFile && it.length() > 0L }
        }
    }
    val isCoverVideo = remember(coverRef) {
        coverRef?.let { ref ->
            ref.mimeType.startsWith("video/", ignoreCase = true) ||
                MarkdownMediaParser.isVideoReference("", ref.fileName)
        } ?: false
    }
    val relativeTime = remember(note.updated) { formatRelativeNoteTime(note.updated) }
    val shape = RoundedCornerShape(20.dp)

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(
                    elevation = if (hw.isDark) 0.dp else 2.dp,
                    shape = shape,
                    ambientColor = Color.Black.copy(alpha = 0.05f),
                    spotColor = Color.Black.copy(alpha = 0.05f),
                )
                .clip(shape)
                .background(hw.surface)
                .let { mod ->
                    if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.055f), shape) else mod
                }
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        showLongPressMenu = true
                    },
                ),
        ) {
            // 贴顶满宽高清圆角封面图（视频右上角带精致毛玻璃播放标）
            if (coverFile != null) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(126.dp),
                ) {
                    VaultMediaThumbnail(
                        mediaFile = coverFile,
                        isVideo = isCoverVideo,
                        targetDecodePx = 420,
                        showVideoOverlay = false,
                        modifier = Modifier.fillMaxSize(),
                    )
                    if (isCoverVideo) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(8.dp)
                                .size(26.dp)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.52f))
                                .border(0.7.dp, Color.White.copy(alpha = 0.32f), CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.PlayArrow,
                                contentDescription = "视频封面",
                                tint = Color.White,
                                modifier = Modifier.size(15.dp),
                            )
                        }
                    }
                }
            }

            // 14dp 舒适留白正文区
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = note.title.ifBlank { "未命名笔记" },
                    color = hw.textPrimary,
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    lineHeight = 21.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )

                if (cleanSummary.isNotBlank()) {
                    Text(
                        text = cleanSummary,
                        color = hw.textSecondary,
                        fontSize = 13.sp,
                        lineHeight = 19.sp,
                        maxLines = if (coverFile != null) 3 else 5,
                        overflow = TextOverflow.Ellipsis,
                    )
                } else if (allMediaRefs.isEmpty()) {
                    Text(
                        text = "空白笔记",
                        color = hw.textTertiary,
                        fontSize = 13.sp,
                        maxLines = 1,
                    )
                }

                Spacer(Modifier.height(2.dp))

                // 极轻底部时间与置顶图钉行
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = relativeTime,
                        color = hw.textTertiary,
                        fontSize = 11.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (allMediaRefs.size > 1) {
                            Icon(
                                imageVector = Icons.Outlined.Image,
                                contentDescription = null,
                                tint = hw.textTertiary,
                                modifier = Modifier.size(12.dp),
                            )
                        }
                        if (note.pinned) {
                            Icon(
                                imageVector = Icons.Outlined.PushPin,
                                contentDescription = "已置顶",
                                tint = hw.accent,
                                modifier = Modifier.size(12.5.dp),
                            )
                        }
                    }
                }
            }
        }

        NoteCardContextMenu(
            expanded = showLongPressMenu,
            isPinned = note.pinned,
            onDismiss = { showLongPressMenu = false },
            onTogglePin = onTogglePin,
            onCopyMarkdown = onCopyMarkdown,
            onShareMarkdown = onShareMarkdown,
            onDeleteNote = onDeleteNote,
        )
    }
}

/**
 * 笔记卡片长按快捷操作菜单（双列瀑布流与清爽单列共用）。
 */
@Composable
private fun NoteCardContextMenu(
    expanded: Boolean,
    isPinned: Boolean,
    onDismiss: () -> Unit,
    onTogglePin: () -> Unit,
    onCopyMarkdown: () -> Unit,
    onShareMarkdown: () -> Unit,
    onDeleteNote: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        modifier = Modifier.background(hw.surfaceElevated),
    ) {
        DropdownMenuItem(
            text = {
                Text(
                    text = if (isPinned) "取消置顶" else "置顶笔记",
                    color = hw.textPrimary,
                    fontSize = 13.5.sp,
                )
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.PushPin,
                    contentDescription = null,
                    tint = hw.inkAccent,
                    modifier = Modifier.size(17.dp),
                )
            },
            onClick = {
                onDismiss()
                onTogglePin()
            },
        )
        DropdownMenuItem(
            text = { Text("复制 Markdown", color = hw.textPrimary, fontSize = 13.5.sp) },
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
                onCopyMarkdown()
            },
        )
        DropdownMenuItem(
            text = { Text("分享 .md 文稿", color = hw.textPrimary, fontSize = 13.5.sp) },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.Share,
                    contentDescription = null,
                    tint = hw.textSecondary,
                    modifier = Modifier.size(17.dp),
                )
            },
            onClick = {
                onDismiss()
                onShareMarkdown()
            },
        )
        HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
        DropdownMenuItem(
            text = { Text("删除笔记", color = hw.dangerInk, fontSize = 13.5.sp) },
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
                onDeleteNote()
            },
        )
    }
}

/**
 * 清爽单列图文笔记浮卡（20dp 无框大圆角 + 右侧 68dp 大圆角缩略图）。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun NoteSummaryCard(
    note: SyncDeskRecord,
    workspace: PuarWorkspaceContainer,
    activeFilterTag: String?,
    onTagClick: (String) -> Unit,
    onClick: () -> Unit,
    onTogglePin: () -> Unit,
    onCopyMarkdown: () -> Unit,
    onShareMarkdown: () -> Unit,
    onDeleteNote: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    var showLongPressMenu by remember { mutableStateOf(false) }

    val cleanSummary = remember(note.body) {
        MarkdownMediaParser.extractCleanSummary(note.body, maxLength = 110)
    }
    val allMediaRefs = remember(note.body, note.mediaRefs) {
        if (note.mediaRefs.isNotEmpty()) {
            note.mediaRefs
        } else {
            MarkdownMediaParser.extractMediaRefs(note.body, workspace.notesVault.mediaDir)
        }
    }
    val coverRef = remember(note.id, note.updated, note.body) {
        MarkdownMediaParser.findCoverMediaRef(note, workspace.notesVault.mediaDir)
    }
    val coverFile = remember(coverRef?.fileName, note.updated) {
        coverRef?.let { ref ->
            workspace.notesVault.resolveMediaFile(ref.fileName)?.takeIf { it.exists() && it.isFile && it.length() > 0L }
        }
    }
    val isCoverVideo = remember(coverRef) {
        coverRef?.let { ref ->
            ref.mimeType.startsWith("video/", ignoreCase = true) ||
                MarkdownMediaParser.isVideoReference("", ref.fileName)
        } ?: false
    }
    val mergedTags = remember(note.body, note.tags) {
        MarkdownMediaParser.extractInlineTags(note.body, note.tags)
    }
    val relativeTime = remember(note.updated) {
        formatRelativeNoteTime(note.updated)
    }

    val shape = RoundedCornerShape(20.dp)

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(
                    elevation = if (hw.isDark) 0.dp else 2.dp,
                    shape = shape,
                    ambientColor = Color.Black.copy(alpha = 0.05f),
                    spotColor = Color.Black.copy(alpha = 0.05f),
                )
                .clip(shape)
                .background(hw.surface)
                .let { mod ->
                    if (hw.isDark) mod.border(0.8.dp, Color.White.copy(alpha = 0.055f), shape) else mod
                }
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        showLongPressMenu = true
                    },
                )
                .padding(horizontal = 16.dp, vertical = 14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(13.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        if (note.pinned) {
                            Icon(
                                imageVector = Icons.Outlined.PushPin,
                                contentDescription = "已置顶",
                                tint = hw.accent,
                                modifier = Modifier.size(13.dp),
                            )
                        }
                        Text(
                            text = note.title.ifBlank { "未命名笔记" },
                            color = hw.textPrimary,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }

                    val fallbackSummary = when {
                        cleanSummary.isNotBlank() -> cleanSummary
                        allMediaRefs.isNotEmpty() -> "包含 ${allMediaRefs.size} 项图床媒体"
                        else -> "空白笔记"
                    }
                    Text(
                        text = fallbackSummary,
                        color = if (cleanSummary.isNotBlank()) hw.textSecondary else hw.textTertiary,
                        fontSize = 13.5.sp,
                        lineHeight = 20.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )

                    Spacer(Modifier.height(2.dp))

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = relativeTime,
                            color = hw.textTertiary,
                            fontSize = 11.5.sp,
                            maxLines = 1,
                        )
                        if (allMediaRefs.isNotEmpty()) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(2.5.dp),
                            ) {
                                Icon(
                                    imageVector = if (isCoverVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                                    contentDescription = null,
                                    tint = hw.textTertiary,
                                    modifier = Modifier.size(12.dp),
                                )
                                Text(
                                    text = allMediaRefs.size.toString(),
                                    color = hw.textTertiary,
                                    fontSize = 11.5.sp,
                                )
                            }
                        }
                        if (mergedTags.isNotEmpty()) {
                            mergedTags.take(2).forEach { tag ->
                                val highlighted = activeFilterTag == tag
                                Text(
                                    text = "#$tag",
                                    color = if (highlighted) hw.inkAccent else hw.textTertiary,
                                    fontSize = 11.5.sp,
                                    fontWeight = if (highlighted) FontWeight.SemiBold else FontWeight.Normal,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.clickable(role = Role.Button) { onTagClick(tag) },
                                )
                            }
                        }
                    }
                }

                if (coverFile != null) {
                    VaultMediaThumbnail(
                        mediaFile = coverFile,
                        isVideo = isCoverVideo,
                        targetDecodePx = 240,
                        playIconContainerSize = 22.dp,
                        playIconSize = 13.dp,
                        modifier = Modifier
                            .size(68.dp)
                            .clip(RoundedCornerShape(14.dp)),
                    )
                }
            }
        }

        NoteCardContextMenu(
            expanded = showLongPressMenu,
            isPinned = note.pinned,
            onDismiss = { showLongPressMenu = false },
            onTogglePin = onTogglePin,
            onCopyMarkdown = onCopyMarkdown,
            onShareMarkdown = onShareMarkdown,
            onDeleteNote = onDeleteNote,
        )
    }
}

// ==================== 二、详情态：全屏无框沉浸式 Markdown 创作与阅读画布 ====================

/**
 * 全屏无框沉浸式 Markdown 创作与阅读详情画布：
 * - 支持系统返回键与顶部返回按钮自动落盘并增量同步；
 * - 支持置顶切换、阅读与编辑双态胶囊切换、更多菜单（复制全文、分享导出 .md、删除确认）；
 * - 编辑态提供无框粗体标题、交互式标签流、无框沉浸式纸张正文、图床媒体胶片条与悬浮毛玻璃创作工具栏；
 * - 阅读态提供高颜值排版、代码块一键复制、交互式任务复选框及高清原图/内联视频播放。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ImmersiveNoteDetailScreen(
    workspace: PuarWorkspaceContainer,
    seedNote: SyncDeskRecord,
    latestRemoteNote: SyncDeskRecord?,
    initialEditMode: Boolean,
    isFreshNewNote: Boolean,
    onExitToStream: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()

    var isEditMode by remember(seedNote.id) { mutableStateOf(initialEditMode) }
    var draftTitle by remember(seedNote.id) { mutableStateOf(seedNote.title) }
    var draftBodyField by remember(seedNote.id) {
        mutableStateOf(
            TextFieldValue(
                text = seedNote.body,
                selection = TextRange(seedNote.body.length),
            ),
        )
    }
    var draftTags by remember(seedNote.id) {
        mutableStateOf(MarkdownMediaParser.extractInlineTags(seedNote.body, seedNote.tags))
    }
    var draftPinned by remember(seedNote.id) { mutableStateOf(seedNote.pinned) }
    var lastUpdatedMillis by remember(seedNote.id) { mutableStateOf(seedNote.updated) }

    var lastSavedSnapshot by remember(seedNote.id) {
        mutableStateOf(
            NoteDraftSnapshot(
                id = seedNote.id,
                title = seedNote.title,
                body = seedNote.body,
                tags = MarkdownMediaParser.extractInlineTags(seedNote.body, seedNote.tags),
                pinned = seedNote.pinned,
                persistedOnce = !isFreshNewNote,
            ),
        )
    }

    var showMoreMenu by remember { mutableStateOf(false) }
    var showDeleteConfirmDialog by remember { mutableStateOf(false) }
    var isImportingMedia by remember { mutableStateOf(false) }
    var filmstripExpanded by remember(seedNote.id) { mutableStateOf(false) }

    // 交互式新增标签内联输入框状态
    var isAddingTagInline by remember { mutableStateOf(false) }
    var newTagInput by remember { mutableStateOf("") }
    val newTagFocusRequester = remember { FocusRequester() }
    val bodyFocusRequester = remember { FocusRequester() }

    // 全屏图片灯箱与全屏视频预览状态
    var fullscreenImageTarget by remember { mutableStateOf<Pair<File, String>?>(null) }
    var fullscreenVideoTarget by remember { mutableStateOf<Pair<File, String>?>(null) }

    // 相机拍摄临时文件与待授权拍摄动作
    var pendingCaptureFile by remember { mutableStateOf<File?>(null) }
    var pendingCameraAction by remember { mutableStateOf<PendingCameraCaptureKind?>(null) }

    // 实时合并标签与实时图床媒体引用解析
    val effectiveTags = remember(draftBodyField.text, draftTags) {
        MarkdownMediaParser.extractInlineTags(draftBodyField.text, draftTags)
    }
    val liveMediaRefs = remember(draftBodyField.text) {
        MarkdownMediaParser.extractMediaRefs(draftBodyField.text, workspace.notesVault.mediaDir)
    }
    val readableCharCount = remember(draftTitle, draftBodyField.text) {
        countNoteReadableChars(draftTitle, draftBodyField.text)
    }

    // 构造当前最新同步记录模型
    fun buildCurrentRecord(timestamp: Long = System.currentTimeMillis()): SyncDeskRecord {
        val base = latestRemoteNote ?: seedNote
        val resolvedTitle = draftTitle.trim().ifEmpty {
            extractFallbackTitleFromBody(draftBodyField.text)
        }
        return base.copy(
            id = seedNote.id,
            kind = SyncDeskRecord.KIND_NOTE,
            title = resolvedTitle,
            body = draftBodyField.text,
            updated = maxOf(timestamp, lastUpdatedMillis),
            pinned = draftPinned,
            tags = effectiveTags,
            mediaRefs = liveMediaRefs,
        )
    }

    // 判断当前草稿相对于上次已落盘快照是否有实质改动
    fun hasUnsavedChanges(): Boolean {
        if (!lastSavedSnapshot.persistedOnce) {
            return draftTitle.isNotBlank() ||
                draftBodyField.text.isNotBlank() ||
                effectiveTags != seedNote.tags ||
                draftPinned
        }
        return draftTitle != lastSavedSnapshot.title ||
            draftBodyField.text != lastSavedSnapshot.body ||
            effectiveTags != lastSavedSnapshot.tags ||
            draftPinned != lastSavedSnapshot.pinned
    }

    // 执行自动保存并触发后台增量同步
    fun saveDraftIfNeeded(forcePersist: Boolean = false) {
        if (!forcePersist && !hasUnsavedChanges()) return
        // 新建空白笔记未输入任何标题与正文时，不制造垃圾空文稿
        if (!lastSavedSnapshot.persistedOnce && draftTitle.isBlank() && draftBodyField.text.isBlank() && !forcePersist) {
            return
        }
        val now = System.currentTimeMillis()
        val recordToSave = buildCurrentRecord(now)
        lastUpdatedMillis = recordToSave.updated
        if (draftTitle.isBlank() && recordToSave.title.isNotBlank()) {
            draftTitle = recordToSave.title
        }
        workspace.saveDeskRecord(recordToSave)
        lastSavedSnapshot = NoteDraftSnapshot(
            id = seedNote.id,
            title = draftTitle,
            body = draftBodyField.text,
            tags = effectiveTags,
            pinned = draftPinned,
            persistedOnce = true,
        )
    }

    // 当处于阅读态且本地无未保存草稿时，若跨端同步拉取了更新版本，自动无感刷新画布内容
    LaunchedEffect(latestRemoteNote?.updated) {
        val remote = latestRemoteNote ?: return@LaunchedEffect
        if (!isEditMode && !hasUnsavedChanges() && remote.updated > lastUpdatedMillis) {
            draftTitle = remote.title
            draftBodyField = TextFieldValue(
                text = remote.body,
                selection = TextRange(remote.body.length),
            )
            draftTags = MarkdownMediaParser.extractInlineTags(remote.body, remote.tags)
            draftPinned = remote.pinned
            lastUpdatedMillis = remote.updated
            lastSavedSnapshot = NoteDraftSnapshot(
                id = remote.id,
                title = remote.title,
                body = remote.body,
                tags = draftTags,
                pinned = remote.pinned,
                persistedOnce = true,
            )
        }
    }

    // 编辑态停止输入 1.5 秒后静默防抖自动落盘，防止意外切出丢失灵感
    LaunchedEffect(draftTitle, draftBodyField.text, draftTags, draftPinned, isEditMode) {
        if (!isEditMode) return@LaunchedEffect
        if (!hasUnsavedChanges()) return@LaunchedEffect
        delay(1500L)
        saveDraftIfNeeded()
    }

    // 内联新增标签输入框激活时自动获取焦点
    LaunchedEffect(isAddingTagInline) {
        if (isAddingTagInline) {
            runCatching { newTagFocusRequester.requestFocus() }
        }
    }

    // 将图床 Markdown 片段插入到当前光标处并立即自动保存
    fun insertMediaSnippetAndPersist(markdownSnippet: String) {
        val updatedField = insertMarkdownMediaAtCursor(draftBodyField, markdownSnippet)
        draftBodyField = updatedField
        saveDraftIfNeeded(forcePersist = true)
    }

    // 导入相册或相机产出的媒体 Uri 到 NotesVault/media/
    fun handleImportMediaUri(uri: Uri, forceVideo: Boolean, cleanupFile: File? = null) {
        coroutineScope.launch {
            isImportingMedia = true
            try {
                val result = workspace.importMediaUriIntoNotesVault(uri = uri, forceVideo = forceVideo)
                result.onSuccess { snippet ->
                    insertMediaSnippetAndPersist(snippet)
                    workspace.postToast(if (forceVideo) "视频已存入本地图床" else "图片已存入本地图床")
                }.onFailure { err ->
                    workspace.postToast("导入图床媒体失败：${err.message ?: "请重试"}")
                }
            } finally {
                cleanupFile?.let { runCatching { if (it.exists()) it.delete() } }
                isImportingMedia = false
            }
        }
    }

    // 四路多媒体图床采集器：系统拍照、相册选图、相机录视频、相册选视频
    val takePictureLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.TakePicture(),
    ) { success ->
        val capturedFile = pendingCaptureFile
        pendingCaptureFile = null
        if (success && capturedFile != null && capturedFile.exists() && capturedFile.length() > 0L) {
            handleImportMediaUri(
                uri = Uri.fromFile(capturedFile),
                forceVideo = false,
                cleanupFile = capturedFile,
            )
        } else {
            capturedFile?.let { runCatching { it.delete() } }
        }
    }

    val captureVideoLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CaptureVideo(),
    ) { success ->
        val capturedFile = pendingCaptureFile
        pendingCaptureFile = null
        if (success && capturedFile != null && capturedFile.exists() && capturedFile.length() > 0L) {
            handleImportMediaUri(
                uri = Uri.fromFile(capturedFile),
                forceVideo = true,
                cleanupFile = capturedFile,
            )
        } else {
            capturedFile?.let { runCatching { it.delete() } }
        }
    }

    val pickImageLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            handleImportMediaUri(uri = uri, forceVideo = false)
        }
    }

    val pickVideoLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            handleImportMediaUri(uri = uri, forceVideo = true)
        }
    }

    fun launchSystemCameraCapture(kind: PendingCameraCaptureKind) {
        val capturePair = createTempVaultCaptureUri(
            context = context,
            extension = if (kind == PendingCameraCaptureKind.VIDEO) "mp4" else "jpg",
        )
        if (capturePair == null) {
            workspace.postToast("无法创建相机缓存文件")
            return
        }
        val (tempFile, contentUri) = capturePair
        pendingCaptureFile = tempFile
        runCatching {
            when (kind) {
                PendingCameraCaptureKind.PHOTO -> takePictureLauncher.launch(contentUri)
                PendingCameraCaptureKind.VIDEO -> captureVideoLauncher.launch(contentUri)
            }
        }.onFailure {
            pendingCaptureFile = null
            runCatching { tempFile.delete() }
            workspace.postToast("未找到可用的系统相机应用")
        }
    }

    val cameraPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val nextKind = pendingCameraAction
        pendingCameraAction = null
        if (granted && nextKind != null) {
            launchSystemCameraCapture(nextKind)
        } else if (!granted) {
            workspace.postToast("授予相机权限后即可直接拍摄图床照片与视频")
        }
    }

    fun requestOrLaunchCamera(kind: PendingCameraCaptureKind) {
        val hasCameraPermission = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED
        if (hasCameraPermission) {
            launchSystemCameraCapture(kind)
        } else {
            pendingCameraAction = kind
            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    // 统一退出详情页处理：自动保存并触发增量同步后返回列表
    fun handleSaveAndBack() {
        saveDraftIfNeeded()
        onExitToStream()
    }

    BackHandler(enabled = true) {
        handleSaveAndBack()
    }

    val paperBg = if (hw.isDark) Color(0xFF121315) else Color(0xFFFFFFFF)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(paperBg)
            .imePadding(),
    ) {
        // 顶部极简沉浸式工具栏
        NoteDetailTopToolbar(
            charCount = readableCharCount,
            mediaCount = liveMediaRefs.size,
            isImportingMedia = isImportingMedia,
            isPinned = draftPinned,
            isEditMode = isEditMode,
            showMoreMenu = showMoreMenu,
            onBack = { handleSaveAndBack() },
            onTogglePin = {
                draftPinned = !draftPinned
                saveDraftIfNeeded(forcePersist = true)
                workspace.postToast(if (draftPinned) "已置顶该笔记" else "已取消置顶")
            },
            onToggleMode = { targetEdit ->
                if (isEditMode && !targetEdit) {
                    isAddingTagInline = false
                    saveDraftIfNeeded()
                }
                isEditMode = targetEdit
            },
            onOpenMoreMenu = { showMoreMenu = true },
            onDismissMoreMenu = { showMoreMenu = false },
            onCopyFullMarkdown = {
                showMoreMenu = false
                val fullText = buildString {
                    if (draftTitle.isNotBlank()) {
                        appendLine("# ${draftTitle.trim()}")
                        appendLine()
                    }
                    append(draftBodyField.text)
                }.trim()
                if (fullText.isEmpty()) {
                    workspace.postToast("当前文稿暂无可复制的内容")
                } else {
                    workspace.quickUsePlainText(fullText, preferDirectInsert = false)
                    workspace.postToast("已复制全文 Markdown")
                }
            },
            onShareMarkdownFile = {
                showMoreMenu = false
                val snapshot = buildCurrentRecord()
                saveDraftIfNeeded(forcePersist = true)
                workspace.shareMarkdownNote(context, snapshot)
            },
            onRequestDelete = {
                showMoreMenu = false
                if (!lastSavedSnapshot.persistedOnce) {
                    onExitToStream()
                } else {
                    showDeleteConfirmDialog = true
                }
            },
        )

        // 中部全屏微暖象牙纸画布（阅读态与编辑态平滑过渡）
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(paperBg),
        ) {
            if (isEditMode) {
                ImmersivePaperEditorCanvas(
                    noteId = seedNote.id,
                    title = draftTitle,
                    onTitleChange = { draftTitle = it },
                    bodyField = draftBodyField,
                    onBodyFieldChange = { draftBodyField = it },
                    tags = effectiveTags,
                    isAddingTag = isAddingTagInline,
                    newTagInput = newTagInput,
                    onNewTagInputChange = { newTagInput = it },
                    onStartAddTag = {
                        newTagInput = ""
                        isAddingTagInline = true
                    },
                    onConfirmNewTag = {
                        val cleaned = sanitizeTagText(newTagInput)
                        if (cleaned.isNotEmpty() && effectiveTags.none { it == cleaned }) {
                            draftTags = effectiveTags + cleaned
                        }
                        newTagInput = ""
                        isAddingTagInline = false
                    },
                    onCancelNewTag = {
                        newTagInput = ""
                        isAddingTagInline = false
                    },
                    onRemoveTag = { tagToRemove ->
                        draftTags = effectiveTags.filterNot { it == tagToRemove }
                        val strippedBody = stripInlineHashtagMarker(draftBodyField.text, tagToRemove)
                        if (strippedBody != draftBodyField.text) {
                            val safeCursor = draftBodyField.selection.end.coerceAtMost(strippedBody.length)
                            draftBodyField = TextFieldValue(
                                text = strippedBody,
                                selection = TextRange(safeCursor),
                            )
                        }
                    },
                    newTagFocusRequester = newTagFocusRequester,
                    bodyFocusRequester = bodyFocusRequester,
                )
            } else {
                ImmersivePaperReaderCanvas(
                    workspace = workspace,
                    noteId = seedNote.id,
                    title = draftTitle.ifBlank { extractFallbackTitleFromBody(draftBodyField.text) },
                    body = draftBodyField.text,
                    tags = effectiveTags,
                    isPinned = draftPinned,
                    updatedMillis = lastUpdatedMillis,
                    charCount = readableCharCount,
                    mediaCount = liveMediaRefs.size,
                    onToggleTaskCheckbox = { taskIndex ->
                        val updatedBody = MarkdownMediaParser.toggleTaskItemInMarkdown(
                            markdownBody = draftBodyField.text,
                            targetTaskIndex = taskIndex,
                        )
                        if (updatedBody != draftBodyField.text) {
                            draftBodyField = TextFieldValue(
                                text = updatedBody,
                                selection = TextRange(updatedBody.length),
                            )
                            saveDraftIfNeeded(forcePersist = true)
                        }
                    },
                    onOpenFullscreenImage = { file, caption ->
                        fullscreenImageTarget = file to caption
                    },
                    onOpenFullscreenVideo = { file, caption ->
                        fullscreenVideoTarget = file to caption
                    },
                    onSwitchToEdit = {
                        isEditMode = true
                    },
                )
            }
        }

        // 编辑态底部：按需折叠的媒体胶片条 + 紧贴键盘上方的单行可横向滑动精简创作工具栏
        if (isEditMode) {
            AnimatedVisibility(
                visible = liveMediaRefs.isNotEmpty() && filmstripExpanded,
                enter = fadeIn(tween(140)) + expandVertically(tween(160)),
                exit = fadeOut(tween(120)) + shrinkVertically(tween(140)),
            ) {
                NoteMediaFilmstripBar(
                    workspace = workspace,
                    mediaRefs = liveMediaRefs,
                    onPreviewMedia = { ref, localFile, isVideo ->
                        if (isVideo) {
                            fullscreenVideoTarget = localFile to ref.fileName
                        } else {
                            fullscreenImageTarget = localFile to ref.fileName
                        }
                    },
                    onReinsertReference = { ref ->
                        val isVideo = ref.mimeType.startsWith("video/", ignoreCase = true) ||
                            MarkdownMediaParser.isVideoReference("", ref.fileName)
                        val alt = if (isVideo) "video" else "图片"
                        insertMediaSnippetAndPersist("![$alt](media/${ref.fileName})")
                        workspace.postToast("已再次插入图床引用")
                    },
                )
            }

            FrostedMarkdownCreationToolbar(
                isImportingMedia = isImportingMedia,
                mediaCount = liveMediaRefs.size,
                filmstripExpanded = filmstripExpanded,
                onToggleFilmstrip = { filmstripExpanded = !filmstripExpanded },
                onApplyFormat = { action ->
                    draftBodyField = applyMarkdownFormatAction(draftBodyField, action)
                },
                onCapturePhoto = { requestOrLaunchCamera(PendingCameraCaptureKind.PHOTO) },
                onPickAlbumPhoto = {
                    pickImageLauncher.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
                    )
                },
                onCaptureVideo = { requestOrLaunchCamera(PendingCameraCaptureKind.VIDEO) },
                onPickAlbumVideo = {
                    pickVideoLauncher.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly),
                    )
                },
            )
        }
    }

    // 图床高清图片双指缩放原图查看器
    fullscreenImageTarget?.let { (imageFile, title) ->
        HandworkFullscreenImageViewer(
            imageFile = imageFile,
            title = title,
            onShare = { shareLocalVaultMediaFile(context, workspace, imageFile) },
            onDismiss = { fullscreenImageTarget = null },
        )
    }

    // 图床视频全屏播放器弹窗（供编辑态胶片条与阅读态放大播放共用）
    fullscreenVideoTarget?.let { (videoFile, title) ->
        VaultFullscreenVideoDialog(
            videoFile = videoFile,
            title = title,
            onShare = { shareLocalVaultMediaFile(context, workspace, videoFile) },
            onDismiss = { fullscreenVideoTarget = null },
        )
    }

    // 删除笔记温润二次确认弹窗
    if (showDeleteConfirmDialog) {
        NoteDeleteConfirmDialog(
            noteTitle = draftTitle.ifBlank { "未命名笔记" },
            onConfirmDelete = {
                showDeleteConfirmDialog = false
                workspace.softDeleteDeskRecord(seedNote.id)
                onExitToStream()
            },
            onDismiss = { showDeleteConfirmDialog = false },
        )
    }
}

/**
 * 详情页顶部极简无边界顶栏：
 * 左侧返回，中间紧凑「阅读/编辑」小切换，右侧置顶与更多菜单。
 */
@Composable
private fun NoteDetailTopToolbar(
    charCount: Int,
    mediaCount: Int,
    isImportingMedia: Boolean,
    isPinned: Boolean,
    isEditMode: Boolean,
    showMoreMenu: Boolean,
    onBack: () -> Unit,
    onTogglePin: () -> Unit,
    onToggleMode: (Boolean) -> Unit,
    onOpenMoreMenu: () -> Unit,
    onDismissMoreMenu: () -> Unit,
    onCopyFullMarkdown: () -> Unit,
    onShareMarkdownFile: () -> Unit,
    onRequestDelete: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val paperBg = if (hw.isDark) Color(0xFF121315) else Color(0xFFFFFFFF)

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(paperBg)
            .statusBarsPadding()
            .height(54.dp)
            .padding(horizontal = 8.dp),
    ) {
        // 左侧返回与导入状态轻提示
        Row(
            modifier = Modifier.align(Alignment.CenterStart),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            HandworkGhostIconButton(
                icon = Icons.AutoMirrored.Outlined.ArrowBack,
                contentDescription = "保存并返回列表",
                size = 38.dp,
                onClick = onBack,
            )
            if (isImportingMedia) {
                CircularProgressIndicator(
                    modifier = Modifier.size(14.dp),
                    strokeWidth = 1.8.dp,
                    color = hw.accent,
                )
            }
        }

        // 中央紧凑「阅读 / 编辑」双态小切换
        Box(modifier = Modifier.align(Alignment.Center)) {
            NoteReadEditModeCapsule(
                isEditMode = isEditMode,
                onSelectEditMode = onToggleMode,
            )
        }

        // 右侧无框极简置顶图标（置顶时仅变主题色，绝无方框描边）+ 更多菜单
        Row(
            modifier = Modifier.align(Alignment.CenterEnd),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onTogglePin),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.PushPin,
                    contentDescription = if (isPinned) "取消置顶" else "置顶笔记",
                    tint = if (isPinned) hw.accent else hw.textSecondary,
                    modifier = Modifier.size(20.dp),
                )
            }

            Box {
                HandworkGhostIconButton(
                    icon = Icons.Outlined.MoreHoriz,
                    contentDescription = "更多笔记操作",
                    size = 38.dp,
                    onClick = onOpenMoreMenu,
                )

                DropdownMenu(
                    expanded = showMoreMenu,
                    onDismissRequest = onDismissMoreMenu,
                    modifier = Modifier.background(hw.surfaceElevated),
                ) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = "复制全文 Markdown",
                                color = hw.textPrimary,
                                fontSize = 13.5.sp,
                            )
                        },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.ContentCopy,
                                contentDescription = null,
                                tint = hw.textSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = onCopyFullMarkdown,
                    )
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = "导出 / 分享 .md 文稿",
                                color = hw.textPrimary,
                                fontSize = 13.5.sp,
                            )
                        },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.Share,
                                contentDescription = null,
                                tint = hw.inkAccent,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = onShareMarkdownFile,
                    )
                    HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = "删除笔记",
                                color = hw.dangerInk,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.DeleteOutline,
                                contentDescription = null,
                                tint = hw.dangerInk,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = onRequestDelete,
                    )
                }
            }
        }
    }
}

/**
 * 与首页完全一致的无边框柔和浮选胶囊轨（「阅读 | 编辑」，彻底消灭双层灰边框）。
 */
@Composable
private fun NoteReadEditModeCapsule(
    isEditMode: Boolean,
    onSelectEditMode: (Boolean) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val trackColor = if (hw.isDark) Color(0xFF262729) else Color(0xFFEAEAEA)

    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(trackColor)
            .padding(3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        ModeCapsuleSegment(
            label = "阅读",
            selected = !isEditMode,
            onClick = { onSelectEditMode(false) },
        )
        ModeCapsuleSegment(
            label = "编辑",
            selected = isEditMode,
            onClick = { onSelectEditMode(true) },
        )
    }
}

@Composable
private fun ModeCapsuleSegment(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val thumbBg = if (hw.isDark) Color(0xFF34363A) else Color(0xFFFFFFFF)
    val pillBg by animateColorAsState(
        targetValue = if (selected) thumbBg else Color.Transparent,
        animationSpec = tween(170),
        label = "双态切换浮块底色过渡",
    )
    val pillInk by animateColorAsState(
        targetValue = if (selected) hw.inkAccent else hw.textSecondary,
        animationSpec = tween(170),
        label = "双态切换文字色过渡",
    )

    Box(
        modifier = Modifier
            .let { mod ->
                if (selected && !hw.isDark) {
                    mod.shadow(
                        elevation = 1.5.dp,
                        shape = CircleShape,
                        ambientColor = Color.Black.copy(alpha = 0.05f),
                        spotColor = Color.Black.copy(alpha = 0.06f),
                    )
                } else {
                    mod
                }
            }
            .clip(CircleShape)
            .background(pillBg)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Tab,
                onClick = onClick,
            )
            .padding(horizontal = 14.dp, vertical = 5.5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = pillInk,
            fontSize = 12.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

// ==================== 三、编辑态：纯净无边框沉浸式纸张画布 ====================

/**
 * 编辑态纯净纸张画布：
 * - 无框大字号粗体标题输入区；
 * - 交互式 #标签 胶囊流（可移除标签、可内联新增标签）与本地文件路径微标识；
 * - 极细 0.6dp 分割线下方为全屏无边框沉浸式 Markdown 正文书写区。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ImmersivePaperEditorCanvas(
    noteId: String,
    title: String,
    onTitleChange: (String) -> Unit,
    bodyField: TextFieldValue,
    onBodyFieldChange: (TextFieldValue) -> Unit,
    tags: List<String>,
    isAddingTag: Boolean,
    newTagInput: String,
    onNewTagInputChange: (String) -> Unit,
    onStartAddTag: () -> Unit,
    onConfirmNewTag: () -> Unit,
    onCancelNewTag: () -> Unit,
    onRemoveTag: (String) -> Unit,
    newTagFocusRequester: FocusRequester,
    bodyFocusRequester: FocusRequester,
) {
    val hw = LocalHandworkColors.current
    val paperBg = if (hw.isDark) Color(0xFF121315) else Color(0xFFFFFFFF)
    val scrollState = rememberScrollState()
    val paperTapInteraction = remember { MutableInteractionSource() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(paperBg)
            .verticalScroll(scrollState)
            .padding(horizontal = 22.dp, vertical = 18.dp),
    ) {
        // 1. 顶部无边框大字号粗体标题输入区（26sp Bold 澎湃纸感排版）
        BasicTextField(
            value = title,
            onValueChange = { next ->
                onTitleChange(next.replace("\n", " "))
            },
            singleLine = false,
            maxLines = 3,
            cursorBrush = SolidColor(hw.accent),
            keyboardOptions = KeyboardOptions(
                capitalization = KeyboardCapitalization.Sentences,
                imeAction = ImeAction.Next,
            ),
            keyboardActions = KeyboardActions(
                onNext = {
                    runCatching { bodyFocusRequester.requestFocus() }
                },
            ),
            textStyle = TextStyle(
                color = hw.textPrimary,
                fontSize = 26.sp,
                fontWeight = FontWeight.Bold,
                lineHeight = 34.sp,
            ),
            decorationBox = { innerTextField ->
                Box(
                    modifier = Modifier.fillMaxWidth(),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (title.isEmpty()) {
                        Text(
                            text = "输入笔记标题…",
                            color = hw.textTertiary,
                            fontSize = 26.sp,
                            fontWeight = FontWeight.Bold,
                            lineHeight = 34.sp,
                        )
                    }
                    innerTextField()
                }
            },
            modifier = Modifier.fillMaxWidth(),
        )

        Spacer(Modifier.height(12.dp))

        // 2. 交互式无边框 #标签 胶囊流
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(7.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            tags.forEach { tag ->
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(hw.softAccent)
                        .padding(start = 10.dp, end = 6.dp, top = 4.5.dp, bottom = 4.5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = "#$tag",
                        color = hw.inkAccent,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                    Box(
                        modifier = Modifier
                            .size(16.dp)
                            .clip(CircleShape)
                            .background(hw.surface.copy(alpha = 0.72f))
                            .clickable(role = Role.Button) { onRemoveTag(tag) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Close,
                            contentDescription = "移除标签 $tag",
                            tint = hw.inkAccent,
                            modifier = Modifier.size(10.dp),
                        )
                    }
                }
            }

            // 末尾跟随「+ 标签」无边框柔灰胶囊或内联输入框
            if (isAddingTag) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(hw.subtleSurface)
                        .padding(start = 10.dp, end = 6.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = "#",
                        color = hw.inkAccent,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    BasicTextField(
                        value = newTagInput,
                        onValueChange = { raw ->
                            if (raw.endsWith("\n") || raw.endsWith(" ")) {
                                onNewTagInputChange(raw.trim())
                                onConfirmNewTag()
                            } else {
                                onNewTagInputChange(raw.take(24))
                            }
                        },
                        singleLine = true,
                        cursorBrush = SolidColor(hw.accent),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { onConfirmNewTag() }),
                        textStyle = TextStyle(
                            color = hw.textPrimary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        decorationBox = { inner ->
                            Box(
                                modifier = Modifier.widthIn(min = 52.dp, max = 120.dp),
                                contentAlignment = Alignment.CenterStart,
                            ) {
                                if (newTagInput.isEmpty()) {
                                    Text(
                                        text = "新标签",
                                        color = hw.textTertiary,
                                        fontSize = 12.sp,
                                    )
                                }
                                inner()
                            }
                        },
                        modifier = Modifier.focusRequester(newTagFocusRequester),
                    )
                    Box(
                        modifier = Modifier
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(hw.accent)
                            .clickable(role = Role.Button, onClick = onConfirmNewTag),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Check,
                            contentDescription = "确认添加标签",
                            tint = hw.onAccent,
                            modifier = Modifier.size(11.dp),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(hw.surface)
                            .clickable(role = Role.Button, onClick = onCancelNewTag),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Close,
                            contentDescription = "取消添加标签",
                            tint = hw.textSecondary,
                            modifier = Modifier.size(11.dp),
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(hw.subtleSurface)
                        .clickable(role = Role.Button, onClick = onStartAddTag)
                        .padding(horizontal = 10.dp, vertical = 4.5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Add,
                        contentDescription = null,
                        tint = hw.textSecondary,
                        modifier = Modifier.size(12.dp),
                    )
                    Text(
                        text = "标签",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
        }

        Spacer(Modifier.height(14.dp))
        HorizontalDivider(thickness = 0.5.dp, color = hw.stroke.copy(alpha = 0.65f))
        Spacer(Modifier.height(16.dp))

        // 3. 全屏无边框沉浸式正文书写区（舒适行距与主题色光标）
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = 360.dp)
                .clickable(
                    interactionSource = paperTapInteraction,
                    indication = null,
                ) {
                    runCatching { bodyFocusRequester.requestFocus() }
                },
        ) {
            BasicTextField(
                value = bodyField,
                onValueChange = onBodyFieldChange,
                cursorBrush = SolidColor(hw.accent),
                keyboardOptions = KeyboardOptions(
                    capitalization = KeyboardCapitalization.Sentences,
                ),
                textStyle = TextStyle(
                    color = hw.textPrimary,
                    fontSize = 15.5.sp,
                    lineHeight = 26.sp,
                ),
                decorationBox = { innerTextField ->
                    Box(modifier = Modifier.fillMaxWidth()) {
                        if (bodyField.text.isEmpty()) {
                            Text(
                                text = "在温润的象牙纸面上开始书写 Markdown…\n支持 #标签、- [ ] 待办清单、代码块与底部本地图床照片视频。",
                                color = hw.textTertiary,
                                fontSize = 15.5.sp,
                                lineHeight = 26.sp,
                            )
                        }
                        innerTextField()
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .focusRequester(bodyFocusRequester),
            )
        }

        Spacer(Modifier.height(28.dp))
    }
}

/**
 * 编辑态底部「本文图床媒体胶片条」：
 * - 展示当前正文关联的所有 52x52dp 圆角缩略图（视频带播放角标）；
 * - 点击缩略图可直接全屏预览原图或播放视频；
 * - 点击右上角小加号可在正文再次插入该图床媒体的 Markdown 引用。
 */
@Composable
private fun NoteMediaFilmstripBar(
    workspace: PuarWorkspaceContainer,
    mediaRefs: List<SyncMediaRef>,
    onPreviewMedia: (SyncMediaRef, File, Boolean) -> Unit,
    onReinsertReference: (SyncMediaRef) -> Unit,
) {
    val hw = LocalHandworkColors.current

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(hw.surfaceElevated)
            .padding(top = 7.dp, bottom = 5.dp),
    ) {
        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)
        Spacer(Modifier.height(6.dp))

        LazyRow(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            item(key = "__filmstrip_badge__") {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                    modifier = Modifier.padding(end = 2.dp),
                ) {
                    HandworkBadge(
                        text = "图床 ${mediaRefs.size}",
                        tone = HandworkTone.IMAGE,
                    )
                    Text(
                        text = "点图预览",
                        color = hw.textTertiary,
                        fontSize = 10.sp,
                    )
                }
            }

            items(
                items = mediaRefs,
                key = { it.path },
            ) { ref ->
                val localFile = remember(ref.fileName) {
                    workspace.notesVault.resolveMediaFile(ref.fileName)
                }
                val validLocalFile = localFile?.takeIf { it.exists() && it.length() > 0L }
                val isVideo = remember(ref) {
                    ref.mimeType.startsWith("video/", ignoreCase = true) ||
                        MarkdownMediaParser.isVideoReference("", ref.fileName)
                }

                Box(modifier = Modifier.size(56.dp)) {
                    Box(
                        modifier = Modifier
                            .size(52.dp)
                            .align(Alignment.BottomStart)
                            .clip(RoundedCornerShape(12.dp))
                            .background(hw.subtleSurface)
                            .clickable(enabled = validLocalFile != null, role = Role.Image) {
                                if (validLocalFile != null) {
                                    onPreviewMedia(ref, validLocalFile, isVideo)
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (validLocalFile != null) {
                            VaultMediaThumbnail(
                                mediaFile = validLocalFile,
                                isVideo = isVideo,
                                targetDecodePx = 180,
                                playIconContainerSize = 20.dp,
                                playIconSize = 12.dp,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Icon(
                                imageVector = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                                contentDescription = "待同步媒体",
                                tint = hw.textTertiary,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }

                    // 右上角精致小加号：点击再次在正文中插入该图床引用
                    Box(
                        modifier = Modifier
                            .size(19.dp)
                            .align(Alignment.TopEnd)
                            .shadow(1.dp, CircleShape)
                            .clip(CircleShape)
                            .background(hw.accent)
                            .border(1.dp, hw.surface, CircleShape)
                            .clickable(role = Role.Button) { onReinsertReference(ref) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Add,
                            contentDescription = "再次插入图床引用",
                            tint = hw.onAccent,
                            modifier = Modifier.size(11.dp),
                        )
                    }
                }
            }
        }
    }
}

/**
 * Markdown 格式快捷操作类型枚举。
 */
private enum class MarkdownFormatShortcut {
    HEADING_1,
    HEADING_2,
    BOLD,
    TASK_LIST,
    QUOTE,
    CODE,
    DIVIDER,
}

/**
 * 对标小米笔记的极简纯图标单行 48dp 创作工具栏：
 * - 最左侧 1 枚「插入媒体」图片图标（点击弹出四路采集菜单：相册图片 / 拍摄照片 / 相册视频 / 拍摄视频 + 图床胶片条展开）；
 * - 中间一排干净等距的极简图标/短符：待办清单、标题 H、加粗 B、引用、代码、分割线；
 * - 最右侧固定「收起键盘」图标，一屏全览、零拥挤换行！
 */
@Composable
private fun FrostedMarkdownCreationToolbar(
    isImportingMedia: Boolean,
    mediaCount: Int,
    filmstripExpanded: Boolean,
    onToggleFilmstrip: () -> Unit,
    onApplyFormat: (MarkdownFormatShortcut) -> Unit,
    onCapturePhoto: () -> Unit,
    onPickAlbumPhoto: () -> Unit,
    onCaptureVideo: () -> Unit,
    onPickAlbumVideo: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val paperBg = if (hw.isDark) Color(0xFF121315) else Color(0xFFFFFFFF)
    val keyboardController = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    var showMediaMenu by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .shadow(
                elevation = if (hw.isDark) 0.dp else 6.dp,
                ambientColor = Color.Black.copy(alpha = 0.05f),
                spotColor = Color.Black.copy(alpha = 0.05f),
            )
            .background(paperBg)
            .navigationBarsPadding(),
    ) {
        if (hw.isDark) {
            HorizontalDivider(thickness = 0.5.dp, color = Color.White.copy(alpha = 0.06f))
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            // 1. 最左侧 1 枚「插入媒体」图标（原地弹出四路图床采集菜单）
            Box {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(if (showMediaMenu || filmstripExpanded) hw.softAccent else Color.Transparent)
                        .clickable(enabled = !isImportingMedia, role = Role.Button) {
                            showMediaMenu = true
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    if (isImportingMedia) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(17.dp),
                            strokeWidth = 2.dp,
                            color = hw.accent,
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Outlined.Image,
                            contentDescription = "插入图片或视频",
                            tint = if (showMediaMenu || filmstripExpanded) hw.accent else hw.textPrimary,
                            modifier = Modifier.size(21.dp),
                        )
                    }
                    if (mediaCount > 0 && !isImportingMedia) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 3.dp, end = 3.dp)
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(hw.accent),
                        )
                    }
                }

                DropdownMenu(
                    expanded = showMediaMenu,
                    onDismissRequest = { showMediaMenu = false },
                    modifier = Modifier.background(hw.surfaceElevated),
                ) {
                    DropdownMenuItem(
                        text = { Text("相册图片", color = hw.textPrimary, fontSize = 13.5.sp) },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.Image,
                                contentDescription = null,
                                tint = hw.inkAccent,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = {
                            showMediaMenu = false
                            onPickAlbumPhoto()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text("拍摄照片", color = hw.textPrimary, fontSize = 13.5.sp) },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.PhotoCamera,
                                contentDescription = null,
                                tint = hw.textSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = {
                            showMediaMenu = false
                            onCapturePhoto()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text("相册视频", color = hw.textPrimary, fontSize = 13.5.sp) },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.Movie,
                                contentDescription = null,
                                tint = hw.textSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = {
                            showMediaMenu = false
                            onPickAlbumVideo()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text("拍摄视频", color = hw.textPrimary, fontSize = 13.5.sp) },
                        leadingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.Videocam,
                                contentDescription = null,
                                tint = hw.textSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                        },
                        onClick = {
                            showMediaMenu = false
                            onCaptureVideo()
                        },
                    )
                    if (mediaCount > 0) {
                        HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = if (filmstripExpanded) "收起本文图床（$mediaCount）" else "管理本文图床（$mediaCount）",
                                    color = hw.inkAccent,
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Medium,
                                )
                            },
                            onClick = {
                                showMediaMenu = false
                                onToggleFilmstrip()
                            },
                        )
                    }
                }
            }

            // 2. 中间极简纯图标/短符格式组（无边框、一屏全览）
            Row(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ToolbarIconKey(
                    icon = Icons.Outlined.CheckBox,
                    contentDescription = "待办清单",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.TASK_LIST) },
                )
                ToolbarSymbolKey(
                    symbol = "H",
                    contentDescription = "标题",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.HEADING_2) },
                )
                ToolbarIconKey(
                    icon = Icons.Outlined.FormatBold,
                    contentDescription = "加粗",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.BOLD) },
                )
                ToolbarIconKey(
                    icon = Icons.Outlined.FormatQuote,
                    contentDescription = "引用",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.QUOTE) },
                )
                ToolbarIconKey(
                    icon = Icons.Outlined.Code,
                    contentDescription = "代码",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.CODE) },
                )
                ToolbarIconKey(
                    icon = Icons.Outlined.HorizontalRule,
                    contentDescription = "分割线",
                    onClick = { onApplyFormat(MarkdownFormatShortcut.DIVIDER) },
                )
            }

            // 3. 最右侧固定「收起键盘」图标
            ToolbarIconKey(
                icon = Icons.Outlined.KeyboardHide,
                contentDescription = "收起键盘",
                tint = hw.textSecondary,
                onClick = {
                    focusManager.clearFocus()
                    keyboardController?.hide()
                },
            )
        }
    }
}

@Composable
private fun ToolbarIconKey(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    tint: Color? = null,
) {
    val hw = LocalHandworkColors.current
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = tint ?: hw.textPrimary,
            modifier = Modifier.size(20.dp),
        )
    }
}

@Composable
private fun ToolbarSymbolKey(
    symbol: String,
    contentDescription: String,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = symbol,
            color = hw.textPrimary,
            fontSize = 16.sp,
            fontWeight = FontWeight.Bold,
        )
    }
}

// ==================== 四、阅读态：高颜值富文本排版、交互式复选框与高清图床 ====================

/**
 * 阅读态沉浸式富文本画布：
 * - 页眉展示大字号标题、更新时间、字数媒体统计与标签胶囊；
 * - 按结构化块渲染多级标题、粗体/行内代码/#标签高亮段落、引用块、带复制按钮的代码块、
 *   可直接点击勾选落盘同步的任务列表、高清图床图片与内联播放视频。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ImmersivePaperReaderCanvas(
    workspace: PuarWorkspaceContainer,
    noteId: String,
    title: String,
    body: String,
    tags: List<String>,
    isPinned: Boolean,
    updatedMillis: Long,
    charCount: Int,
    mediaCount: Int,
    onToggleTaskCheckbox: (Int) -> Unit,
    onOpenFullscreenImage: (File, String) -> Unit,
    onOpenFullscreenVideo: (File, String) -> Unit,
    onSwitchToEdit: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val paperBg = if (hw.isDark) Color(0xFF121315) else Color(0xFFFFFFFF)
    val coroutineScope = rememberCoroutineScope()
    // 过滤正文末尾或独立出现的纯 #tag 标签段落，避免与顶部标签行重复展示
    val blocks = remember(body) {
        MarkdownMediaParser.parseBlocks(body).filterNot { block ->
            block is MarkdownBlock.Paragraph && isPureHashtagOnlyText(block.text)
        }
    }
    val formattedUpdateTime = remember(updatedMillis) { formatDetailedNoteTime(updatedMillis) }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(paperBg),
        contentPadding = PaddingValues(horizontal = 22.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(13.dp),
    ) {
        // 顶部标题、更新时间、标签胶囊与极细分割线
        item(key = "reader_header_$noteId") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = title.ifBlank { "未命名笔记" },
                    color = hw.textPrimary,
                    fontSize = 26.sp,
                    fontWeight = FontWeight.Bold,
                    lineHeight = 34.sp,
                )

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (isPinned) {
                        HandworkBadge(
                            text = "置顶",
                            tone = HandworkTone.ACCENT,
                            icon = Icons.Outlined.PushPin,
                        )
                    }
                    Text(
                        text = "更新于 $formattedUpdateTime",
                        color = hw.textTertiary,
                        fontSize = 12.sp,
                    )
                    Text(
                        text = "·",
                        color = hw.textTertiary,
                        fontSize = 12.sp,
                    )
                    Text(
                        text = if (mediaCount > 0) "$charCount 字 / $mediaCount 媒体" else "$charCount 字",
                        color = hw.textTertiary,
                        fontSize = 12.sp,
                    )
                }

                if (tags.isNotEmpty()) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        tags.forEach { tag ->
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(hw.softAccent)
                                    .padding(horizontal = 10.dp, vertical = 4.dp),
                            ) {
                                Text(
                                    text = "#$tag",
                                    color = hw.inkAccent,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Medium,
                                )
                            }
                        }
                    }
                }

                Spacer(Modifier.height(2.dp))
                HorizontalDivider(thickness = 0.5.dp, color = hw.stroke.copy(alpha = 0.65f))
                Spacer(Modifier.height(2.dp))
            }
        }

        if (blocks.isEmpty()) {
            item(key = "reader_empty_body") {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(hw.subtleSurface.copy(alpha = 0.6f))
                        .clickable(role = Role.Button, onClick = onSwitchToEdit)
                        .padding(horizontal = 18.dp, vertical = 28.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = "当前笔记正文为空，点击此处切入编辑态开始创作…",
                        color = hw.textTertiary,
                        fontSize = 13.5.sp,
                    )
                }
            }
        } else {
            itemsIndexed(
                items = blocks,
                key = { idx, block -> "md_block_${idx}_${block::class.simpleName}" },
            ) { _, block ->
                MarkdownBlockRenderer(
                    block = block,
                    workspace = workspace,
                    onToggleTask = onToggleTaskCheckbox,
                    onOpenImage = onOpenFullscreenImage,
                    onOpenVideoFullscreen = onOpenFullscreenVideo,
                    onTriggerMediaSync = {
                        coroutineScope.launch {
                            workspace.syncNotesNow(silent = false)
                        }
                    },
                )
            }
        }

        item(key = "reader_bottom_spacer") {
            Spacer(Modifier.height(24.dp))
        }
    }
}

/**
 * 单个 Markdown 结构化块渲染分发器。
 */
@Composable
private fun MarkdownBlockRenderer(
    block: MarkdownBlock,
    workspace: PuarWorkspaceContainer,
    onToggleTask: (Int) -> Unit,
    onOpenImage: (File, String) -> Unit,
    onOpenVideoFullscreen: (File, String) -> Unit,
    onTriggerMediaSync: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    when (block) {
        is MarkdownBlock.Heading -> {
            val (fontSize, lineHeight, fontWeight) = when (block.level) {
                1 -> Triple(20.sp, 28.sp, FontWeight.Bold)
                2 -> Triple(18.sp, 25.sp, FontWeight.Bold)
                3 -> Triple(16.5.sp, 23.sp, FontWeight.SemiBold)
                else -> Triple(15.sp, 22.sp, FontWeight.SemiBold)
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = if (block.level <= 2) 6.dp else 2.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (block.level == 2) {
                        Box(
                            modifier = Modifier
                                .width(3.5.dp)
                                .height(16.dp)
                                .clip(CircleShape)
                                .background(hw.accent),
                        )
                    }
                    Text(
                        text = rememberInlineRichMarkdown(block.text, hw),
                        color = hw.textPrimary,
                        fontSize = fontSize,
                        fontWeight = fontWeight,
                        lineHeight = lineHeight,
                    )
                }
                if (block.level == 1) {
                    Spacer(Modifier.height(6.dp))
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(1.dp)
                            .background(
                                Brush.horizontalGradient(
                                    colors = listOf(
                                        hw.accent.copy(alpha = 0.42f),
                                        hw.stroke.copy(alpha = 0.5f),
                                        Color.Transparent,
                                    ),
                                ),
                            ),
                    )
                }
            }
        }

        is MarkdownBlock.Paragraph -> {
            Text(
                text = rememberInlineRichMarkdown(block.text, hw),
                color = hw.textPrimary,
                fontSize = 15.sp,
                lineHeight = 24.sp,
                modifier = Modifier.fillMaxWidth(),
            )
        }

        is MarkdownBlock.BulletItem -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 4.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .padding(top = 9.dp)
                        .size(5.5.dp)
                        .clip(CircleShape)
                        .background(hw.accent),
                )
                Text(
                    text = rememberInlineRichMarkdown(block.text, hw),
                    color = hw.textPrimary,
                    fontSize = 15.sp,
                    lineHeight = 23.5.sp,
                    modifier = Modifier.weight(1f),
                )
            }
        }

        is MarkdownBlock.TaskItem -> {
            InteractiveReaderTaskRow(
                item = block,
                onToggle = { onToggleTask(block.taskIndex) },
            )
        }

        is MarkdownBlock.Quote -> {
            val quoteBg = hw.softAccent.copy(alpha = if (hw.isDark) 0.30f else 0.48f)
            val shape = RoundedCornerShape(10.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(quoteBg)
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(3.dp)
                        .heightIn(min = 20.dp)
                        .clip(CircleShape)
                        .background(hw.accent),
                )
                Text(
                    text = rememberInlineRichMarkdown(block.text, hw),
                    color = hw.textSecondary,
                    fontSize = 14.5.sp,
                    lineHeight = 22.5.sp,
                    modifier = Modifier.weight(1f),
                )
            }
        }

        is MarkdownBlock.CodeBlock -> {
            ReaderCodeBlockCard(
                language = block.language,
                code = block.code,
                onCopyCode = {
                    workspace.quickUsePlainText(block.code, preferDirectInsert = false)
                    workspace.postToast("代码已复制")
                },
            )
        }

        is MarkdownBlock.ImageMedia -> {
            ReaderVaultImageCard(
                block = block,
                workspace = workspace,
                onOpenFullscreen = onOpenImage,
                onTriggerSync = onTriggerMediaSync,
            )
        }

        is MarkdownBlock.VideoMedia -> {
            ReaderVaultInlineVideoCard(
                block = block,
                workspace = workspace,
                onOpenFullscreen = onOpenVideoFullscreen,
                onTriggerSync = onTriggerMediaSync,
            )
        }

        MarkdownBlock.Divider -> {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 6.dp),
            ) {
                HorizontalDivider(thickness = 0.8.dp, color = hw.stroke)
            }
        }
    }
}

/**
 * 阅读态交互式任务复选框行：点击整行或圆润复选框即可原地切换完成态并自动落盘同步到电脑。
 */
@Composable
private fun InteractiveReaderTaskRow(
    item: MarkdownBlock.TaskItem,
    onToggle: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val rowShape = RoundedCornerShape(10.dp)
    val boxBg by animateColorAsState(
        targetValue = if (item.checked) hw.accent else hw.surface,
        animationSpec = tween(160),
        label = "复选框填充动画",
    )
    val boxBorder by animateColorAsState(
        targetValue = if (item.checked) hw.accent else hw.strokeStrong,
        animationSpec = tween(160),
        label = "复选框边框动画",
    )

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(rowShape)
            .background(if (item.checked) hw.subtleSurface.copy(alpha = 0.45f) else Color.Transparent)
            .clickable(role = Role.Checkbox, onClick = onToggle)
            .padding(horizontal = 6.dp, vertical = 5.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .padding(top = 2.dp)
                .size(20.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(boxBg)
                .border(1.4.dp, boxBorder, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center,
        ) {
            if (item.checked) {
                Icon(
                    imageVector = Icons.Outlined.Check,
                    contentDescription = "已完成",
                    tint = hw.onAccent,
                    modifier = Modifier.size(13.5.dp),
                )
            }
        }

        val annotated = rememberInlineRichMarkdown(item.text, hw)
        Text(
            text = annotated,
            color = if (item.checked) hw.textTertiary else hw.textPrimary,
            fontSize = 15.sp,
            lineHeight = 23.sp,
            textDecoration = if (item.checked) TextDecoration.LineThrough else TextDecoration.None,
            modifier = Modifier.weight(1f),
        )
    }
}

/**
 * 阅读态高颜值代码块：顶部栏展示语言角标与右上角「复制代码」按钮。
 */
@Composable
private fun ReaderCodeBlockCard(
    language: String,
    code: String,
    onCopyCode: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(12.dp)
    val displayLang = remember(language) { formatCodeLanguageBadge(language) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (hw.isDark) Color(0xFF1A1C1E) else Color(0xFFF3F3F3)),
    ) {
        // 代码块顶栏：语言角标 + 复制代码按钮
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(if (hw.isDark) Color(0xFF222427) else Color(0xFFEBEBEB))
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            HandworkBadge(
                text = displayLang,
                tone = HandworkTone.SNIPPET,
                icon = Icons.Outlined.Code,
            )

            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(hw.surface)
                    .clickable(role = Role.Button, onClick = onCopyCode)
                    .padding(horizontal = 9.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(
                    imageVector = Icons.Outlined.ContentCopy,
                    contentDescription = "复制代码",
                    tint = hw.inkAccent,
                    modifier = Modifier.size(12.5.dp),
                )
                Text(
                    text = "复制代码",
                    color = hw.inkAccent,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }

        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)

        // 横向可滚动等宽代码区
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 13.dp, vertical = 11.dp),
        ) {
            Text(
                text = code.ifEmpty { " " },
                color = hw.textPrimary,
                fontSize = 13.sp,
                lineHeight = 20.sp,
                fontFamily = FontFamily.Monospace,
            )
        }
    }
}

/**
 * 阅读态本地图床高清图片卡片：支持底部优雅图注与点击打开双指缩放原图查看器。
 */
@Composable
private fun ReaderVaultImageCard(
    block: MarkdownBlock.ImageMedia,
    workspace: PuarWorkspaceContainer,
    onOpenFullscreen: (File, String) -> Unit,
    onTriggerSync: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(14.dp)
    val imageFile = remember(block.fileName) {
        workspace.notesVault.resolveMediaFile(block.fileName)
    }?.takeIf { it.exists() && it.length() > 0L }

    if (imageFile == null) {
        MissingVaultMediaCard(
            fileName = block.fileName,
            isVideo = false,
            onTriggerSync = onTriggerSync,
        )
        return
    }

    val decodedBitmap by produceState<Bitmap?>(initialValue = null, imageFile.absolutePath, imageFile.lastModified()) {
        value = decodeVaultBitmapAsync(file = imageFile, isVideo = false, targetMaxSidePx = 1280)
    }

    val captionText = remember(block.altText, block.fileName) {
        block.altText.trim().takeIf { it.isNotEmpty() && it != "图片" && it != "媒体" } ?: "本地图床图片"
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (hw.isDark) Color(0xFF1A1C1E) else Color(0xFFF5F5F5))
            .clickable(role = Role.Image) {
                onOpenFullscreen(imageFile, captionText)
            },
    ) {
        val bmp = decodedBitmap
        if (bmp != null) {
            val ratio = (bmp.width.toFloat() / bmp.height.coerceAtLeast(1).toFloat()).coerceIn(0.65f, 2.4f)
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = captionText,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(ratio),
            )
        } else {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(180.dp)
                    .background(hw.subtleSurface),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(22.dp),
                    strokeWidth = 2.dp,
                    color = hw.accent,
                )
            }
        }

        // 底部优雅图注与容量说明栏
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = captionText,
                color = hw.textSecondary,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = "${PuarFormatters.formatBytes(imageFile.length())} · 点击缩放",
                color = hw.textTertiary,
                fontSize = 11.sp,
            )
        }
    }
}

/**
 * 阅读态本地图床视频卡片：
 * 默认渲染高清首帧海报与圆润毛玻璃播放按钮，点击直接原地切换为内联播放器播放，并支持放大全屏。
 */
@Composable
private fun ReaderVaultInlineVideoCard(
    block: MarkdownBlock.VideoMedia,
    workspace: PuarWorkspaceContainer,
    onOpenFullscreen: (File, String) -> Unit,
    onTriggerSync: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(14.dp)
    val videoFile = remember(block.fileName) {
        workspace.notesVault.resolveMediaFile(block.fileName)
    }?.takeIf { it.exists() && it.length() > 0L }

    if (videoFile == null) {
        MissingVaultMediaCard(
            fileName = block.fileName,
            isVideo = true,
            onTriggerSync = onTriggerSync,
        )
        return
    }

    var isPlayingInline by remember(videoFile.absolutePath) { mutableStateOf(false) }
    val caption = remember(block.altText, block.fileName) {
        block.altText.trim().takeIf { it.isNotEmpty() && !it.equals("video", ignoreCase = true) } ?: "本地图床视频"
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (hw.isDark) Color(0xFF1A1C1E) else Color(0xFFF5F5F5)),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(220.dp)
                .background(Color(0xFF101413)),
            contentAlignment = Alignment.Center,
        ) {
            if (isPlayingInline) {
                AndroidView(
                    factory = { ctx ->
                        VideoView(ctx).apply {
                            val controller = MediaController(ctx)
                            controller.setAnchorView(this)
                            setMediaController(controller)
                            setVideoPath(videoFile.absolutePath)
                            setOnPreparedListener { mp ->
                                mp.isLooping = false
                                start()
                            }
                            setOnErrorListener { _, _, _ ->
                                workspace.postToast("视频格式暂不支持内联解码，可点击全屏或导出播放")
                                isPlayingInline = false
                                true
                            }
                        }
                    },
                    modifier = Modifier.fillMaxSize(),
                )

                // 右上角收起/全屏快捷毛玻璃胶囊组
                Row(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(10.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.56f))
                            .border(0.7.dp, Color.White.copy(alpha = 0.24f), CircleShape)
                            .clickable(role = Role.Button) {
                                isPlayingInline = false
                                onOpenFullscreen(videoFile, caption)
                            }
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = "全屏",
                            color = Color.White,
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.56f))
                            .border(0.7.dp, Color.White.copy(alpha = 0.24f), CircleShape)
                            .clickable(role = Role.Button) { isPlayingInline = false }
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = "收起",
                            color = Color.White,
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            } else {
                // 高清首帧海报 + 圆润毛玻璃播放按钮
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .clickable(role = Role.Button) { isPlayingInline = true },
                    contentAlignment = Alignment.Center,
                ) {
                    VaultMediaThumbnail(
                        mediaFile = videoFile,
                        isVideo = true,
                        targetDecodePx = 960,
                        showVideoOverlay = false,
                        modifier = Modifier.fillMaxSize(),
                    )

                    // 底部渐变暗角遮罩提升层次感
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    colors = listOf(
                                        Color.Black.copy(alpha = 0.08f),
                                        Color.Black.copy(alpha = 0.45f),
                                    ),
                                ),
                            ),
                    )

                    // 中心圆润毛玻璃播放大按钮
                    Box(
                        modifier = Modifier
                            .size(56.dp)
                            .shadow(6.dp, CircleShape)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.52f))
                            .border(1.2.dp, Color.White.copy(alpha = 0.42f), CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.PlayArrow,
                            contentDescription = "内联播放图床视频",
                            tint = Color.White,
                            modifier = Modifier.size(30.dp),
                        )
                    }
                }
            }
        }

        // 视频底部信息栏
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.weight(1f),
            ) {
                Icon(
                    imageVector = Icons.Outlined.Videocam,
                    contentDescription = null,
                    tint = hw.inkAccent,
                    modifier = Modifier.size(15.dp),
                )
                Text(
                    text = caption,
                    color = hw.textSecondary,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = if (isPlayingInline) "正在内联播放" else "${PuarFormatters.formatBytes(videoFile.length())} · 点击播放",
                color = if (isPlayingInline) hw.inkAccent else hw.textTertiary,
                fontSize = 11.sp,
                fontWeight = if (isPlayingInline) FontWeight.SemiBold else FontWeight.Normal,
            )
        }
    }
}

/**
 * 本地尚未拉取到图床文件时的柔和同步占位卡。
 */
@Composable
private fun MissingVaultMediaCard(
    fileName: String,
    isVideo: Boolean,
    onTriggerSync: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(12.dp)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(hw.subtleSurface)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.weight(1f),
        ) {
            Icon(
                imageVector = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                contentDescription = null,
                tint = hw.textSecondary,
                modifier = Modifier.size(20.dp),
            )
            Column {
                Text(
                    text = if (isVideo) "图床视频待同步" else "图床图片待同步",
                    color = hw.textPrimary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                )
                Text(
                    text = "media/$fileName",
                    color = hw.textTertiary,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        HandworkSecondaryButton(
            text = "同步拉取",
            compact = true,
            onClick = onTriggerSync,
        )
    }
}

// ==================== 五、通用图床媒体采样缩略图、视频灯箱与删除确认弹窗 ====================

/**
 * 本地图床图片与视频首帧异步采样缩略图组件：
 * - 图片采用采样解码与方向自动校正，杜绝大图内存溢出；
 * - 视频提取首帧并在中心叠加半透明圆润播放小图标。
 */
@Composable
private fun VaultMediaThumbnail(
    mediaFile: File,
    isVideo: Boolean,
    targetDecodePx: Int,
    modifier: Modifier = Modifier,
    showVideoOverlay: Boolean = true,
    playIconContainerSize: Dp = 24.dp,
    playIconSize: Dp = 14.dp,
) {
    val hw = LocalHandworkColors.current
    val cacheKey = "${mediaFile.absolutePath}:${mediaFile.lastModified()}:$targetDecodePx:$isVideo"
    val cachedImmediate = remember(cacheKey) { VaultThumbnailMemoryCache.get(cacheKey) }

    val bitmap by produceState<Bitmap?>(initialValue = cachedImmediate, cacheKey) {
        if (value == null) {
            val decoded = decodeVaultBitmapAsync(
                file = mediaFile,
                isVideo = isVideo,
                targetMaxSidePx = targetDecodePx,
            )
            if (decoded != null) {
                VaultThumbnailMemoryCache.put(cacheKey, decoded)
            }
            value = decoded
        }
    }

    Box(
        modifier = modifier.background(hw.subtleSurface),
        contentAlignment = Alignment.Center,
    ) {
        val bmp = bitmap
        if (bmp != null) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = if (isVideo) "图床视频封面" else "图床图片缩略图",
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Icon(
                imageVector = if (isVideo) Icons.Outlined.Videocam else Icons.Outlined.Image,
                contentDescription = null,
                tint = hw.textTertiary,
                modifier = Modifier.size(20.dp),
            )
        }

        if (isVideo && showVideoOverlay) {
            Box(
                modifier = Modifier
                    .size(playIconContainerSize)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.54f))
                    .border(0.8.dp, Color.White.copy(alpha = 0.36f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.PlayArrow,
                    contentDescription = "视频标记",
                    tint = Color.White,
                    modifier = Modifier.size(playIconSize),
                )
            }
        }
    }
}

/**
 * 图床视频全屏沉浸式播放弹窗（供胶片条与阅读态放大播放共用）。
 */
@Composable
private fun VaultFullscreenVideoDialog(
    videoFile: File,
    title: String,
    onShare: () -> Unit,
    onDismiss: () -> Unit,
) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xF50B0E0D)),
            contentAlignment = Alignment.Center,
        ) {
            AndroidView(
                factory = { ctx ->
                    VideoView(ctx).apply {
                        val controller = MediaController(ctx)
                        controller.setAnchorView(this)
                        setMediaController(controller)
                        setVideoPath(videoFile.absolutePath)
                        setOnPreparedListener { mp ->
                            mp.isLooping = false
                            start()
                        }
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 72.dp),
            )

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
                    text = title.ifBlank { videoFile.name },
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
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.16f))
                            .clickable(role = Role.Button, onClick = onShare)
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    ) {
                        Text(
                            text = "分享",
                            color = Color.White,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.20f))
                            .clickable(role = Role.Button, onClick = onDismiss)
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    ) {
                        Text(
                            text = "关闭",
                            color = Color.White,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }
    }
}

/**
 * 删除笔记二次确认对话框。
 */
@Composable
private fun NoteDeleteConfirmDialog(
    noteTitle: String,
    onConfirmDelete: () -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Dialog(onDismissRequest = onDismiss) {
        HandworkCard(
            elevated = true,
            cornerRadius = 18.dp,
            contentPadding = PaddingValues(20.dp),
        ) {
            Text(
                text = "删除这篇笔记？",
                color = hw.textPrimary,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = "「$noteTitle」将从本地 NotesVault 移除并向已配对电脑同步软删除墓碑。",
                color = hw.textSecondary,
                fontSize = 13.5.sp,
                lineHeight = 20.sp,
            )
            Spacer(Modifier.height(18.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HandworkSecondaryButton(
                    text = "取消",
                    onClick = onDismiss,
                )
                HandworkDestructiveButton(
                    text = "确认删除",
                    icon = Icons.Outlined.DeleteOutline,
                    onClick = onConfirmDelete,
                )
            }
        }
    }
}

// ==================== 六、行内富文本渲染、编辑光标运算与图床解码工具 ====================

/**
 * 构建支持行内 **粗体**、`行内代码`、~~删除线~~、[链接](地址) 与 #标签 高亮的富文本字符串。
 */
@Composable
private fun rememberInlineRichMarkdown(
    rawText: String,
    hw: HandworkExtendedColors,
): AnnotatedString {
    return remember(rawText, hw.isDark, hw.accentRgb) {
        buildInlineMarkdownAnnotatedString(rawText, hw)
    }
}

private val inlineTokenRegex = Regex(
    pattern = """(`[^`]+`)|(\*\*[^*]+\*\*)|(~~[^~]+~~)|(\[[^\]]+]\([^)]+\))|((?:^|\s)#[\p{L}\p{N}_\-]{1,24})""",
)

private fun buildInlineMarkdownAnnotatedString(
    rawText: String,
    hw: HandworkExtendedColors,
): AnnotatedString {
    if (rawText.isEmpty()) return AnnotatedString("")
    return buildAnnotatedString {
        var cursor = 0
        for (match in inlineTokenRegex.findAll(rawText)) {
            if (match.range.first > cursor) {
                append(rawText.substring(cursor, match.range.first))
            }
            val token = match.value
            when {
                // 行内代码富文本渲染
                match.groups[1] != null -> {
                    val inner = token.substring(1, token.length - 1)
                    val start = length
                    append(" $inner ")
                    addStyle(
                        style = SpanStyle(
                            color = hw.inkAccent,
                            background = hw.subtleSurface,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        start = start,
                        end = length,
                    )
                }
                // 粗体富文本渲染
                match.groups[2] != null -> {
                    val inner = token.substring(2, token.length - 2)
                    val start = length
                    append(inner)
                    addStyle(
                        style = SpanStyle(
                            color = hw.textPrimary,
                            fontWeight = FontWeight.Bold,
                        ),
                        start = start,
                        end = length,
                    )
                }
                // 删除线富文本渲染
                match.groups[3] != null -> {
                    val inner = token.substring(2, token.length - 2)
                    val start = length
                    append(inner)
                    addStyle(
                        style = SpanStyle(
                            color = hw.textTertiary,
                            textDecoration = TextDecoration.LineThrough,
                        ),
                        start = start,
                        end = length,
                    )
                }
                // 行内超链接 [文字](地址)
                match.groups[4] != null -> {
                    val label = token.substringAfter('[').substringBefore(']')
                    val start = length
                    append(label)
                    addStyle(
                        style = SpanStyle(
                            color = hw.linkInk,
                            fontWeight = FontWeight.Medium,
                            textDecoration = TextDecoration.Underline,
                        ),
                        start = start,
                        end = length,
                    )
                }
                // 行内 #标签 主题色高亮
                match.groups[5] != null -> {
                    val leadingSpace = if (token.startsWith(" ") || token.startsWith("\t")) {
                        token.first().toString()
                    } else {
                        ""
                    }
                    if (leadingSpace.isNotEmpty()) {
                        append(leadingSpace)
                    }
                    val hashTag = token.trimStart()
                    val start = length
                    append(hashTag)
                    addStyle(
                        style = SpanStyle(
                            color = hw.inkAccent,
                            background = hw.softAccent.copy(alpha = 0.65f),
                            fontWeight = FontWeight.SemiBold,
                        ),
                        start = start,
                        end = length,
                    )
                }
                else -> append(token)
            }
            cursor = match.range.last + 1
        }
        if (cursor < rawText.length) {
            append(rawText.substring(cursor))
        }
    }
}

/**
 * 在当前编辑器光标或选区位置智能应用 Markdown 快捷格式，并将光标定位到最佳连续输入位置。
 */
private fun applyMarkdownFormatAction(
    current: TextFieldValue,
    action: MarkdownFormatShortcut,
): TextFieldValue {
    val text = current.text
    val selStart = current.selection.min.coerceIn(0, text.length)
    val selEnd = current.selection.max.coerceIn(0, text.length)
    val selectedText = text.substring(selStart, selEnd)

    return when (action) {
        MarkdownFormatShortcut.HEADING_1 -> toggleLineHeadingPrefix(current, "# ")
        MarkdownFormatShortcut.HEADING_2 -> toggleLineHeadingPrefix(current, "## ")

        MarkdownFormatShortcut.BOLD -> {
            if (selStart != selEnd) {
                val wrapped = "**$selectedText**"
                val newText = text.replaceRange(selStart, selEnd, wrapped)
                TextFieldValue(
                    text = newText,
                    selection = TextRange(selStart + 2, selStart + 2 + selectedText.length),
                )
            } else {
                val placeholder = "粗体文本"
                val insertion = "**$placeholder**"
                val newText = text.replaceRange(selStart, selEnd, insertion)
                TextFieldValue(
                    text = newText,
                    selection = TextRange(selStart + 2, selStart + 2 + placeholder.length),
                )
            }
        }

        MarkdownFormatShortcut.TASK_LIST -> applyLinePrefixOrNewLine(current, "- [ ] ")
        MarkdownFormatShortcut.QUOTE -> applyLinePrefixOrNewLine(current, "> ")

        MarkdownFormatShortcut.CODE -> {
            if (selStart != selEnd && !selectedText.contains('\n')) {
                val wrapped = "`$selectedText`"
                val newText = text.replaceRange(selStart, selEnd, wrapped)
                TextFieldValue(
                    text = newText,
                    selection = TextRange(selStart + wrapped.length),
                )
            } else {
                val needLeadingNewline = selStart > 0 && text[selStart - 1] != '\n'
                val prefix = if (needLeadingNewline) "\n```\n" else "```\n"
                val inner = selectedText
                val suffix = "\n```\n"
                val block = prefix + inner + suffix
                val newText = text.replaceRange(selStart, selEnd, block)
                val cursorTarget = selStart + prefix.length + inner.length
                TextFieldValue(
                    text = newText,
                    selection = TextRange(cursorTarget),
                )
            }
        }

        MarkdownFormatShortcut.DIVIDER -> {
            val needLeadingNewline = selStart > 0 && text[selStart - 1] != '\n'
            val insertion = (if (needLeadingNewline) "\n" else "") + "\n---\n\n"
            val newText = text.replaceRange(selStart, selEnd, insertion)
            TextFieldValue(
                text = newText,
                selection = TextRange(selStart + insertion.length),
            )
        }
    }
}

private fun toggleLineHeadingPrefix(
    current: TextFieldValue,
    targetPrefix: String,
): TextFieldValue {
    val text = current.text
    val cursor = current.selection.min.coerceIn(0, text.length)
    val lineStart = text.lastIndexOf('\n', startIndex = (cursor - 1).coerceAtLeast(0)).let {
        if (it < 0 || cursor == 0) 0 else it + 1
    }
    val lineEnd = text.indexOf('\n', startIndex = cursor).let { if (it < 0) text.length else it }
    val currentLine = text.substring(lineStart, lineEnd)

    val existingHeadingMatch = Regex("""^#{1,6}\s+""").find(currentLine)
    val updatedLine: String
    val delta: Int
    if (currentLine.startsWith(targetPrefix)) {
        updatedLine = currentLine.removePrefix(targetPrefix)
        delta = -targetPrefix.length
    } else if (existingHeadingMatch != null) {
        val oldPrefix = existingHeadingMatch.value
        updatedLine = targetPrefix + currentLine.removePrefix(oldPrefix)
        delta = targetPrefix.length - oldPrefix.length
    } else {
        updatedLine = targetPrefix + currentLine
        delta = targetPrefix.length
    }

    val newText = text.replaceRange(lineStart, lineEnd, updatedLine)
    val nextCursor = (cursor + delta).coerceIn(lineStart, lineStart + updatedLine.length)
    return TextFieldValue(
        text = newText,
        selection = TextRange(nextCursor),
    )
}

private fun applyLinePrefixOrNewLine(
    current: TextFieldValue,
    prefix: String,
): TextFieldValue {
    val text = current.text
    val cursor = current.selection.min.coerceIn(0, text.length)
    val lineStart = text.lastIndexOf('\n', startIndex = (cursor - 1).coerceAtLeast(0)).let {
        if (it < 0 || cursor == 0) 0 else it + 1
    }
    val lineEnd = text.indexOf('\n', startIndex = cursor).let { if (it < 0) text.length else it }
    val currentLine = text.substring(lineStart, lineEnd)

    return if (currentLine.startsWith(prefix)) {
        val insertion = "\n$prefix"
        val newText = text.replaceRange(lineEnd, lineEnd, insertion)
        TextFieldValue(
            text = newText,
            selection = TextRange(lineEnd + insertion.length),
        )
    } else {
        val newText = text.replaceRange(lineStart, lineStart, prefix)
        TextFieldValue(
            text = newText,
            selection = TextRange(cursor + prefix.length),
        )
    }
}

/**
 * 在当前光标位置换行插入本地图床 Markdown 媒体语法，并将光标定位到下一行以便继续输入。
 */
private fun insertMarkdownMediaAtCursor(
    current: TextFieldValue,
    markdownSnippet: String,
): TextFieldValue {
    val text = current.text
    val insertPos = current.selection.max.coerceIn(0, text.length)
    val needLeadingNewline = insertPos > 0 && text[insertPos - 1] != '\n'
    val needTrailingNewline = insertPos == text.length || text[insertPos] != '\n'
    val chunk = buildString {
        if (needLeadingNewline) append('\n')
        append(markdownSnippet)
        if (needTrailingNewline) append('\n')
    }
    val newText = text.replaceRange(insertPos, insertPos, chunk)
    return TextFieldValue(
        text = newText,
        selection = TextRange(insertPos + chunk.length),
    )
}

/**
 * 清洗用户输入的标签名，去除前导 `#` 与非法空白符号。
 */
private fun sanitizeTagText(raw: String): String {
    return raw.trim()
        .removePrefix("#")
        .replace(Regex("""[^\p{L}\p{N}_\-]"""), "")
        .take(24)
}

/**
 * 当用户点击胶囊上的移除按钮时，同步剥离正文中对应的 `#标签` 井号标记，防止保存时再次被自动提取回来。
 */
private fun stripInlineHashtagMarker(body: String, tagToRemove: String): String {
    if (body.isBlank() || tagToRemove.isBlank()) return body
    val escaped = Regex.escape(tagToRemove)
    val standaloneTagLineUpdated = body.lines().mapNotNull { line ->
        val trimmed = line.trim()
        val isPureTagLine = trimmed.isNotEmpty() &&
            trimmed.split(Regex("""\s+""")).all { it.startsWith("#") && it.length > 1 }
        if (isPureTagLine) {
            val remaining = trimmed.split(Regex("""\s+"""))
                .filterNot { it == "#$tagToRemove" }
            if (remaining.isEmpty()) null else remaining.joinToString(" ")
        } else {
            line.replace(Regex("""(^|\s)#$escaped(?=\s|$)""")) { m ->
                "${m.groupValues[1]}$tagToRemove"
            }
        }
    }
    return standaloneTagLineUpdated.joinToString("\n").trimEnd()
}

/**
 * 在后台 IO 线程安全采样解码图床图片或提取图床视频首帧，并自动依据图片拍摄旋转信息校正方向。
 */
private suspend fun decodeVaultBitmapAsync(
    file: File,
    isVideo: Boolean,
    targetMaxSidePx: Int,
): Bitmap? = withContext(Dispatchers.IO) {
    runCatching {
        if (!file.exists() || !file.isFile || file.length() <= 0L) return@runCatching null
        if (isVideo) {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(file.absolutePath)
                val rawFrame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: retriever.frameAtTime
                    ?: return@runCatching null
                scaleDownBitmapIfNeeded(rawFrame, targetMaxSidePx)
            } finally {
                runCatching { retriever.release() }
            }
        } else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@runCatching null

            var sampleSize = 1
            while (
                bounds.outWidth / (sampleSize * 2) >= targetMaxSidePx ||
                bounds.outHeight / (sampleSize * 2) >= targetMaxSidePx
            ) {
                sampleSize *= 2
            }

            val decoded = BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply {
                    inSampleSize = sampleSize
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                },
            ) ?: return@runCatching null

            val rotated = applyExifOrientationIfNeeded(file, decoded)
            scaleDownBitmapIfNeeded(rotated, targetMaxSidePx)
        }
    }.getOrNull()
}

private fun applyExifOrientationIfNeeded(file: File, bitmap: Bitmap): Bitmap {
    val degrees = runCatching {
        val exif = ExifInterface(file.absolutePath)
        when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
    }.getOrDefault(0f)

    if (degrees == 0f) return bitmap
    return runCatching {
        val matrix = Matrix().apply { postRotate(degrees) }
        Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }.getOrDefault(bitmap)
}

private fun scaleDownBitmapIfNeeded(bitmap: Bitmap, maxSidePx: Int): Bitmap {
    val longest = maxOf(bitmap.width, bitmap.height)
    if (longest <= maxSidePx || maxSidePx <= 0) return bitmap
    val ratio = maxSidePx.toFloat() / longest.toFloat()
    val targetW = (bitmap.width * ratio).toInt().coerceAtLeast(1)
    val targetH = (bitmap.height * ratio).toInt().coerceAtLeast(1)
    return runCatching {
        Bitmap.createScaledBitmap(bitmap, targetW, targetH, true)
    }.getOrDefault(bitmap)
}

/**
 * 在缓存目录创建供系统相机拍照或录视频写入的临时文件与安全共享 Uri。
 */
private fun createTempVaultCaptureUri(
    context: Context,
    extension: String,
): Pair<File, Uri>? {
    return runCatching {
        val captureDir = File(context.cacheDir, "notes_vault_capture").apply { mkdirs() }
        val cleanExt = extension.trim().trimStart('.').ifEmpty { "jpg" }
        val tempFile = File(captureDir, "capture_${System.currentTimeMillis()}.$cleanExt")
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            tempFile,
        )
        tempFile to uri
    }.getOrNull()
}

/**
 * 通过系统分享面板导出单张图床原图或原视频。
 */
private fun shareLocalVaultMediaFile(
    context: Context,
    workspace: PuarWorkspaceContainer,
    mediaFile: File,
) {
    val uri = runCatching {
        FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            mediaFile,
        )
    }.getOrNull()
    if (uri == null) {
        workspace.postToast("无法生成图床媒体分享链接")
        return
    }
    val mime = PuarFormatters.guessMimeType(mediaFile.name)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = mime
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    runCatching {
        context.startActivity(
            Intent.createChooser(intent, "分享图床媒体").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }.onFailure {
        workspace.postToast("无法调起系统分享菜单")
    }
}

/**
 * 统计标题与正文中的有效可阅读字数（剔除图床相对路径引用与空白符）。
 */
private fun countNoteReadableChars(title: String, body: String): Int {
    val withoutMediaSyntax = body.replace(Regex("""!\[[^\]]*]\(media/[^)]+\)"""), "")
    val titleChars = title.count { !it.isWhitespace() }
    val bodyChars = withoutMediaSyntax.count { !it.isWhitespace() }
    return titleChars + bodyChars
}

/**
 * 当用户未填写标题时，自动从正文中提取干净的首句作为默认标题。
 */
private fun extractFallbackTitleFromBody(body: String): String {
    val clean = MarkdownMediaParser.extractCleanSummary(body, maxLength = 32)
        .substringBefore(" · ")
        .trim()
    return clean.ifEmpty { "未命名笔记" }
}

/**
 * 规范化代码块顶部栏展示的编程语言角标名称。
 */
private fun formatCodeLanguageBadge(rawLang: String): String {
    val clean = rawLang.trim().lowercase(Locale.ROOT)
    return when (clean) {
        "" -> "代码"
        "kt", "kotlin" -> "Kotlin"
        "swift" -> "Swift"
        "java" -> "Java"
        "js", "javascript" -> "JavaScript"
        "ts", "typescript" -> "TypeScript"
        "py", "python" -> "Python"
        "go", "golang" -> "Go"
        "rs", "rust" -> "Rust"
        "sh", "bash", "zsh", "shell" -> "Shell"
        "json" -> "JSON"
        "yaml", "yml" -> "YAML"
        "xml", "html" -> "HTML/XML"
        "sql" -> "SQL"
        "md", "markdown" -> "Markdown"
        "c", "cpp", "c++" -> "C/C++"
        else -> rawLang.trim().replaceFirstChar { it.titlecase(Locale.ROOT) }
    }
}

/**
 * 判断段落文本是否仅由 `#标签` 标记组成（用于阅读态自动隐藏，避免与页眉标签重复展示）。
 */
private fun isPureHashtagOnlyText(text: String): Boolean {
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return false
    val tokens = trimmed.split(Regex("""\s+""")).filter { it.isNotEmpty() }
    return tokens.isNotEmpty() && tokens.all { token ->
        token.startsWith("#") && token.length > 1 && !token.startsWith("##")
    }
}

/**
 * 列表卡片专用的温润智能相对时间格式化。
 */
private fun formatRelativeNoteTime(epochMillis: Long): String {
    if (epochMillis <= 0L) return "刚刚"
    val now = System.currentTimeMillis()
    val diff = now - epochMillis
    if (diff < 60_000L) return "刚刚"
    if (diff < 3_600_000L) return "${(diff / 60_000L).coerceAtLeast(1)} 分钟前"

    val nowCal = Calendar.getInstance()
    val targetCal = Calendar.getInstance().apply { timeInMillis = epochMillis }
    val sameYear = nowCal.get(Calendar.YEAR) == targetCal.get(Calendar.YEAR)
    val dayDiff = nowCal.get(Calendar.DAY_OF_YEAR) - targetCal.get(Calendar.DAY_OF_YEAR)

    return when {
        sameYear && dayDiff == 0 -> SimpleDateFormat("今天 HH:mm", Locale.CHINA).format(Date(epochMillis))
        sameYear && dayDiff == 1 -> SimpleDateFormat("昨天 HH:mm", Locale.CHINA).format(Date(epochMillis))
        sameYear -> SimpleDateFormat("MM-dd HH:mm", Locale.CHINA).format(Date(epochMillis))
        else -> SimpleDateFormat("yyyy-MM-dd", Locale.CHINA).format(Date(epochMillis))
    }
}

/**
 * 阅读态页眉专用的详细时间格式化。
 */
private fun formatDetailedNoteTime(epochMillis: Long): String {
    if (epochMillis <= 0L) return "刚刚"
    val nowCal = Calendar.getInstance()
    val targetCal = Calendar.getInstance().apply { timeInMillis = epochMillis }
    val pattern = if (nowCal.get(Calendar.YEAR) == targetCal.get(Calendar.YEAR)) {
        "MM月dd日 HH:mm"
    } else {
        "yyyy年MM月dd日 HH:mm"
    }
    return SimpleDateFormat(pattern, Locale.CHINA).format(Date(epochMillis))
}
