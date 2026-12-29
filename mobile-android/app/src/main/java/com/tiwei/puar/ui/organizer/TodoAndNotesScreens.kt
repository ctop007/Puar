package com.tiwei.puar.ui.organizer

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.widget.MediaController
import android.widget.VideoView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.TodoPriority
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.theme.HandworkCard
import com.tiwei.puar.ui.theme.HandworkPillBadge
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.rememberPriorityStyle
import com.tiwei.puar.vault.MarkdownBlock
import com.tiwei.puar.vault.MarkdownMediaParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/**
 * 原生待办清单页（支持 1-3 档优先级梯度配色、上下排序权重调整、计划时间、勾选完成与关联 Markdown 笔记跳转）。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun TodoTabScreen(
    workspace: PuarWorkspaceContainer,
    onJumpToNote: (String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val scope = rememberCoroutineScope()
    val allRecords by workspace.activeDeskRecords.collectAsState()
    val isSyncing by workspace.isSyncingNotes.collectAsState()

    val todos = remember(allRecords) {
        allRecords.filter { it.kind == SyncDeskRecord.KIND_TODO }.sortedWith(SyncDeskRecord.todoComparator)
    }
    val allNotes = remember(allRecords) {
        allRecords.filter { it.kind == SyncDeskRecord.KIND_NOTE }
    }

    var filterMode by remember { mutableIntStateOf(0) } // 0:进行中 1:全部 2:已完成 3:1档 4:2档 5:3档
    var editingTodo by remember { mutableStateOf<SyncDeskRecord?>(null) }
    var showEditSheet by remember { mutableStateOf(false) }

    val filteredTodos = remember(todos, filterMode) {
        when (filterMode) {
            0 -> todos.filter { it.completed == null }
            2 -> todos.filter { it.completed != null }
            3 -> todos.filter { it.priority == TodoPriority.HIGH.code && it.completed == null }
            4 -> todos.filter { it.priority == TodoPriority.MEDIUM.code && it.completed == null }
            5 -> todos.filter { it.priority == TodoPriority.LOW.code && it.completed == null }
            else -> todos
        }
    }

    Scaffold(
        containerColor = Color.Transparent,
        floatingActionButton = {
            FloatingActionButton(
                onClick = {
                    val now = System.currentTimeMillis()
                    editingTodo = SyncDeskRecord(
                        id = UUID.randomUUID().toString().lowercase(),
                        kind = SyncDeskRecord.KIND_TODO,
                        title = "",
                        created = now,
                        updated = now,
                        priority = TodoPriority.HIGH.code,
                    )
                    showEditSheet = true
                },
                containerColor = hw.pineAccent,
                contentColor = Color.White,
            ) {
                Icon(Icons.Outlined.Add, contentDescription = "新建待办")
            }
        },
    ) { innerPadding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column {
                        Text("待办清单", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                        Text(
                            "进行中 ${todos.count { it.completed == null }} 项 · 已完成 ${todos.count { it.completed != null }} 项",
                            fontSize = 12.sp,
                            color = hw.inkSecondary,
                        )
                    }
                    FilledSyncButton(
                        syncing = isSyncing,
                        onClick = { scope.launch { workspace.syncNotesNow(silent = false) } },
                    )
                }
            }

            // 优先级与状态筛选胶囊条
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val labels = listOf(
                        0 to "进行中",
                        1 to "全部",
                        3 to "1档 · 高优",
                        4 to "2档 · 中优",
                        5 to "3档 · 低优",
                        2 to "已完成",
                    )
                    labels.forEach { (code, label) ->
                        FilterChip(
                            selected = filterMode == code,
                            onClick = { filterMode = code },
                            label = { Text(label, fontSize = 12.sp) },
                        )
                    }
                }
            }

            if (filteredTodos.isEmpty()) {
                item {
                    HandworkCard {
                        Text(
                            text = "当前筛选下暂无待办事项，点击右下角「+」即可创建支持 1-3 档优先级与关联笔记的跨端待办。",
                            fontSize = 13.sp,
                            color = hw.inkSecondary,
                        )
                    }
                }
            } else {
                items(filteredTodos, key = { it.id }) { todo ->
                    TodoItemCard(
                        todo = todo,
                        linkedNotes = allNotes.filter { it.id in todo.noteIDs },
                        onToggleDone = { workspace.toggleTodoCompleted(todo) },
                        onMoveUp = { workspace.adjustTodoOrder(todo, -1.0) },
                        onMoveDown = { workspace.adjustTodoOrder(todo, 1.0) },
                        onEdit = {
                            editingTodo = todo
                            showEditSheet = true
                        },
                        onOpenLinkedNote = onJumpToNote,
                    )
                }
            }
        }
    }

    if (showEditSheet && editingTodo != null) {
        TodoEditorBottomSheet(
            initial = editingTodo!!,
            availableNotes = allNotes,
            onSave = { updated ->
                workspace.saveDeskRecord(updated)
                showEditSheet = false
            },
            onDelete = { id ->
                workspace.softDeleteDeskRecord(id)
                showEditSheet = false
            },
            onDismiss = { showEditSheet = false },
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TodoItemCard(
    todo: SyncDeskRecord,
    linkedNotes: List<SyncDeskRecord>,
    onToggleDone: () -> Unit,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
    onEdit: () -> Unit,
    onOpenLinkedNote: (String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val priority = TodoPriority.fromCode(todo.priority)
    val pStyle = rememberPriorityStyle(priority)
    val isDone = todo.completed != null

    HandworkCard(
        containerColor = if (isDone) hw.cardSurface else pStyle.rowTint,
        borderColor = if (isDone) hw.cardBorder else pStyle.borderColor,
        contentPadding = 14.dp,
        onClick = onEdit,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
        ) {
            IconButton(
                onClick = onToggleDone,
                modifier = Modifier.size(28.dp),
            ) {
                Icon(
                    imageVector = if (isDone) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                    contentDescription = "完成状态",
                    tint = if (isDone) hw.pineAccent else pStyle.badgeInk,
                )
            }
            Spacer(Modifier.width(8.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (priority != TodoPriority.NONE) {
                        HandworkPillBadge(
                            text = priority.shortLabel,
                            backgroundColor = pStyle.badgeFill,
                            contentColor = pStyle.badgeInk,
                        )
                    }
                    Text(
                        text = todo.title,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 15.sp,
                        color = if (isDone) hw.inkSecondary else hw.inkPrimary,
                        textDecoration = if (isDone) TextDecoration.LineThrough else TextDecoration.None,
                    )
                }

                if (todo.body.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = todo.body,
                        fontSize = 12.5.sp,
                        color = hw.inkSecondary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                FlowRow(
                    modifier = Modifier.padding(top = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (todo.scheduled != null) {
                        HandworkPillBadge(
                            text = "计划 · ${formatShortDateTime(todo.scheduled)}",
                            backgroundColor = hw.subtleSurface,
                            contentColor = hw.inkSecondary,
                        )
                    }
                    linkedNotes.forEach { note ->
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(hw.pineSoft)
                                .clickable { onOpenLinkedNote(note.id) }
                                .padding(horizontal = 8.dp, vertical = 3.dp),
                        ) {
                            Text(
                                text = "笔记 · ${note.title}",
                                fontSize = 11.sp,
                                color = hw.pineAccent,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                    }
                }
            }
            if (!isDone) {
                Column {
                    IconButton(onClick = onMoveUp, modifier = Modifier.size(24.dp)) {
                        Icon(Icons.Outlined.ArrowUpward, contentDescription = "上移", modifier = Modifier.size(16.dp), tint = hw.inkSecondary)
                    }
                    IconButton(onClick = onMoveDown, modifier = Modifier.size(24.dp)) {
                        Icon(Icons.Outlined.ArrowDownward, contentDescription = "下移", modifier = Modifier.size(16.dp), tint = hw.inkSecondary)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun TodoEditorBottomSheet(
    initial: SyncDeskRecord,
    availableNotes: List<SyncDeskRecord>,
    onSave: (SyncDeskRecord) -> Unit,
    onDelete: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    var title by remember { mutableStateOf(initial.title) }
    var body by remember { mutableStateOf(initial.body) }
    var priorityCode by remember { mutableIntStateOf(initial.priority) }
    var scheduledMillis by remember { mutableStateOf(initial.scheduled) }
    var linkedNoteIds by remember { mutableStateOf(initial.noteIDs.toSet()) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = hw.canvasBackground,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = if (initial.title.isEmpty()) "新建待办事项" else "编辑待办事项",
                    fontWeight = FontWeight.Bold,
                    fontSize = 18.sp,
                    color = hw.inkPrimary,
                )
                if (initial.title.isNotEmpty()) {
                    IconButton(onClick = { onDelete(initial.id) }) {
                        Icon(Icons.Outlined.DeleteOutline, contentDescription = "删除待办", tint = hw.dangerRed)
                    }
                }
            }

            OutlinedTextField(
                value = title,
                onValueChange = { title = it },
                label = { Text("待办标题") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )

            OutlinedTextField(
                value = body,
                onValueChange = { body = it },
                label = { Text("补充说明（可选）") },
                minLines = 2,
                maxLines = 4,
                modifier = Modifier.fillMaxWidth(),
            )

            // 1-3 档优先级选择器
            Text("优先级档位", fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, color = hw.inkPrimary)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(TodoPriority.HIGH, TodoPriority.MEDIUM, TodoPriority.LOW, TodoPriority.NONE).forEach { p ->
                    val style = rememberPriorityStyle(p)
                    val selected = priorityCode == p.code
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (selected) style.badgeFill else hw.cardSurface)
                            .border(
                                width = if (selected) 1.5.dp else 1.dp,
                                color = if (selected) style.badgeInk else hw.cardBorder,
                                shape = RoundedCornerShape(10.dp),
                            )
                            .clickable { priorityCode = p.code }
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                    ) {
                        Text(
                            text = p.title.substringBefore(' '),
                            color = if (selected) style.badgeInk else hw.inkSecondary,
                            fontSize = 12.5.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
                        )
                    }
                }
            }

            // 计划时间快捷设定
            Text("计划时间", fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, color = hw.inkPrimary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val now = System.currentTimeMillis()
                FilterChip(
                    selected = scheduledMillis == null,
                    onClick = { scheduledMillis = null },
                    label = { Text("不设时间") },
                )
                FilterChip(
                    selected = false,
                    onClick = { scheduledMillis = now + 2 * 3_600_000L },
                    leadingIcon = { Icon(Icons.Outlined.Schedule, contentDescription = null, modifier = Modifier.size(15.dp)) },
                    label = { Text("今天 2 小时后") },
                )
                FilterChip(
                    selected = false,
                    onClick = { scheduledMillis = now + 24 * 3_600_000L },
                    label = { Text("明天此时") },
                )
                FilterChip(
                    selected = false,
                    onClick = { scheduledMillis = now + 3 * 24 * 3_600_000L },
                    label = { Text("3 天后") },
                )
            }
            if (scheduledMillis != null) {
                Text("已设时间：${formatShortDateTime(scheduledMillis!!)}", fontSize = 12.sp, color = hw.pineAccent)
            }

            // 关联 Markdown 笔记
            if (availableNotes.isNotEmpty()) {
                Text("关联 Markdown 笔记", fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, color = hw.inkPrimary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    availableNotes.take(12).forEach { note ->
                        val linked = note.id in linkedNoteIds
                        FilterChip(
                            selected = linked,
                            onClick = {
                                linkedNoteIds = if (linked) linkedNoteIds - note.id else linkedNoteIds + note.id
                            },
                            leadingIcon = { Icon(Icons.Outlined.Link, contentDescription = null, modifier = Modifier.size(15.dp)) },
                            label = { Text(note.title.take(16)) },
                        )
                    }
                }
            }

            Button(
                onClick = {
                    onSave(
                        initial.copy(
                            title = title.trim().ifEmpty { "未命名待办" },
                            body = body.trim(),
                            priority = priorityCode,
                            scheduled = scheduledMillis,
                            noteIDs = linkedNoteIds.toList(),
                            updated = System.currentTimeMillis(),
                        ),
                    )
                },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
            ) {
                Text("保存并自动同步")
            }
            Spacer(Modifier.height(20.dp))
        }
    }
}

/**
 * 原生 Markdown 笔记与本地目录图床（`NotesVault/`）主界面。
 */
@Composable
fun NotesTabScreen(
    workspace: PuarWorkspaceContainer,
    externalSelectedNoteId: String?,
    onClearExternalSelection: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val scope = rememberCoroutineScope()
    val allRecords by workspace.activeDeskRecords.collectAsState()
    val isSyncing by workspace.isSyncingNotes.collectAsState()

    val notes = remember(allRecords) {
        allRecords.filter { it.kind == SyncDeskRecord.KIND_NOTE }
            .sortedWith(compareByDescending<SyncDeskRecord> { it.pinned }.thenByDescending { it.updated })
    }

    var searchQuery by remember { mutableStateOf("") }
    var selectedTag by remember { mutableStateOf<String?>(null) }
    var activeNoteId by remember { mutableStateOf<String?>(null) }

    // 响应来自待办卡片的「打开关联笔记」跳转
    if (externalSelectedNoteId != null && activeNoteId != externalSelectedNoteId) {
        activeNoteId = externalSelectedNoteId
        onClearExternalSelection()
    }

    val activeNote = remember(notes, activeNoteId) {
        notes.firstOrNull { it.id == activeNoteId }
    }

    if (activeNote != null) {
        MarkdownNoteDetailAndEditor(
            note = activeNote,
            workspace = workspace,
            onBack = { activeNoteId = null },
        )
        return
    }

    val allTags = remember(notes) {
        notes.flatMap { it.tags }.distinct().sorted()
    }

    val filteredNotes = remember(notes, searchQuery, selectedTag) {
        val q = searchQuery.trim().lowercase()
        notes.filter { note ->
            val tagMatch = selectedTag == null || selectedTag in note.tags
            val queryMatch = q.isEmpty() ||
                note.title.lowercase().contains(q) ||
                note.body.lowercase().contains(q) ||
                note.tags.any { it.lowercase().contains(q) }
            tagMatch && queryMatch
        }
    }

    Scaffold(
        containerColor = Color.Transparent,
        floatingActionButton = {
            FloatingActionButton(
                onClick = {
                    val now = System.currentTimeMillis()
                    val fresh = SyncDeskRecord(
                        id = UUID.randomUUID().toString().lowercase(),
                        kind = SyncDeskRecord.KIND_NOTE,
                        title = "新笔记",
                        body = "",
                        created = now,
                        updated = now,
                    )
                    workspace.saveDeskRecord(fresh)
                    activeNoteId = fresh.id
                },
                containerColor = hw.pineAccent,
                contentColor = Color.White,
            ) {
                Icon(Icons.Outlined.Add, contentDescription = "新建笔记")
            }
        },
    ) { innerPadding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column {
                        Text("Markdown 笔记", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                        Text("本地图床 NotesVault/notes + media · 离线可用", fontSize = 11.5.sp, color = hw.inkSecondary)
                    }
                    FilledSyncButton(
                        syncing = isSyncing,
                        onClick = { scope.launch { workspace.syncNotesNow(silent = false) } },
                    )
                }
            }

            // 全文搜索框
            item {
                OutlinedTextField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = { Text("全文搜索标题、Markdown 正文或 #标签…", fontSize = 13.sp) },
                    leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null) },
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            // #tag 标签横向胶囊过滤栏
            if (allTags.isNotEmpty()) {
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        FilterChip(
                            selected = selectedTag == null,
                            onClick = { selectedTag = null },
                            label = { Text("全部标签", fontSize = 12.sp) },
                        )
                        allTags.forEach { tag ->
                            FilterChip(
                                selected = selectedTag == tag,
                                onClick = { selectedTag = if (selectedTag == tag) null else tag },
                                label = { Text("#$tag", fontSize = 12.sp) },
                            )
                        }
                    }
                }
            }

            if (filteredNotes.isEmpty()) {
                item {
                    HandworkCard {
                        Text("没有匹配的 Markdown 笔记，点击右下角「+」创建一篇支持拍照、相册图片与视频的笔记。", fontSize = 13.sp, color = hw.inkSecondary)
                    }
                }
            } else {
                items(filteredNotes, key = { it.id }) { note ->
                    NoteSummaryCard(
                        note = note,
                        onClick = { activeNoteId = note.id },
                        onTogglePin = {
                            workspace.saveDeskRecord(note.copy(pinned = !note.pinned, updated = System.currentTimeMillis()))
                        },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun NoteSummaryCard(
    note: SyncDeskRecord,
    onClick: () -> Unit,
    onTogglePin: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    HandworkCard(contentPadding = 14.dp, onClick = onClick) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                if (note.pinned) {
                    HandworkPillBadge(text = "置顶")
                    Spacer(Modifier.width(6.dp))
                }
                Text(
                    text = note.title,
                    fontWeight = FontWeight.Bold,
                    fontSize = 15.5.sp,
                    color = hw.inkPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            IconButton(onClick = onTogglePin, modifier = Modifier.size(28.dp)) {
                Icon(
                    Icons.Outlined.PushPin,
                    contentDescription = "置顶",
                    tint = if (note.pinned) hw.pineAccent else hw.inkSecondary,
                    modifier = Modifier.size(17.dp),
                )
            }
        }

        if (note.body.isNotBlank()) {
            Spacer(Modifier.height(4.dp))
            Text(
                text = note.body.replace("\n", " ").trim(),
                fontSize = 12.5.sp,
                color = hw.inkSecondary,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }

        Spacer(Modifier.height(8.dp))
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(formatShortDateTime(note.updated), fontSize = 11.sp, color = hw.inkSecondary)
            if (note.mediaRefs.isNotEmpty()) {
                HandworkPillBadge(
                    text = "媒体 ${note.mediaRefs.size}",
                    backgroundColor = hw.subtleSurface,
                    contentColor = hw.inkSecondary,
                )
            }
            note.tags.forEach { tag ->
                HandworkPillBadge(text = "#$tag")
            }
        }
    }
}

/**
 * 单篇 Markdown 笔记原生编辑器与实时渲染阅读器（含快捷格式工具栏、拍照/录像/相册图床导入、原图双指缩放与内联视频播放）。
 */
@Composable
private fun MarkdownNoteDetailAndEditor(
    note: SyncDeskRecord,
    workspace: PuarWorkspaceContainer,
    onBack: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var title by remember(note.id) { mutableStateOf(note.title) }
    var body by remember(note.id) { mutableStateOf(note.body) }
    var tagsText by remember(note.id) { mutableStateOf(note.tags.joinToString(" ") { "#$it" }) }
    var previewMode by remember { mutableStateOf(note.body.isNotBlank()) }
    var fullscreenImageFile by remember { mutableStateOf<File?>(null) }

    // 相机拍照与录像临时输出文件
    var pendingCameraPhotoFile by remember { mutableStateOf<File?>(null) }
    var pendingCameraVideoFile by remember { mutableStateOf<File?>(null) }

    fun persistEdits() {
        val manualTags = tagsText.split(Regex("""[\s,]+"""))
            .map { it.trim().removePrefix("#") }
            .filter { it.isNotEmpty() }
        workspace.saveDeskRecord(
            note.copy(
                title = title.trim().ifEmpty { "未命名笔记" },
                body = body,
                tags = manualTags,
                updated = System.currentTimeMillis(),
            ),
        )
    }

    fun appendMarkdownSnippet(snippet: String) {
        body = if (body.isEmpty() || body.endsWith("\n")) {
            "$body$snippet\n"
        } else {
            "$body\n\n$snippet\n"
        }
        persistEdits()
    }

    // 相册选图片插入本地图床
    val pickImageLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                workspace.importMediaUriIntoNotesVault(uri, forceVideo = false)
                    .onSuccess { snippet -> appendMarkdownSnippet(snippet) }
                    .onFailure { workspace.postToast("插入图片失败：${it.message}") }
            }
        }
    }

    // 相册选视频插入本地图床
    val pickVideoLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                workspace.importMediaUriIntoNotesVault(uri, forceVideo = true)
                    .onSuccess { snippet -> appendMarkdownSnippet(snippet) }
                    .onFailure { workspace.postToast("插入视频失败：${it.message}") }
            }
        }
    }

    // 相机拍照插入本地图床
    val takePhotoLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.TakePicture(),
    ) { success ->
        val file = pendingCameraPhotoFile
        if (success && file != null && file.exists()) {
            scope.launch(Dispatchers.IO) {
                val (snippet, _) = workspace.notesVault.importMediaStream(
                    extension = "jpg",
                    altLabel = "拍照图片",
                    isVideo = false,
                    openStream = { file.inputStream() },
                )
                file.delete()
                withContext(Dispatchers.Main) { appendMarkdownSnippet(snippet) }
            }
        }
    }

    // 相机录制视频插入本地图床
    val captureVideoLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CaptureVideo(),
    ) { success ->
        val file = pendingCameraVideoFile
        if (success && file != null && file.exists() && file.length() > 0L) {
            scope.launch(Dispatchers.IO) {
                val (snippet, _) = workspace.notesVault.importMediaStream(
                    extension = "mp4",
                    altLabel = "video",
                    isVideo = true,
                    openStream = { file.inputStream() },
                )
                file.delete()
                withContext(Dispatchers.Main) { appendMarkdownSnippet(snippet) }
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        // 顶部返回、预览/编辑切换与保存删除操作栏
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            TextButton(
                onClick = {
                    persistEdits()
                    onBack()
                },
            ) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "返回")
                Spacer(Modifier.width(4.dp))
                Text("保存返回")
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                OutlinedButton(
                    onClick = {
                        persistEdits()
                        previewMode = !previewMode
                    },
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    Icon(
                        if (previewMode) Icons.Outlined.Edit else Icons.Outlined.Visibility,
                        contentDescription = null,
                        modifier = Modifier.size(16.dp),
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(if (previewMode) "编辑源码" else "渲染预览", fontSize = 12.5.sp)
                }
                IconButton(
                    onClick = {
                        workspace.softDeleteDeskRecord(note.id)
                        onBack()
                    },
                ) {
                    Icon(Icons.Outlined.DeleteOutline, contentDescription = "删除笔记", tint = hw.dangerRed)
                }
            }
        }

        Spacer(Modifier.height(6.dp))

        if (!previewMode) {
            // 快捷格式与多媒体图床插入工具栏
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .clip(RoundedCornerShape(12.dp))
                    .background(hw.cardSurface)
                    .border(1.dp, hw.cardBorder, RoundedCornerShape(12.dp))
                    .padding(horizontal = 8.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ToolbarChip("# 标题") { appendMarkdownSnippet("## 小节标题") }
                ToolbarChip("**粗体**") { body += " **重点文字** " }
                ToolbarChip("- [ ] 清单") { appendMarkdownSnippet("- [ ] 待完成事项") }
                ToolbarChip("代码块") { appendMarkdownSnippet("```kotlin\n// 代码片段\n```") }
                ToolbarChip("#标签") { body += " #灵感 " }

                // 相册图片
                IconButton(
                    onClick = {
                        pickImageLauncher.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
                        )
                    },
                ) {
                    Icon(Icons.Outlined.Image, contentDescription = "插入相册图片", tint = hw.pineAccent)
                }
                // 相机拍照
                IconButton(
                    onClick = {
                        val tmp = File(context.cacheDir, "capture_photo_${System.currentTimeMillis()}.jpg")
                        pendingCameraPhotoFile = tmp
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", tmp)
                        takePhotoLauncher.launch(uri)
                    },
                ) {
                    Icon(Icons.Outlined.CameraAlt, contentDescription = "拍照插入图床", tint = hw.pineAccent)
                }
                // 相册视频
                IconButton(
                    onClick = {
                        pickVideoLauncher.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly),
                        )
                    },
                ) {
                    Icon(Icons.Outlined.Movie, contentDescription = "插入相册视频", tint = hw.pineAccent)
                }
                // 相机录像
                IconButton(
                    onClick = {
                        val tmp = File(context.cacheDir, "capture_video_${System.currentTimeMillis()}.mp4")
                        pendingCameraVideoFile = tmp
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", tmp)
                        captureVideoLauncher.launch(uri)
                    },
                ) {
                    Icon(Icons.Outlined.Videocam, contentDescription = "录制视频插入图床", tint = hw.pineAccent)
                }
            }

            Spacer(Modifier.height(10.dp))
            OutlinedTextField(
                value = title,
                onValueChange = { title = it },
                label = { Text("笔记标题") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(8.dp))
            OutlinedTextField(
                value = tagsText,
                onValueChange = { tagsText = it },
                label = { Text("标签（以空格分隔，如 #产品 #周报）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(8.dp))
            OutlinedTextField(
                value = body,
                onValueChange = { body = it },
                placeholder = { Text("使用标准 Markdown 撰写，插入的照片与视频将自动存入 NotesVault/media/<sha256>.<ext>…") },
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            )
        } else {
            // 原生 Markdown 实时渲染阅读器（含原图放大浏览与内联视频播放）
            val blocks = remember(body) { MarkdownMediaParser.parseBlocks(body) }
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                HandworkCard {
                    Text(title, fontSize = 21.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "文件：NotesVault/notes/${note.id}.md",
                        fontSize = 11.sp,
                        color = hw.inkSecondary,
                        fontFamily = FontFamily.Monospace,
                    )
                    Spacer(Modifier.height(12.dp))
                    HorizontalDivider(color = hw.cardBorder)
                    Spacer(Modifier.height(12.dp))

                    if (blocks.isEmpty()) {
                        Text("暂无正文内容，点击右上角「编辑源码」开始撰写或插入图片与视频。", color = hw.inkSecondary, fontSize = 13.5.sp)
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            blocks.forEach { block ->
                                RenderedMarkdownBlockView(
                                    block = block,
                                    workspace = workspace,
                                    onOpenFullscreenImage = { fullscreenImageFile = it },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // 原图双指缩放全屏查看器
    fullscreenImageFile?.let { imgFile ->
        FullscreenZoomableImageDialog(
            imageFile = imgFile,
            onDismiss = { fullscreenImageFile = null },
        )
    }
}

@Composable
private fun ToolbarChip(label: String, onClick: () -> Unit) {
    val hw = LocalHandworkColors.current
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(hw.subtleSurface)
            .clickable { onClick() }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    ) {
        Text(label, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = hw.inkPrimary)
    }
}

@Composable
private fun RenderedMarkdownBlockView(
    block: MarkdownBlock,
    workspace: PuarWorkspaceContainer,
    onOpenFullscreenImage: (File) -> Unit,
) {
    val hw = LocalHandworkColors.current
    when (block) {
        is MarkdownBlock.Heading -> {
            val size = when (block.level) {
                1 -> 20.sp
                2 -> 17.5.sp
                else -> 15.5.sp
            }
            Text(block.text, fontSize = size, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
        }

        is MarkdownBlock.Paragraph -> {
            Text(block.text, fontSize = 14.5.sp, lineHeight = 22.sp, color = hw.inkPrimary)
        }

        is MarkdownBlock.BulletItem -> {
            Row(verticalAlignment = Alignment.Top) {
                Text("•  ", fontWeight = FontWeight.Bold, color = hw.pineAccent)
                Text(block.text, fontSize = 14.5.sp, lineHeight = 21.sp, color = hw.inkPrimary)
            }
        }

        is MarkdownBlock.TaskItem -> {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    imageVector = if (block.checked) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                    contentDescription = null,
                    tint = if (block.checked) hw.pineAccent else hw.inkSecondary,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = block.text,
                    fontSize = 14.5.sp,
                    color = if (block.checked) hw.inkSecondary else hw.inkPrimary,
                    textDecoration = if (block.checked) TextDecoration.LineThrough else TextDecoration.None,
                )
            }
        }

        is MarkdownBlock.Quote -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .background(hw.subtleSurface)
                    .padding(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(3.dp)
                        .height(20.dp)
                        .background(hw.pineAccent),
                )
                Spacer(Modifier.width(10.dp))
                Text(block.text, fontSize = 13.5.sp, color = hw.inkSecondary)
            }
        }

        is MarkdownBlock.CodeBlock -> {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(hw.subtleSurface)
                    .padding(12.dp),
            ) {
                if (block.language.isNotBlank()) {
                    Text(block.language, fontSize = 11.sp, color = hw.pineAccent, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(4.dp))
                }
                Text(block.code, fontFamily = FontFamily.Monospace, fontSize = 12.5.sp, color = hw.inkPrimary)
            }
        }

        MarkdownBlock.Divider -> {
            HorizontalDivider(color = hw.cardBorder)
        }

        is MarkdownBlock.ImageMedia -> {
            val file = workspace.notesVault.resolveMediaFile(block.fileName)
            LocalVaultImageCard(
                mediaFile = file,
                caption = block.altText,
                onClick = { if (file != null && file.exists()) onOpenFullscreenImage(file) },
            )
        }

        is MarkdownBlock.VideoMedia -> {
            val file = workspace.notesVault.resolveMediaFile(block.fileName)
            InlineVaultVideoPlayerCard(mediaFile = file, fileName = block.fileName)
        }
    }
}

@Composable
private fun LocalVaultImageCard(
    mediaFile: File?,
    caption: String,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val bitmap by produceState<Bitmap?>(initialValue = null, key1 = mediaFile?.absolutePath) {
        value = withContext(Dispatchers.IO) {
            if (mediaFile != null && mediaFile.exists()) {
                runCatching { BitmapFactory.decodeFile(mediaFile.absolutePath) }.getOrNull()
            } else {
                null
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(hw.subtleSurface)
            .clickable { onClick() },
    ) {
        val bmp = bitmap
        if (bmp != null) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = caption,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(210.dp),
            )
            Text(
                text = "${caption.ifBlank { "图床图片" }} · 点击放大查看原图",
                fontSize = 11.5.sp,
                color = hw.inkSecondary,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            )
        } else {
            Text(
                text = "图床图片待同步：${mediaFile?.name ?: caption}（连接电脑后将自动流式拉取）",
                fontSize = 12.5.sp,
                color = hw.inkSecondary,
                modifier = Modifier.padding(14.dp),
            )
        }
    }
}

@Composable
private fun InlineVaultVideoPlayerCard(
    mediaFile: File?,
    fileName: String,
) {
    val hw = LocalHandworkColors.current
    var playing by remember { mutableStateOf(false) }

    val posterBitmap by produceState<Bitmap?>(initialValue = null, key1 = mediaFile?.absolutePath) {
        value = withContext(Dispatchers.IO) {
            if (mediaFile != null && mediaFile.exists()) {
                runCatching {
                    val retriever = MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(mediaFile.absolutePath)
                        retriever.getFrameAtTime(0)
                    } finally {
                        runCatching { retriever.release() }
                    }
                }.getOrNull()
            } else {
                null
            }
        }
    }

    if (mediaFile == null || !mediaFile.exists()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(hw.subtleSurface)
                .padding(14.dp),
        ) {
            Text("图床视频待同步：$fileName（连接电脑后自动流式下载）", fontSize = 12.5.sp, color = hw.inkSecondary)
        }
        return
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(Color.Black),
    ) {
        if (!playing) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(210.dp)
                    .clickable { playing = true },
                contentAlignment = Alignment.Center,
            ) {
                posterBitmap?.let { bmp ->
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = "视频封面",
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                Box(
                    modifier = Modifier
                        .size(54.dp)
                        .clip(CircleShape)
                        .background(Color(0xAA181C1A)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Outlined.PlayCircle,
                        contentDescription = "内联播放视频",
                        tint = Color.White,
                        modifier = Modifier.size(36.dp),
                    )
                }
            }
        } else {
            AndroidView(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(220.dp),
                factory = { ctx ->
                    VideoView(ctx).apply {
                        val mc = MediaController(ctx)
                        mc.setAnchorView(this)
                        setMediaController(mc)
                        setVideoPath(mediaFile.absolutePath)
                        start()
                    }
                },
            )
        }
    }
}

@Composable
private fun FullscreenZoomableImageDialog(
    imageFile: File,
    onDismiss: () -> Unit,
) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    val bmp = remember(imageFile.absolutePath) {
        runCatching { BitmapFactory.decodeFile(imageFile.absolutePath) }.getOrNull()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xEE0D100F))
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(1f, 5f)
                        if (scale > 1f) {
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
            if (bmp != null) {
                Image(
                    bitmap = bmp.asImageBitmap(),
                    contentDescription = "原图浏览",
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
            }
            OutlinedButton(
                onClick = onDismiss,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(20.dp),
            ) {
                Text("关闭原图", color = Color.White)
            }
        }
    }
}

@Composable
private fun FilledSyncButton(syncing: Boolean, onClick: () -> Unit) {
    val hw = LocalHandworkColors.current
    OutlinedButton(
        onClick = onClick,
        enabled = !syncing,
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
        shape = RoundedCornerShape(10.dp),
    ) {
        if (syncing) {
            CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = hw.pineAccent)
        } else {
            Icon(Icons.Outlined.Sync, contentDescription = null, modifier = Modifier.size(16.dp), tint = hw.pineAccent)
        }
        Spacer(Modifier.width(5.dp))
        Text(if (syncing) "同步中" else "双向同步", fontSize = 12.5.sp)
    }
}

private fun formatShortDateTime(epochMillis: Long): String {
    val sdf = SimpleDateFormat("MM-dd HH:mm", Locale.CHINA)
    return sdf.format(Date(epochMillis))
}
