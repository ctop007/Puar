package com.tiwei.puar.ui.organizer

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.AccessTime
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDefaults
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerDefaults
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.TodoPriority
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkCompactSearchField
import com.tiwei.puar.ui.components.HandworkDestructiveButton
import com.tiwei.puar.ui.components.HandworkFilterPill
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkHeaderIconButton
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSearchField
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSegmentOption
import com.tiwei.puar.ui.components.HandworkSegmentedControl
import com.tiwei.puar.ui.components.HandworkSoftInput
import com.tiwei.puar.ui.components.HandworkTabHeader
import com.tiwei.puar.ui.components.TransferIncomingFloatStrip
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.rememberPriorityStyle
import com.tiwei.puar.vault.MarkdownMediaParser
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.util.Locale
import java.util.UUID

/**
 * 视图分段枚举：待办 / 今日 / 已完成。
 */
private enum class TodoPrimarySegment {
    ACTIVE,
    TODAY,
    COMPLETED,
}

/**
 * 顶栏筛选菜单条件枚举。
 */
private enum class TodoSecondaryFilter(val label: String) {
    ALL("全部优先级"),
    PRIORITY_HIGH("1档高优"),
    PRIORITY_MEDIUM("2档中优"),
    PRIORITY_LOW("3档低优"),
    OVERDUE("仅看逾期"),
}

/**
 * 待办详情编辑抽屉模式（新建或编辑已有任务）。
 */
@Immutable
private sealed interface TodoEditorMode {
    data class CreateNew(
        val initialTitle: String = "",
        val initialPriorityCode: Int = TodoPriority.NONE.code,
        val initialScheduledMillis: Long? = null,
    ) : TodoEditorMode

    data class EditExisting(
        val record: SyncDeskRecord,
    ) : TodoEditorMode
}

/**
 * Puar 消费级极简待办页面（对标 Things 3 / Apple Reminders）：
 * - 极简顶栏（大标题 + 搜索 + 筛选/同步菜单 + 设置入口）；
 * - 单行视图分段（待办 / 今日 / 已完成）与按需浮现的筛选清除胶囊；
 * - 纯净白/深墨高呼吸感任务列表（仅通过圆环描边色与微淡圆心表达优先级，绝不整行染色）；
 * - 右下角精致 `+` 悬浮按钮呼出自动聚焦极速录入弹窗，点击任务行打开原生级完整详情编辑抽屉。
 */
@Composable
fun TodoTabScreen(
    workspace: PuarWorkspaceContainer,
    onJumpToNote: (String) -> Unit,
    pendingTransferCount: Int = 0,
    activeTransferJobCount: Int = 0,
    onOpenTransfer: () -> Unit = {},
    onOpenSettings: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val coroutineScope = rememberCoroutineScope()

    val connectionState by workspace.connectionState.collectAsState()
    val allRecords by workspace.activeDeskRecords.collectAsState()
    val isSyncingNotes by workspace.isSyncingNotes.collectAsState()

    // 每 30 秒自动刷新时间戳，保证跨分钟逾期状态与相对时间准确更新
    val nowMillis by produceState(initialValue = System.currentTimeMillis()) {
        while (true) {
            delay(30_000L)
            value = System.currentTimeMillis()
        }
    }

    var primarySegment by remember { mutableStateOf(TodoPrimarySegment.ACTIVE) }
    var secondaryFilter by remember { mutableStateOf(TodoSecondaryFilter.ALL) }
    var showSearchBar by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var showFilterMenu by remember { mutableStateOf(false) }

    var showQuickAddSheet by remember { mutableStateOf(false) }
    var editorMode by remember { mutableStateOf<TodoEditorMode?>(null) }

    val searchFocusRequester = remember { FocusRequester() }
    LaunchedEffect(showSearchBar) {
        if (showSearchBar) {
            runCatching { searchFocusRequester.requestFocus() }
        }
    }

    val endOfTodayMillis = remember(nowMillis) { computeEndOfTodayMillis(nowMillis) }

    val allTodos = remember(allRecords) {
        allRecords.filter { it.kind == SyncDeskRecord.KIND_TODO }
    }
    val allNotes = remember(allRecords) {
        allRecords
            .filter { it.kind == SyncDeskRecord.KIND_NOTE }
            .sortedWith(
                compareByDescending<SyncDeskRecord> { it.pinned }
                    .thenByDescending { it.updated },
            )
    }
    val notesById = remember(allNotes) { allNotes.associateBy { it.id } }

    val activeTodos = remember(allTodos) {
        allTodos.filter { it.completed == null }.sortedWith(SyncDeskRecord.todoComparator)
    }
    val todayFocusTodos = remember(activeTodos, endOfTodayMillis) {
        activeTodos.filter { it.scheduled != null && it.scheduled <= endOfTodayMillis }
    }
    val completedTodos = remember(allTodos) {
        allTodos
            .filter { it.completed != null }
            .sortedWith(compareByDescending<SyncDeskRecord> { it.completed ?: it.updated })
    }

    val primaryBaseList = when (primarySegment) {
        TodoPrimarySegment.ACTIVE -> activeTodos
        TodoPrimarySegment.TODAY -> todayFocusTodos
        TodoPrimarySegment.COMPLETED -> completedTodos
    }

    val filteredTodos = remember(primaryBaseList, secondaryFilter, searchQuery, nowMillis, notesById) {
        val cleanQuery = searchQuery.trim()
        primaryBaseList.filter { todo ->
            val matchesSecondary = when (secondaryFilter) {
                TodoSecondaryFilter.ALL -> true
                TodoSecondaryFilter.PRIORITY_HIGH -> todo.priority == TodoPriority.HIGH.code
                TodoSecondaryFilter.PRIORITY_MEDIUM -> todo.priority == TodoPriority.MEDIUM.code
                TodoSecondaryFilter.PRIORITY_LOW -> todo.priority == TodoPriority.LOW.code
                TodoSecondaryFilter.OVERDUE ->
                    todo.completed == null && todo.scheduled != null && todo.scheduled < nowMillis
            }
            if (!matchesSecondary) return@filter false

            if (cleanQuery.isEmpty()) {
                true
            } else {
                val matchedLinkedNote = todo.noteIDs.any { id ->
                    notesById[id]?.title?.contains(cleanQuery, ignoreCase = true) == true
                }
                todo.title.contains(cleanQuery, ignoreCase = true) ||
                    todo.body.contains(cleanQuery, ignoreCase = true) ||
                    todo.tags.any { it.contains(cleanQuery, ignoreCase = true) } ||
                    matchedLinkedNote
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // 1. 极简原生顶栏：「待办」 + 搜索 + 筛选/同步 + 无感快传 + 设置
            HandworkTabHeader(
                title = "待办",
                connectionState = connectionState,
                onOpenSettings = onOpenSettings,
                pendingTransferCount = pendingTransferCount,
                hasActiveTransfer = activeTransferJobCount > 0,
                onOpenTransfer = onOpenTransfer,
                actions = {
                    HandworkHeaderIconButton(
                        icon = Icons.Outlined.Search,
                        contentDescription = "搜索待办",
                        active = showSearchBar || searchQuery.isNotBlank(),
                        onClick = {
                            showSearchBar = !showSearchBar
                            if (!showSearchBar) searchQuery = ""
                        },
                    )
                    Box {
                        HandworkHeaderIconButton(
                            icon = Icons.Outlined.FilterList,
                            contentDescription = "筛选与同步",
                            active = secondaryFilter != TodoSecondaryFilter.ALL,
                            showIndicatorDot = secondaryFilter != TodoSecondaryFilter.ALL,
                            loading = isSyncingNotes,
                            onClick = { showFilterMenu = true },
                        )
                        DropdownMenu(
                            expanded = showFilterMenu,
                            onDismissRequest = { showFilterMenu = false },
                            modifier = Modifier.background(hw.surfaceElevated),
                        ) {
                            TodoSecondaryFilter.entries.forEach { option ->
                                val selected = secondaryFilter == option
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = option.label,
                                            color = if (selected) hw.inkAccent else hw.textPrimary,
                                            fontSize = 13.5.sp,
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                        )
                                    },
                                    trailingIcon = if (selected) {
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
                                        secondaryFilter = option
                                        if (option == TodoSecondaryFilter.OVERDUE && primarySegment == TodoPrimarySegment.COMPLETED) {
                                            primarySegment = TodoPrimarySegment.ACTIVE
                                        }
                                        showFilterMenu = false
                                    },
                                )
                            }
                            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = "立即同步待办",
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
                                    showFilterMenu = false
                                    coroutineScope.launch { workspace.syncNotesNow(silent = false) }
                                },
                            )
                        }
                    }
                },
            )

            // 原地按需展开的紧凑搜索栏（默认隐藏）
            AnimatedVisibility(
                visible = showSearchBar,
                enter = fadeIn(tween(150)) + expandVertically(tween(170)),
                exit = fadeOut(tween(130)) + shrinkVertically(tween(150)),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, bottom = 8.dp),
                ) {
                    HandworkCompactSearchField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        placeholder = "搜索待办、备注、#标签或关联笔记…",
                        focusRequester = searchFocusRequester,
                    )
                }
            }

            // 条件性无感快传微提示条（无待收/无传输时 0dp 完全隐藏）
            TransferIncomingFloatStrip(
                pendingOutboxCount = pendingTransferCount,
                activeJobCount = activeTransferJobCount,
                onOpenTransfer = onOpenTransfer,
            )

            // 2. 单行极简视图分段：「待办 N」「今日 N」「已完成 N」
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
            ) {
                HandworkSegmentedControl(
                    options = listOf(
                        HandworkSegmentOption(
                            value = TodoPrimarySegment.ACTIVE,
                            title = "待办",
                            count = activeTodos.size,
                        ),
                        HandworkSegmentOption(
                            value = TodoPrimarySegment.TODAY,
                            title = "今日",
                            count = todayFocusTodos.size,
                        ),
                        HandworkSegmentOption(
                            value = TodoPrimarySegment.COMPLETED,
                            title = "已完成",
                            count = completedTodos.size,
                        ),
                    ),
                    selectedValue = primarySegment,
                    onSelect = { selected ->
                        primarySegment = selected
                        if (selected == TodoPrimarySegment.COMPLETED && secondaryFilter == TodoSecondaryFilter.OVERDUE) {
                            secondaryFilter = TodoSecondaryFilter.ALL
                        }
                    },
                )
            }

            // 仅当激活了次级筛选时，在分段下方浮现一键清除小筛选胶囊
            AnimatedVisibility(
                visible = secondaryFilter != TodoSecondaryFilter.ALL,
                enter = fadeIn(tween(140)) + expandVertically(tween(160)),
                exit = fadeOut(tween(120)) + shrinkVertically(tween(140)),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, top = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(hw.softAccent)
                            .clickable(role = Role.Button) { secondaryFilter = TodoSecondaryFilter.ALL }
                            .padding(horizontal = 11.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Text(
                            text = "筛选：${secondaryFilter.label}",
                            color = hw.inkAccent,
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Icon(
                            imageVector = Icons.Outlined.Close,
                            contentDescription = "清除筛选",
                            tint = hw.inkAccent,
                            modifier = Modifier.size(13.dp),
                        )
                    }
                }
            }

            // 3. 高呼吸感待办列表流（20dp 无框浮卡，间距 10dp）
            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentPadding = PaddingValues(start = 16.dp, top = 10.dp, end = 16.dp, bottom = 96.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (filteredTodos.isEmpty()) {
                    item(key = "todo_clean_empty") {
                        val (emptyTitle, emptyHint) = resolveEmptyStateCopy(
                            primarySegment = primarySegment,
                            secondaryFilter = secondaryFilter,
                            hasSearchQuery = searchQuery.isNotBlank(),
                        )
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 24.dp, vertical = 72.dp),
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
                                    imageVector = Icons.Outlined.TaskAlt,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(28.dp),
                                )
                            }
                            Text(
                                text = emptyTitle,
                                color = hw.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                textAlign = TextAlign.Center,
                            )
                            Text(
                                text = emptyHint,
                                color = hw.textSecondary,
                                fontSize = 13.sp,
                                textAlign = TextAlign.Center,
                            )
                            if (searchQuery.isNotBlank() || secondaryFilter != TodoSecondaryFilter.ALL) {
                                Spacer(Modifier.height(4.dp))
                                HandworkSecondaryButton(
                                    text = "重置筛选",
                                    compact = true,
                                    tintAccent = true,
                                    onClick = {
                                        searchQuery = ""
                                        secondaryFilter = TodoSecondaryFilter.ALL
                                    },
                                )
                            }
                        }
                    }
                } else {
                    items(
                        items = filteredTodos,
                        key = { it.id },
                    ) { todo ->
                        val linkedNotes = remember(todo.noteIDs, notesById) {
                            todo.noteIDs.mapNotNull { id -> notesById[id] }
                        }
                        CleanTodoItemRow(
                            todo = todo,
                            linkedNotes = linkedNotes,
                            nowMillis = nowMillis,
                            onToggleCompleted = { workspace.toggleTodoCompleted(todo) },
                            onOpenDetail = { editorMode = TodoEditorMode.EditExisting(todo) },
                            onJumpToNote = onJumpToNote,
                            onChangePriority = { targetPriority ->
                                workspace.saveDeskRecord(
                                    todo.copy(
                                        priority = targetPriority.code,
                                        updated = System.currentTimeMillis(),
                                    ),
                                )
                            },
                            onMoveUp = { workspace.adjustTodoOrder(todo, -1.0) },
                            onMoveDown = { workspace.adjustTodoOrder(todo, 1.0) },
                            onCreateAndJumpLinkedNote = {
                                val createdNote = workspace.createLinkedNoteForTodo(todo)
                                onJumpToNote(createdNote.id)
                            },
                            onDelete = { workspace.softDeleteDeskRecord(todo.id) },
                        )
                    }
                }
            }
        }

        // 4. 右下角标志性 56dp 完美正圆主题色悬浮 `+` 按钮（带同色系柔和弥散投影）
        Box(
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(end = 20.dp, bottom = 20.dp)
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
                .clickable(role = Role.Button) { showQuickAddSheet = true },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Outlined.Add,
                contentDescription = "快速新建待办",
                tint = hw.onAccent,
                modifier = Modifier.size(26.dp),
            )
        }
    }

    // 极速录入底部弹窗（Quick Add Sheet）
    if (showQuickAddSheet) {
        TodoQuickAddBottomSheet(
            defaultToToday = primarySegment == TodoPrimarySegment.TODAY,
            nowMillis = nowMillis,
            onDismiss = { showQuickAddSheet = false },
            onSaveQuickTodo = { title, priority, scheduledMillis ->
                val createdAt = System.currentTimeMillis()
                val newRecord = SyncDeskRecord(
                    id = UUID.randomUUID().toString().lowercase(),
                    kind = SyncDeskRecord.KIND_TODO,
                    title = title,
                    body = "",
                    created = createdAt,
                    updated = createdAt,
                    priority = priority.code,
                    scheduled = scheduledMillis,
                )
                workspace.saveDeskRecord(newRecord)
                if (primarySegment == TodoPrimarySegment.COMPLETED) {
                    primarySegment = TodoPrimarySegment.ACTIVE
                }
                showQuickAddSheet = false
            },
            onExpandToFullEditor = { draftTitle, priority, scheduledMillis ->
                showQuickAddSheet = false
                editorMode = TodoEditorMode.CreateNew(
                    initialTitle = draftTitle,
                    initialPriorityCode = priority.code,
                    initialScheduledMillis = scheduledMillis,
                )
            },
        )
    }

    // 完整原生级待办详情编辑底部抽屉
    val activeEditorMode = editorMode
    if (activeEditorMode != null) {
        TodoDetailEditorBottomSheet(
            mode = activeEditorMode,
            allNotes = allNotes,
            notesById = notesById,
            nowMillis = nowMillis,
            onDismiss = { editorMode = null },
            onSaveTodo = { updatedRecord ->
                workspace.saveDeskRecord(updatedRecord)
                editorMode = null
            },
            onDeleteTodo = { recordId ->
                workspace.softDeleteDeskRecord(recordId)
                editorMode = null
            },
            onMoveOrder = { record, delta ->
                workspace.adjustTodoOrder(record, delta)
            },
            onCreateLinkedNote = { snapshotBeforeCreate ->
                val createdNote = workspace.createLinkedNoteForTodo(snapshotBeforeCreate)
                val refreshedTodo = snapshotBeforeCreate.copy(
                    noteIDs = (snapshotBeforeCreate.noteIDs + createdNote.id).distinct(),
                    updated = System.currentTimeMillis(),
                )
                editorMode = TodoEditorMode.EditExisting(refreshedTodo)
                createdNote
            },
            onJumpToNoteFromSheet = { draftSnapshot, targetNoteId ->
                workspace.saveDeskRecord(draftSnapshot)
                editorMode = null
                onJumpToNote(targetNoteId)
            },
        )
    }
}

/**
 * 纯净白/深墨高呼吸感待办行：
 * - 严禁整行染底色；
 * - 左侧 22dp 精致圆环复选框仅用描边色与微淡圆心表达优先级，勾选带弹簧缩放与触感反馈；
 * - 单击整行直接打开原生详情抽屉，长按呼出轻量快捷菜单。
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun CleanTodoItemRow(
    todo: SyncDeskRecord,
    linkedNotes: List<SyncDeskRecord>,
    nowMillis: Long,
    onToggleCompleted: () -> Unit,
    onOpenDetail: () -> Unit,
    onJumpToNote: (String) -> Unit,
    onChangePriority: (TodoPriority) -> Unit,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
    onCreateAndJumpLinkedNote: () -> Unit,
    onDelete: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    val priority = remember(todo.priority) { TodoPriority.fromCode(todo.priority) }
    val pStyle = rememberPriorityStyle(priority)
    val isCompleted = todo.completed != null
    var showLongPressMenu by remember { mutableStateOf(false) }

    val cleanRemark = remember(todo.body) {
        MarkdownMediaParser.extractCleanSummary(todo.body, maxLength = 72)
    }

    val scheduledMillis = todo.scheduled
    val isOverdue = !isCompleted && scheduledMillis != null && scheduledMillis < nowMillis
    val isToday = !isCompleted && scheduledMillis != null && !isOverdue && isSameLocalDay(scheduledMillis, nowMillis)
    val scheduleText = remember(scheduledMillis, nowMillis) {
        scheduledMillis?.let { formatSmartRelativeSchedule(it, nowMillis) }
    }

    val visibleTags = remember(todo.tags) { todo.tags.take(2) }
    val hasMetaRow = scheduleText != null || linkedNotes.isNotEmpty() || visibleTags.isNotEmpty()

    // 勾选弹簧微缩放动画
    val checkScale by animateFloatAsState(
        targetValue = if (isCompleted) 1.06f else 1f,
        animationSpec = spring(
            dampingRatio = Spring.DampingRatioMediumBouncy,
            stiffness = Spring.StiffnessMedium,
        ),
        label = "待办勾选圆环弹簧缩放",
    )

    val ringStrokeColor = when {
        isCompleted -> hw.accent
        priority == TodoPriority.NONE -> hw.strokeStrong
        else -> pStyle.ringColor
    }
    val ringFillColor = when {
        isCompleted -> hw.accent
        priority == TodoPriority.NONE -> Color.Transparent
        else -> pStyle.ringColor.copy(alpha = if (hw.isDark) 0.16f else 0.10f)
    }

    val shape = RoundedCornerShape(20.dp)

    Box(modifier = Modifier.fillMaxWidth()) {
        Row(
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
                    onClick = onOpenDetail,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        showLongPressMenu = true
                    },
                )
                .padding(horizontal = 16.dp, vertical = 15.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(13.dp),
        ) {
            // 左侧 22dp 精致优先级圆环复选框
            Box(
                modifier = Modifier
                    .padding(top = 1.dp)
                    .size(22.dp)
                    .scale(checkScale)
                    .clip(CircleShape)
                    .background(ringFillColor)
                    .border(
                        width = if (isCompleted) 0.dp else 1.8.dp,
                        color = ringStrokeColor,
                        shape = CircleShape,
                    )
                    .clickable(role = Role.Checkbox) {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onToggleCompleted()
                    },
                contentAlignment = Alignment.Center,
            ) {
                if (isCompleted) {
                    Icon(
                        imageVector = Icons.Outlined.Check,
                        contentDescription = "已完成",
                        tint = hw.onAccent,
                        modifier = Modifier.size(14.dp),
                    )
                }
            }

            // 中间：16sp Medium 舒展标题 + 无框温润柔色微胶囊副信息
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Text(
                    text = todo.title,
                    color = if (isCompleted) hw.textTertiary else hw.textPrimary,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Medium,
                    lineHeight = 22.sp,
                    textDecoration = if (isCompleted) TextDecoration.LineThrough else TextDecoration.None,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )

                if (cleanRemark.isNotBlank()) {
                    Text(
                        text = cleanRemark,
                        color = hw.textSecondary,
                        fontSize = 13.sp,
                        lineHeight = 18.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                if (hasMetaRow) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                        verticalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        if (scheduleText != null) {
                            val timeColor = when {
                                isOverdue -> hw.dangerInk
                                isToday -> hw.warningInk
                                else -> hw.textSecondary
                            }
                            val timeBg = when {
                                isOverdue -> hw.dangerSoft
                                isToday -> hw.warningSoft
                                else -> hw.subtleSurface.copy(alpha = 0.72f)
                            }
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(timeBg)
                                    .padding(horizontal = 8.dp, vertical = 2.5.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.5.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.Schedule,
                                    contentDescription = null,
                                    tint = timeColor,
                                    modifier = Modifier.size(12.dp),
                                )
                                Text(
                                    text = if (isOverdue) "已逾期 · $scheduleText" else scheduleText,
                                    color = timeColor,
                                    fontSize = 11.5.sp,
                                    fontWeight = if (isOverdue || isToday) FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines = 1,
                                )
                            }
                        }

                        linkedNotes.take(2).forEach { note ->
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(hw.softAccent)
                                    .clickable(role = Role.Button) { onJumpToNote(note.id) }
                                    .padding(horizontal = 8.dp, vertical = 2.5.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.5.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.BookmarkBorder,
                                    contentDescription = null,
                                    tint = hw.inkAccent,
                                    modifier = Modifier.size(11.5.dp),
                                )
                                Text(
                                    text = note.title.ifBlank { "关联笔记" },
                                    color = hw.inkAccent,
                                    fontSize = 11.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }

                        visibleTags.forEach { tag ->
                            Text(
                                text = "#$tag",
                                color = hw.textTertiary,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                modifier = Modifier.padding(top = 2.dp),
                            )
                        }
                    }
                }
            }
        }

        // 长按呼出的轻量快捷菜单
        DropdownMenu(
            expanded = showLongPressMenu,
            onDismissRequest = { showLongPressMenu = false },
            modifier = Modifier.background(hw.surfaceElevated),
        ) {
            listOf(
                TodoPriority.HIGH to "设为 1档高优",
                TodoPriority.MEDIUM to "设为 2档中优",
                TodoPriority.LOW to "设为 3档低优",
                TodoPriority.NONE to "取消优先级",
            ).forEach { (target, label) ->
                val style = rememberPriorityStyle(target)
                DropdownMenuItem(
                    text = { Text(label, color = hw.textPrimary, fontSize = 13.5.sp) },
                    leadingIcon = {
                        Box(
                            modifier = Modifier
                                .size(9.dp)
                                .clip(CircleShape)
                                .background(if (target == TodoPriority.NONE) hw.textTertiary else style.ringColor),
                        )
                    },
                    onClick = {
                        showLongPressMenu = false
                        onChangePriority(target)
                    },
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
            DropdownMenuItem(
                text = { Text("上移排序", color = hw.textPrimary, fontSize = 13.5.sp) },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.KeyboardArrowUp,
                        contentDescription = null,
                        tint = hw.textSecondary,
                        modifier = Modifier.size(18.dp),
                    )
                },
                onClick = {
                    showLongPressMenu = false
                    onMoveUp()
                },
            )
            DropdownMenuItem(
                text = { Text("下移排序", color = hw.textPrimary, fontSize = 13.5.sp) },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.KeyboardArrowDown,
                        contentDescription = null,
                        tint = hw.textSecondary,
                        modifier = Modifier.size(18.dp),
                    )
                },
                onClick = {
                    showLongPressMenu = false
                    onMoveDown()
                },
            )
            DropdownMenuItem(
                text = { Text("新建并关联笔记", color = hw.inkAccent, fontSize = 13.5.sp) },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.BookmarkBorder,
                        contentDescription = null,
                        tint = hw.inkAccent,
                        modifier = Modifier.size(17.dp),
                    )
                },
                onClick = {
                    showLongPressMenu = false
                    onCreateAndJumpLinkedNote()
                },
            )
            HorizontalDivider(thickness = 0.5.dp, color = hw.stroke)
            DropdownMenuItem(
                text = { Text("删除待办", color = hw.dangerInk, fontSize = 13.5.sp) },
                leadingIcon = {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = null,
                        tint = hw.dangerInk,
                        modifier = Modifier.size(17.dp),
                    )
                },
                onClick = {
                    showLongPressMenu = false
                    onDelete()
                },
            )
        }
    }
}

/**
 * 极速录入底部弹窗（Quick Add Sheet）：
 * 自动聚焦弹出键盘，单行输入标题，下方一排紧凑快捷芯片（优先级循环、今天、明天、更多详情），回车即存并同步。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TodoQuickAddBottomSheet(
    defaultToToday: Boolean,
    nowMillis: Long,
    onDismiss: () -> Unit,
    onSaveQuickTodo: (title: String, priority: TodoPriority, scheduledMillis: Long?) -> Unit,
    onExpandToFullEditor: (title: String, priority: TodoPriority, scheduledMillis: Long?) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val focusRequester = remember { FocusRequester() }

    val presetToday = remember(nowMillis) { computeSmartTodayQuickScheduleMillis(nowMillis) }
    val presetTomorrow = remember(nowMillis) { computePresetTomorrowMorningMillis(nowMillis) }

    var title by remember { mutableStateOf("") }
    var priority by remember { mutableStateOf(TodoPriority.NONE) }
    var scheduledMillis by remember { mutableStateOf(if (defaultToToday) presetToday else null) }

    val pStyle = rememberPriorityStyle(priority)

    LaunchedEffect(Unit) {
        runCatching { focusRequester.requestFocus() }
    }

    fun submitIfValid() {
        val cleaned = title.trim()
        if (cleaned.isNotEmpty()) {
            onSaveQuickTodo(cleaned, priority, scheduledMillis)
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = hw.surface,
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
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 全圆角无框柔灰输入框 + 正圆主题色发送按钮
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .clip(CircleShape)
                        .background(hw.subtleSurface)
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                ) {
                    HandworkSoftInput(
                        value = title,
                        onValueChange = { title = it },
                        placeholder = "记下一件要做的事…",
                        singleLine = true,
                        borderless = true,
                        fontSize = 15.5.sp,
                        fontWeight = FontWeight.Medium,
                        focusRequester = focusRequester,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { submitIfValid() }),
                    )
                }

                val canSend = title.trim().isNotEmpty()
                Box(
                    modifier = Modifier
                        .size(44.dp)
                        .clip(CircleShape)
                        .background(if (canSend) hw.accent else hw.subtleSurface)
                        .clickable(enabled = canSend, role = Role.Button) { submitIfValid() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.Send,
                        contentDescription = "保存待办",
                        tint = if (canSend) hw.onAccent else hw.textTertiary,
                        modifier = Modifier.size(19.dp),
                    )
                }
            }

            // 下方一排紧凑快捷芯片（360dp 窄屏横向滑动零换行）
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val priorityLabel = when (priority) {
                    TodoPriority.HIGH -> "1档高优"
                    TodoPriority.MEDIUM -> "2档中优"
                    TodoPriority.LOW -> "3档低优"
                    TodoPriority.NONE -> "优先级"
                }
                HandworkFilterPill(
                    label = priorityLabel,
                    selected = priority != TodoPriority.NONE,
                    dotColor = if (priority == TodoPriority.NONE) hw.textTertiary else pStyle.ringColor,
                    selectedFill = pStyle.badgeFill,
                    selectedInk = pStyle.badgeInk,
                    onClick = { priority = cycleNextQuickPriority(priority) },
                )

                HandworkFilterPill(
                    label = "今天",
                    selected = scheduledMillis == presetToday,
                    icon = Icons.Outlined.Event,
                    onClick = {
                        scheduledMillis = if (scheduledMillis == presetToday) null else presetToday
                    },
                )

                HandworkFilterPill(
                    label = "明天",
                    selected = scheduledMillis == presetTomorrow,
                    icon = Icons.Outlined.Schedule,
                    onClick = {
                        scheduledMillis = if (scheduledMillis == presetTomorrow) null else presetTomorrow
                    },
                )

                HandworkFilterPill(
                    label = "更多详情",
                    selected = false,
                    icon = Icons.Outlined.Tune,
                    onClick = { onExpandToFullEditor(title.trim(), priority, scheduledMillis) },
                )
            }
        }
    }
}

/**
 * 全局极简统一版「待办详情」底部弹窗：
 * - 画布统一使用 `hw.canvas`（#F5F5F5 / #0E0F10），顶部留足状态栏安全区绝不贴顶；
 * - 极简顶栏（左取消 / 中标题 / 右主题色保存），内部采用 20dp 无边框纯白分组浮卡；
 * - 含完成勾选圆环+标题备注卡、单行 4 枚无边框优先级胶囊、单行计划提醒+快捷无框胶囊、无重复关联笔记卡及底部独立居中红字删除卡。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TodoDetailEditorBottomSheet(
    mode: TodoEditorMode,
    allNotes: List<SyncDeskRecord>,
    notesById: Map<String, SyncDeskRecord>,
    nowMillis: Long,
    onDismiss: () -> Unit,
    onSaveTodo: (SyncDeskRecord) -> Unit,
    onDeleteTodo: (String) -> Unit,
    onMoveOrder: (SyncDeskRecord, Double) -> Unit,
    onCreateLinkedNote: (SyncDeskRecord) -> SyncDeskRecord,
    onJumpToNoteFromSheet: (SyncDeskRecord, String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val haptics = LocalHapticFeedback.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val existingRecord = (mode as? TodoEditorMode.EditExisting)?.record
    val isCreateMode = existingRecord == null

    var draftTitle by remember(mode) {
        mutableStateOf(
            existingRecord?.title ?: (mode as? TodoEditorMode.CreateNew)?.initialTitle.orEmpty(),
        )
    }
    var draftBody by remember(mode) { mutableStateOf(existingRecord?.body.orEmpty()) }
    var draftCompletedMillis by remember(mode) { mutableStateOf(existingRecord?.completed) }
    var draftPriorityCode by remember(mode) {
        mutableIntStateOf(
            existingRecord?.priority
                ?: (mode as? TodoEditorMode.CreateNew)?.initialPriorityCode
                ?: TodoPriority.NONE.code,
        )
    }
    var draftScheduledMillis by remember(mode) {
        mutableStateOf(
            existingRecord?.scheduled
                ?: (mode as? TodoEditorMode.CreateNew)?.initialScheduledMillis,
        )
    }
    var draftNoteIds by remember(mode) { mutableStateOf(existingRecord?.noteIDs.orEmpty()) }
    var candidateNotesExpanded by remember(mode) { mutableStateOf(false) }
    var noteFilterQuery by remember(mode) { mutableStateOf("") }
    var newlyCreatedNote by remember(mode) { mutableStateOf<SyncDeskRecord?>(null) }

    var showDatePickerDialog by remember { mutableStateOf(false) }
    var showTimePickerDialog by remember { mutableStateOf(false) }

    val presetTodayEvening = remember(nowMillis) { computePresetTodayEveningMillis(nowMillis) }
    val presetTomorrowMorning = remember(nowMillis) { computePresetTomorrowMorningMillis(nowMillis) }
    val presetNextMondayMorning = remember(nowMillis) { computePresetNextMondayMorningMillis(nowMillis) }

    val draftPriority = remember(draftPriorityCode) { TodoPriority.fromCode(draftPriorityCode) }
    val pStyle = rememberPriorityStyle(draftPriority)
    val isCompleted = draftCompletedMillis != null

    fun buildCurrentSnapshot(): SyncDeskRecord {
        val now = System.currentTimeMillis()
        val base = existingRecord ?: SyncDeskRecord(
            id = UUID.randomUUID().toString().lowercase(),
            kind = SyncDeskRecord.KIND_TODO,
            title = "",
            body = "",
            created = now,
            updated = now,
        )
        return base.copy(
            title = draftTitle.trim().ifEmpty { "新待办事项" },
            body = draftBody,
            completed = draftCompletedMillis,
            priority = draftPriorityCode,
            scheduled = draftScheduledMillis,
            noteIDs = draftNoteIds.distinct(),
            updated = now,
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = hw.canvas,
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        dragHandle = null,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .navigationBarsPadding()
                .imePadding(),
        ) {
            // 顶部极轻拖动手柄
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 10.dp, bottom = 2.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .width(36.dp)
                        .height(4.dp)
                        .clip(CircleShape)
                        .background(hw.strokeStrong.copy(alpha = 0.72f)),
                )
            }

            // 极简顶栏：左「取消」、中「待办详情」、右主题色「保存」
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(52.dp)
                    .padding(horizontal = 12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .clip(CircleShape)
                        .clickable(role = Role.Button, onClick = onDismiss)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                ) {
                    Text(
                        text = "取消",
                        color = hw.textSecondary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }

                Text(
                    text = if (isCreateMode) "新建待办" else "待办详情",
                    color = hw.textPrimary,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.align(Alignment.Center),
                )

                val canSave = draftTitle.trim().isNotEmpty() || !isCreateMode
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .clip(CircleShape)
                        .background(if (canSave) hw.accent else hw.subtleSurface)
                        .clickable(enabled = canSave, role = Role.Button) {
                            onSaveTodo(buildCurrentSnapshot())
                        }
                        .padding(horizontal = 16.dp, vertical = 7.dp),
                ) {
                    Text(
                        text = if (isCreateMode) "创建" else "保存",
                        color = if (canSave) hw.onAccent else hw.textTertiary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }

            // 内容滚动区：全 20dp 无边框纯白分组浮卡
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // 卡 1：标题（含完成态圆环）与无框多行备注
                HandworkCard(
                    cornerRadius = 20.dp,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        val ringStroke = when {
                            isCompleted -> hw.accent
                            draftPriority == TodoPriority.NONE -> hw.strokeStrong
                            else -> pStyle.ringColor
                        }
                        val ringFill = when {
                            isCompleted -> hw.accent
                            draftPriority == TodoPriority.NONE -> Color.Transparent
                            else -> pStyle.ringColor.copy(alpha = if (hw.isDark) 0.16f else 0.10f)
                        }
                        Box(
                            modifier = Modifier
                                .padding(top = 3.dp)
                                .size(22.dp)
                                .clip(CircleShape)
                                .background(ringFill)
                                .border(if (isCompleted) 0.dp else 1.8.dp, ringStroke, CircleShape)
                                .clickable(role = Role.Checkbox) {
                                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    draftCompletedMillis = if (isCompleted) null else System.currentTimeMillis()
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            if (isCompleted) {
                                Icon(
                                    imageVector = Icons.Outlined.Check,
                                    contentDescription = "已完成",
                                    tint = hw.onAccent,
                                    modifier = Modifier.size(14.dp),
                                )
                            }
                        }

                        HandworkSoftInput(
                            value = draftTitle,
                            onValueChange = { draftTitle = it },
                            placeholder = "输入待办事项…",
                            singleLine = false,
                            borderless = true,
                            fontSize = 18.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.weight(1f),
                        )
                    }

                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = hw.stroke.copy(alpha = 0.72f),
                        modifier = Modifier.padding(vertical = 12.dp),
                    )

                    HandworkSoftInput(
                        value = draftBody,
                        onValueChange = { draftBody = it },
                        placeholder = "添加备注、步骤或 #标签…",
                        singleLine = false,
                        borderless = true,
                        minHeight = 84.dp,
                        fontSize = 14.5.sp,
                    )
                }

                // 卡 2：优先级（单行 4 枚等宽无边框圆润胶囊）
                HandworkCard(
                    cornerRadius = 20.dp,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                ) {
                    Text(
                        text = "优先级",
                        color = hw.textSecondary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                    Spacer(Modifier.height(10.dp))
                    TodoPrioritySingleRowSelector(
                        selectedCode = draftPriorityCode,
                        onSelectCode = { draftPriorityCode = it },
                    )
                }

                // 卡 3：计划提醒（点击时间行连续选择日期->时间 + 横向无框快捷胶囊）
                HandworkCard(
                    cornerRadius = 20.dp,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable(role = Role.Button) { showDatePickerDialog = true }
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            modifier = Modifier.weight(1f),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.Event,
                                contentDescription = null,
                                tint = if (draftScheduledMillis != null) hw.accent else hw.textSecondary,
                                modifier = Modifier.size(19.dp),
                            )
                            Text(
                                text = draftScheduledMillis?.let { formatFullSchedulePreview(it) }
                                    ?: "添加提醒时间",
                                color = if (draftScheduledMillis != null) hw.textPrimary else hw.textTertiary,
                                fontSize = 15.sp,
                                fontWeight = if (draftScheduledMillis != null) FontWeight.SemiBold else FontWeight.Normal,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (draftScheduledMillis != null) {
                            HandworkGhostIconButton(
                                icon = Icons.Outlined.Close,
                                contentDescription = "清除提醒时间",
                                size = 28.dp,
                                onClick = { draftScheduledMillis = null },
                            )
                        }
                    }

                    Spacer(Modifier.height(11.dp))

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        DetailSoftQuickPill(
                            label = "今天 18:00",
                            selected = draftScheduledMillis == presetTodayEvening,
                            onClick = { draftScheduledMillis = presetTodayEvening },
                        )
                        DetailSoftQuickPill(
                            label = "明天 9:30",
                            selected = draftScheduledMillis == presetTomorrowMorning,
                            onClick = { draftScheduledMillis = presetTomorrowMorning },
                        )
                        DetailSoftQuickPill(
                            label = "下周一",
                            selected = draftScheduledMillis == presetNextMondayMorning,
                            onClick = { draftScheduledMillis = presetNextMondayMorning },
                        )
                        DetailSoftQuickPill(
                            label = "自定义时间",
                            selected = false,
                            onClick = { showTimePickerDialog = true },
                        )
                    }
                }

                // 卡 4：关联笔记（已关联列表 + 严格去重的可展开已有笔记候选）
                val selectedNoteRecords = remember(draftNoteIds, notesById, newlyCreatedNote) {
                    draftNoteIds.mapNotNull { id ->
                        notesById[id] ?: newlyCreatedNote?.takeIf { it.id == id }
                    }
                }
                val unlinkedCandidateNotes = remember(allNotes, newlyCreatedNote, draftNoteIds) {
                    val extra = newlyCreatedNote
                    val base = if (extra != null && allNotes.none { it.id == extra.id }) {
                        listOf(extra) + allNotes
                    } else {
                        allNotes
                    }
                    base.filter { it.id !in draftNoteIds }
                }

                HandworkCard(
                    cornerRadius = 20.dp,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = "关联笔记",
                            color = hw.textSecondary,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        Text(
                            text = "新建笔记",
                            color = hw.accent,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable(role = Role.Button) {
                                    val currentSnapshot = buildCurrentSnapshot()
                                    val created = onCreateLinkedNote(currentSnapshot)
                                    draftTitle = currentSnapshot.title
                                    draftNoteIds = (draftNoteIds + created.id).distinct()
                                    newlyCreatedNote = created
                                }
                                .padding(horizontal = 6.dp, vertical = 3.dp),
                        )
                    }

                    if (selectedNoteRecords.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            selectedNoteRecords.forEach { note ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(hw.subtleSurface.copy(alpha = 0.65f))
                                        .clickable(role = Role.Button) {
                                            onJumpToNoteFromSheet(buildCurrentSnapshot(), note.id)
                                        }
                                        .padding(start = 12.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Icon(
                                        imageVector = Icons.Outlined.BookmarkBorder,
                                        contentDescription = null,
                                        tint = hw.accent,
                                        modifier = Modifier.size(16.dp),
                                    )
                                    Text(
                                        text = note.title.ifBlank { "未命名笔记" },
                                        color = hw.textPrimary,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    Text(
                                        text = "阅读",
                                        color = hw.inkAccent,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(hw.softAccent)
                                            .padding(horizontal = 9.dp, vertical = 3.dp),
                                    )
                                    HandworkGhostIconButton(
                                        icon = Icons.Outlined.Close,
                                        contentDescription = "取消关联",
                                        size = 28.dp,
                                        onClick = { draftNoteIds = draftNoteIds.filterNot { it == note.id } },
                                    )
                                }
                            }
                        }
                    }

                    if (unlinkedCandidateNotes.isNotEmpty()) {
                        if (selectedNoteRecords.isNotEmpty()) {
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = hw.stroke.copy(alpha = 0.68f),
                                modifier = Modifier.padding(top = 11.dp, bottom = 6.dp),
                            )
                        } else {
                            Spacer(Modifier.height(8.dp))
                        }

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable(role = Role.Button) {
                                    candidateNotesExpanded = !candidateNotesExpanded
                                }
                                .padding(vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = "关联已有笔记（${unlinkedCandidateNotes.size}）",
                                color = hw.textPrimary,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Icon(
                                imageVector = if (candidateNotesExpanded) {
                                    Icons.Outlined.ExpandLess
                                } else {
                                    Icons.Outlined.ExpandMore
                                },
                                contentDescription = if (candidateNotesExpanded) "收起" else "展开",
                                tint = hw.textTertiary,
                                modifier = Modifier.size(19.dp),
                            )
                        }

                        AnimatedVisibility(
                            visible = candidateNotesExpanded,
                            enter = fadeIn(tween(140)) + expandVertically(tween(160)),
                            exit = fadeOut(tween(120)) + shrinkVertically(tween(140)),
                        ) {
                            Column(
                                modifier = Modifier.padding(top = 8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                if (unlinkedCandidateNotes.size > 6) {
                                    HandworkSearchField(
                                        value = noteFilterQuery,
                                        onValueChange = { noteFilterQuery = it },
                                        placeholder = "搜索已有笔记…",
                                    )
                                }
                                val filteredCandidates = remember(unlinkedCandidateNotes, noteFilterQuery) {
                                    val q = noteFilterQuery.trim()
                                    if (q.isEmpty()) {
                                        unlinkedCandidateNotes
                                    } else {
                                        unlinkedCandidateNotes.filter {
                                            it.title.contains(q, ignoreCase = true) ||
                                                it.tags.any { tag -> tag.contains(q, ignoreCase = true) }
                                        }
                                    }
                                }
                                filteredCandidates.take(20).forEach { candidate ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(hw.subtleSurface.copy(alpha = 0.52f))
                                            .clickable(role = Role.Button) {
                                                draftNoteIds = (draftNoteIds + candidate.id).distinct()
                                            }
                                            .padding(horizontal = 12.dp, vertical = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                                    ) {
                                        Icon(
                                            imageVector = Icons.Outlined.Add,
                                            contentDescription = null,
                                            tint = hw.accent,
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Text(
                                            text = candidate.title.ifBlank { "未命名笔记" },
                                            color = hw.textPrimary,
                                            fontSize = 14.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                    }
                                }
                            }
                        }
                    } else if (selectedNoteRecords.isEmpty()) {
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = "点击右上角「新建笔记」即可为该待办创建专属记录",
                            color = hw.textTertiary,
                            fontSize = 12.5.sp,
                        )
                    }
                }

                // 排序微调与底部独立居中红字「删除待办」浮卡（仅编辑已有待办时展示）
                if (existingRecord != null) {
                    HandworkCard(
                        cornerRadius = 20.dp,
                        contentPadding = PaddingValues(0.dp),
                        onClick = { onDeleteTodo(existingRecord.id) },
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 15.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = "删除待办",
                                color = hw.dangerInk,
                                fontSize = 15.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(12.dp))
            }
        }
    }

    // 原生 Material3 日期选择器（选定后自动衔接精确时间选择器）
    if (showDatePickerDialog) {
        val initialUtcMillis = remember(draftScheduledMillis) {
            localMillisToUtcDatePickerMillis(draftScheduledMillis ?: System.currentTimeMillis())
        }
        val datePickerState = rememberDatePickerState(
            initialSelectedDateMillis = initialUtcMillis,
        )

        DatePickerDialog(
            onDismissRequest = { showDatePickerDialog = false },
            tonalElevation = 0.dp,
            colors = DatePickerDefaults.colors(containerColor = hw.surface),
            confirmButton = {
                Row(
                    modifier = Modifier.padding(end = 12.dp, bottom = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkSecondaryButton(
                        text = "取消",
                        compact = true,
                        onClick = { showDatePickerDialog = false },
                    )
                    HandworkPrimaryButton(
                        text = "确定并选时间",
                        compact = true,
                        enabled = datePickerState.selectedDateMillis != null,
                        onClick = {
                            val pickedUtc = datePickerState.selectedDateMillis ?: return@HandworkPrimaryButton
                            draftScheduledMillis = applyPickedUtcDateToLocalMillis(
                                pickedUtcDateMillis = pickedUtc,
                                existingScheduledMillis = draftScheduledMillis,
                            )
                            showDatePickerDialog = false
                            showTimePickerDialog = true
                        },
                    )
                }
            },
            dismissButton = null,
        ) {
            DatePicker(
                state = datePickerState,
                colors = DatePickerDefaults.colors(
                    containerColor = hw.surface,
                    selectedDayContainerColor = hw.accent,
                    selectedDayContentColor = hw.onAccent,
                    todayContentColor = hw.inkAccent,
                    todayDateBorderColor = hw.accent,
                ),
            )
        }
    }

    // 原生 Material3 精确时间选择器弹窗
    if (showTimePickerDialog) {
        val zone = ZoneId.systemDefault()
        val seedDateTime = remember(draftScheduledMillis) {
            val baseMillis = draftScheduledMillis ?: computeSmartTodayQuickScheduleMillis(System.currentTimeMillis())
            Instant.ofEpochMilli(baseMillis).atZone(zone).toLocalDateTime()
        }
        val timePickerState = rememberTimePickerState(
            initialHour = seedDateTime.hour,
            initialMinute = seedDateTime.minute,
            is24Hour = true,
        )
        val dateLabel = remember(seedDateTime) {
            seedDateTime.toLocalDate().format(DateTimeFormatter.ofPattern("yyyy年M月d日", Locale.CHINA))
        }

        Dialog(
            onDismissRequest = { showTimePickerDialog = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            HandworkCard(
                elevated = true,
                cornerRadius = 24.dp,
                contentPadding = PaddingValues(horizontal = 20.dp, vertical = 18.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 22.dp),
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.Start,
                    ) {
                        Text(
                            text = "选择精确时间",
                            color = hw.textPrimary,
                            fontSize = 16.5.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = "所属日期：$dateLabel",
                            color = hw.inkAccent,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }

                    TimePicker(
                        state = timePickerState,
                        colors = TimePickerDefaults.colors(
                            clockDialColor = hw.subtleSurface,
                            selectorColor = hw.accent,
                            containerColor = hw.surface,
                            periodSelectorBorderColor = hw.stroke,
                            timeSelectorSelectedContainerColor = hw.softAccent,
                            timeSelectorUnselectedContainerColor = hw.subtleSurface,
                            timeSelectorSelectedContentColor = hw.inkAccent,
                            timeSelectorUnselectedContentColor = hw.textPrimary,
                        ),
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        HandworkSecondaryButton(
                            text = "取消",
                            onClick = { showTimePickerDialog = false },
                        )
                        Spacer(Modifier.width(10.dp))
                        HandworkPrimaryButton(
                            text = "确认时间",
                            icon = Icons.Outlined.Check,
                            onClick = {
                                val chosenTime = LocalTime.of(timePickerState.hour, timePickerState.minute)
                                draftScheduledMillis = seedDateTime.toLocalDate()
                                    .atTime(chosenTime)
                                    .atZone(zone)
                                    .toInstant()
                                    .toEpochMilli()
                                showTimePickerDialog = false
                            },
                        )
                    }
                }
            }
        }
    }
}

/**
 * 详情卡片内单行 4 枚等宽无边框优先级胶囊（高 / 中 / 低 / 无）。
 */
@Composable
private fun TodoPrioritySingleRowSelector(
    selectedCode: Int,
    onSelectCode: (Int) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val options = remember {
        listOf(
            TodoPriority.HIGH to "高",
            TodoPriority.MEDIUM to "中",
            TodoPriority.LOW to "低",
            TodoPriority.NONE to "无",
        )
    }

    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEach { (priority, label) ->
            val selected = selectedCode == priority.code
            val style = rememberPriorityStyle(priority)
            val bg by animateColorAsState(
                targetValue = when {
                    selected && priority == TodoPriority.NONE -> hw.softAccent
                    selected -> style.badgeFill
                    else -> hw.subtleSurface
                },
                animationSpec = tween(150),
                label = "优先级胶囊底色",
            )
            val ink by animateColorAsState(
                targetValue = when {
                    selected && priority == TodoPriority.NONE -> hw.inkAccent
                    selected -> style.badgeInk
                    else -> hw.textSecondary
                },
                animationSpec = tween(150),
                label = "优先级胶囊字色",
            )
            val dotColor = if (priority == TodoPriority.NONE) hw.textTertiary else style.ringColor

            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(38.dp)
                    .clip(CircleShape)
                    .background(bg)
                    .clickable(role = Role.RadioButton) { onSelectCode(priority.code) },
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    text = label,
                    color = ink,
                    fontSize = 13.5.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * 详情卡片内的无边框轻盈快捷时间胶囊。
 */
@Composable
private fun DetailSoftQuickPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) hw.softAccent else hw.subtleSurface)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = if (selected) hw.inkAccent else hw.textSecondary,
            fontSize = 12.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
            softWrap = false,
        )
    }
}

// ==================== 辅助函数：优先级循环与智能日期时间 ====================

private fun cycleNextQuickPriority(current: TodoPriority): TodoPriority = when (current) {
    TodoPriority.NONE -> TodoPriority.HIGH
    TodoPriority.HIGH -> TodoPriority.MEDIUM
    TodoPriority.MEDIUM -> TodoPriority.LOW
    TodoPriority.LOW -> TodoPriority.NONE
}

private fun resolveEmptyStateCopy(
    primarySegment: TodoPrimarySegment,
    secondaryFilter: TodoSecondaryFilter,
    hasSearchQuery: Boolean,
): Pair<String, String> {
    if (hasSearchQuery) {
        return "没有匹配的待办" to "试试换个关键词，或重置筛选查看全部。"
    }
    if (secondaryFilter == TodoSecondaryFilter.OVERDUE) {
        return "当前没有逾期事项" to "所有计划都井然有序。"
    }
    if (secondaryFilter != TodoSecondaryFilter.ALL) {
        return "该筛选下暂无待办" to "可清除筛选，或点右下角 + 新建一条。"
    }
    return when (primarySegment) {
        TodoPrimarySegment.ACTIVE -> "此刻没有待办" to "点击右下角 + 快速记下一件事，同局域网自动同步电脑。"
        TodoPrimarySegment.TODAY -> "今日待办已清零" to "享受轻松专注的一天。"
        TodoPrimarySegment.COMPLETED -> "还没有已完成的记录" to "勾选任务左侧圆环即可标记完成。"
    }
}

private fun computeEndOfTodayMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    return today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() - 1L
}

private fun isSameLocalDay(firstMillis: Long, secondMillis: Long): Boolean {
    val zone = ZoneId.systemDefault()
    val firstDate = Instant.ofEpochMilli(firstMillis).atZone(zone).toLocalDate()
    val secondDate = Instant.ofEpochMilli(secondMillis).atZone(zone).toLocalDate()
    return firstDate == secondDate
}

private fun formatSmartRelativeSchedule(scheduledMillis: Long, nowMillis: Long): String {
    val zone = ZoneId.systemDefault()
    val targetZoned = Instant.ofEpochMilli(scheduledMillis).atZone(zone)
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    val targetDate = targetZoned.toLocalDate()
    val timePart = targetZoned.toLocalTime().format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))

    val dayPrefix = when (targetDate) {
        today -> "今天"
        today.plusDays(1) -> "明天"
        today.minusDays(1) -> "昨天"
        today.plusDays(2) -> "后天"
        else -> {
            if (targetDate.year == today.year) {
                "${targetDate.monthValue}月${targetDate.dayOfMonth}日"
            } else {
                "${targetDate.year}年${targetDate.monthValue}月${targetDate.dayOfMonth}日"
            }
        }
    }
    return "$dayPrefix $timePart"
}

private fun formatFullSchedulePreview(scheduledMillis: Long): String {
    val zone = ZoneId.systemDefault()
    val dt = Instant.ofEpochMilli(scheduledMillis).atZone(zone)
    val weekName = when (dt.dayOfWeek) {
        DayOfWeek.MONDAY -> "周一"
        DayOfWeek.TUESDAY -> "周二"
        DayOfWeek.WEDNESDAY -> "周三"
        DayOfWeek.THURSDAY -> "周四"
        DayOfWeek.FRIDAY -> "周五"
        DayOfWeek.SATURDAY -> "周六"
        DayOfWeek.SUNDAY -> "周日"
    }
    val dateStr = dt.format(DateTimeFormatter.ofPattern("yyyy年M月d日", Locale.CHINA))
    val clockStr = dt.format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))
    return "$dateStr $weekName $clockStr"
}

private fun computeSmartTodayQuickScheduleMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val nowDt = Instant.ofEpochMilli(nowMillis).atZone(zone)
    val today = nowDt.toLocalDate()
    val targetTime = when {
        nowDt.hour < 18 -> LocalTime.of(18, 0)
        nowDt.hour < 23 -> LocalTime.of(nowDt.hour + 1, 0)
        else -> LocalTime.of(23, 50)
    }
    return today.atTime(targetTime).atZone(zone).toInstant().toEpochMilli()
}

private fun computePresetTodayEveningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    return today.atTime(18, 0).atZone(zone).toInstant().toEpochMilli()
}

private fun computePresetTomorrowMorningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val tomorrow = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate().plusDays(1)
    return tomorrow.atTime(9, 30).atZone(zone).toInstant().toEpochMilli()
}

private fun computePresetNextMondayMorningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val nextMonday = Instant.ofEpochMilli(nowMillis)
        .atZone(zone)
        .toLocalDate()
        .with(TemporalAdjusters.next(DayOfWeek.MONDAY))
    return nextMonday.atTime(9, 30).atZone(zone).toInstant().toEpochMilli()
}

private fun localMillisToUtcDatePickerMillis(localMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val localDate = Instant.ofEpochMilli(localMillis).atZone(zone).toLocalDate()
    return localDate.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
}

private fun applyPickedUtcDateToLocalMillis(
    pickedUtcDateMillis: Long,
    existingScheduledMillis: Long?,
): Long {
    val zone = ZoneId.systemDefault()
    val pickedDate = Instant.ofEpochMilli(pickedUtcDateMillis).atZone(ZoneOffset.UTC).toLocalDate()
    val preservedTime = if (existingScheduledMillis != null) {
        Instant.ofEpochMilli(existingScheduledMillis)
            .atZone(zone)
            .toLocalTime()
            .withSecond(0)
            .withNano(0)
    } else {
        LocalTime.of(9, 30)
    }
    return pickedDate.atTime(preservedTime).atZone(zone).toInstant().toEpochMilli()
}
