package com.tiwei.puar.ui.organizer

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccessTime
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalFocusManager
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
import com.tiwei.puar.ui.components.HandworkDestructiveButton
import com.tiwei.puar.ui.components.HandworkEmptyState
import com.tiwei.puar.ui.components.HandworkFilterPill
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSearchField
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSegmentOption
import com.tiwei.puar.ui.components.HandworkSegmentedControl
import com.tiwei.puar.ui.components.HandworkSoftInput
import com.tiwei.puar.ui.theme.HandworkExtendedColors
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.priorityVisualStyleFor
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
import kotlin.math.roundToInt

/**
 * 第一层主视图分段枚举。
 */
private enum class TodoPrimarySegment {
    ACTIVE,
    TODAY,
    COMPLETED,
}

/**
 * 第二层精细筛选枚举。
 */
private enum class TodoSecondaryFilter {
    ALL,
    PRIORITY_HIGH,
    PRIORITY_MEDIUM,
    PRIORITY_LOW,
    OVERDUE,
}

/**
 * 待办详情抽屉打开模式（区分全新创建与已有待办编辑）。
 */
@Immutable
private sealed interface TodoEditorMode {
    data class CreateNew(
        val initialPriorityCode: Int = TodoPriority.NONE.code,
        val initialScheduledMillis: Long? = null,
    ) : TodoEditorMode

    data class EditExisting(
        val record: SyncDeskRecord,
    ) : TodoEditorMode
}

/**
 * 今日聚焦仪表盘统计聚合快照。
 */
@Immutable
private data class TodoDashboardMetrics(
    val totalCount: Int,
    val completedCount: Int,
    val activeCount: Int,
    val todayOrOverdueCount: Int,
    val overdueCount: Int,
    val highPriorityActiveCount: Int,
    val completionRatio: Float,
)

/**
 * 待办任务旗舰工作台页面。
 * 融合今日聚焦环形进度仪表盘、一键速记栏、双层精准过滤器、高颜值待办卡片与原生级详情编辑抽屉。
 */
@Composable
fun TodoTabScreen(
    workspace: PuarWorkspaceContainer,
    onJumpToNote: (String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val coroutineScope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current

    val allRecords by workspace.activeDeskRecords.collectAsState()
    val isSyncingNotes by workspace.isSyncingNotes.collectAsState()
    val lastSyncSummary by workspace.lastSyncSummary.collectAsState()

    // 每三十秒自动刷新基准时间戳，确保跨分钟逾期提醒与相对日期实时生效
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

    // 顶部速记栏输入状态与循环优先级档位
    var quickInputTitle by remember { mutableStateOf("") }
    var quickPriority by remember { mutableStateOf(TodoPriority.NONE) }

    // 底部详情编辑抽屉目标状态
    var editorMode by remember { mutableStateOf<TodoEditorMode?>(null) }

    val endOfTodayMillis = remember(nowMillis) { computeEndOfTodayMillis(nowMillis) }

    // 分离全部活跃待办与全部活跃笔记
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
    val notesById = remember(allNotes) {
        allNotes.associateBy { it.id }
    }

    // 三大一级分段基础集合
    val activeTodos = remember(allTodos) {
        allTodos.filter { it.completed == null }.sortedWith(SyncDeskRecord.todoComparator)
    }
    val todayFocusTodos = remember(activeTodos, endOfTodayMillis) {
        activeTodos.filter { todo ->
            todo.scheduled != null && todo.scheduled <= endOfTodayMillis
        }
    }
    val completedTodos = remember(allTodos) {
        allTodos
            .filter { it.completed != null }
            .sortedWith(compareByDescending<SyncDeskRecord> { it.completed ?: it.updated })
    }
    val overdueActiveCount = remember(activeTodos, nowMillis) {
        activeTodos.count { it.scheduled != null && it.scheduled < nowMillis }
    }

    // 顶部仪表卡统计指标计算
    val metrics = remember(allTodos, activeTodos, todayFocusTodos, completedTodos, overdueActiveCount) {
        val total = allTodos.size
        val done = completedTodos.size
        val ratio = if (total == 0) 0f else (done.toFloat() / total.toFloat()).coerceIn(0f, 1f)
        TodoDashboardMetrics(
            totalCount = total,
            completedCount = done,
            activeCount = activeTodos.size,
            todayOrOverdueCount = todayFocusTodos.size,
            overdueCount = overdueActiveCount,
            highPriorityActiveCount = activeTodos.count { it.priority == TodoPriority.HIGH.code },
            completionRatio = ratio,
        )
    }

    // 当前一级分段对应的候选列表
    val primaryBaseList = when (primarySegment) {
        TodoPrimarySegment.ACTIVE -> activeTodos
        TodoPrimarySegment.TODAY -> todayFocusTodos
        TodoPrimarySegment.COMPLETED -> completedTodos
    }

    // 叠加二级胶囊过滤与搜索词过滤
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

    // 一键速记提交逻辑
    val submitQuickTodo: () -> Unit = {
        val trimmed = quickInputTitle.trim()
        if (trimmed.isNotEmpty()) {
            val createdAt = System.currentTimeMillis()
            val defaultScheduled = if (primarySegment == TodoPrimarySegment.TODAY) {
                computeSmartTodayQuickScheduleMillis(createdAt)
            } else {
                null
            }
            val newRecord = SyncDeskRecord(
                id = UUID.randomUUID().toString().lowercase(),
                kind = SyncDeskRecord.KIND_TODO,
                title = trimmed,
                body = "",
                created = createdAt,
                updated = createdAt,
                priority = quickPriority.code,
                scheduled = defaultScheduled,
            )
            workspace.saveDeskRecord(newRecord)
            quickInputTitle = ""
            if (primarySegment == TodoPrimarySegment.COMPLETED) {
                primarySegment = TodoPrimarySegment.ACTIVE
            }
            if (secondaryFilter != TodoSecondaryFilter.ALL &&
                !(secondaryFilter == TodoSecondaryFilter.PRIORITY_HIGH && quickPriority == TodoPriority.HIGH) &&
                !(secondaryFilter == TodoSecondaryFilter.PRIORITY_MEDIUM && quickPriority == TodoPriority.MEDIUM) &&
                !(secondaryFilter == TodoSecondaryFilter.PRIORITY_LOW && quickPriority == TodoPriority.LOW)
            ) {
                secondaryFilter = TodoSecondaryFilter.ALL
            }
            focusManager.clearFocus()
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
        contentPadding = PaddingValues(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        // 顶部今日聚焦仪表卡 + 内置一键速记栏
        item(key = "todo_focus_dashboard") {
            TodoFocusDashboardCard(
                metrics = metrics,
                lastSyncSummary = lastSyncSummary,
                isSyncingNotes = isSyncingNotes,
                isSearchExpanded = showSearchBar,
                quickTitle = quickInputTitle,
                quickPriority = quickPriority,
                onQuickTitleChange = { quickInputTitle = it },
                onCycleQuickPriority = {
                    quickPriority = cycleNextQuickPriority(quickPriority)
                },
                onSubmitQuickTodo = submitQuickTodo,
                onToggleSearch = {
                    showSearchBar = !showSearchBar
                    if (!showSearchBar) {
                        searchQuery = ""
                    }
                },
                onOpenNewDetailSheet = {
                    val presetSchedule = if (primarySegment == TodoPrimarySegment.TODAY) {
                        computeSmartTodayQuickScheduleMillis(System.currentTimeMillis())
                    } else {
                        null
                    }
                    editorMode = TodoEditorMode.CreateNew(
                        initialPriorityCode = quickPriority.code,
                        initialScheduledMillis = presetSchedule,
                    )
                },
                onSyncNow = {
                    coroutineScope.launch {
                        workspace.syncNotesNow(silent = false)
                    }
                },
            )
        }

        // 可选折叠柔和搜索栏
        item(key = "todo_search_bar") {
            AnimatedVisibility(
                visible = showSearchBar,
                enter = fadeIn(tween(160)) + expandVertically(tween(180)),
                exit = fadeOut(tween(140)) + shrinkVertically(tween(160)),
            ) {
                HandworkSearchField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = "搜索待办标题、备注、标签或关联笔记…",
                )
            }
        }

        // 精准双层过滤区
        item(key = "todo_dual_filters") {
            TodoDualFilterBar(
                primarySegment = primarySegment,
                secondaryFilter = secondaryFilter,
                activeCount = activeTodos.size,
                todayFocusCount = todayFocusTodos.size,
                completedCount = completedTodos.size,
                overdueCount = overdueActiveCount,
                onSelectPrimary = { selected ->
                    primarySegment = selected
                    if (selected == TodoPrimarySegment.COMPLETED && secondaryFilter == TodoSecondaryFilter.OVERDUE) {
                        secondaryFilter = TodoSecondaryFilter.ALL
                    }
                },
                onSelectSecondary = { selected ->
                    secondaryFilter = if (secondaryFilter == selected && selected != TodoSecondaryFilter.ALL) {
                        TodoSecondaryFilter.ALL
                    } else {
                        selected
                    }
                },
            )
        }

        // 待办卡片流或温润空状态
        if (filteredTodos.isEmpty()) {
            item(key = "todo_empty_state") {
                val (emptyTitle, emptyDetail) = resolveEmptyStateCopy(
                    primarySegment = primarySegment,
                    secondaryFilter = secondaryFilter,
                    hasSearchQuery = searchQuery.isNotBlank(),
                )
                HandworkCard(
                    contentPadding = PaddingValues(vertical = 10.dp, horizontal = 12.dp),
                ) {
                    HandworkEmptyState(
                        icon = Icons.Outlined.TaskAlt,
                        title = emptyTitle,
                        detail = emptyDetail,
                        actionTitle = if (searchQuery.isNotBlank() || secondaryFilter != TodoSecondaryFilter.ALL) {
                            "重置筛选条件"
                        } else {
                            "新建待办"
                        },
                        onAction = {
                            if (searchQuery.isNotBlank() || secondaryFilter != TodoSecondaryFilter.ALL) {
                                searchQuery = ""
                                secondaryFilter = TodoSecondaryFilter.ALL
                            } else {
                                val presetSchedule = if (primarySegment == TodoPrimarySegment.TODAY) {
                                    computeSmartTodayQuickScheduleMillis(System.currentTimeMillis())
                                } else {
                                    null
                                }
                                editorMode = TodoEditorMode.CreateNew(
                                    initialPriorityCode = quickPriority.code,
                                    initialScheduledMillis = presetSchedule,
                                )
                            }
                        },
                    )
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
                TodoRecordCard(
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

    // 底部原生级待办详情编辑抽屉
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
 * 顶部今日聚焦仪表卡与内嵌一键速记栏。
 */
@Composable
private fun TodoFocusDashboardCard(
    metrics: TodoDashboardMetrics,
    lastSyncSummary: String,
    isSyncingNotes: Boolean,
    isSearchExpanded: Boolean,
    quickTitle: String,
    quickPriority: TodoPriority,
    onQuickTitleChange: (String) -> Unit,
    onCycleQuickPriority: () -> Unit,
    onSubmitQuickTodo: () -> Unit,
    onToggleSearch: () -> Unit,
    onOpenNewDetailSheet: () -> Unit,
    onSyncNow: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val todayHeaderLabel = remember { formatTodayChineseHeader() }

    HandworkCard(
        elevated = true,
        cornerRadius = 17.dp,
        contentPadding = PaddingValues(16.dp),
    ) {
        // 上半部：左侧环形完成度进度图 + 右侧三组实时聚焦指标与同步控制
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(15.dp),
        ) {
            TodoCompletionRingChart(
                ratio = metrics.completionRatio,
                completedCount = metrics.completedCount,
                totalCount = metrics.totalCount,
            )

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 标题栏与右上角紧凑双向同步按钮、搜索与新建触发器
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "今日聚焦",
                            color = hw.textPrimary,
                            fontSize = 15.5.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                        )
                        Text(
                            text = "$todayHeaderLabel · $lastSyncSummary",
                            color = hw.textTertiary,
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Search,
                            contentDescription = "搜索待办",
                            active = isSearchExpanded,
                            size = 30.dp,
                            onClick = onToggleSearch,
                        )
                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Add,
                            contentDescription = "新建详细待办",
                            size = 30.dp,
                            onClick = onOpenNewDetailSheet,
                        )
                        CompactSyncNotesButton(
                            isSyncing = isSyncingNotes,
                            onClick = onSyncNow,
                        )
                    }
                }

                // 三组实时统计指标：「进行中」「今日 / 已逾期」「高优聚焦」
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    DashboardMetricCell(
                        label = "进行中",
                        valueText = metrics.activeCount.toString(),
                        valueColor = hw.inkAccent,
                        containerColor = hw.softAccent.copy(alpha = if (hw.isDark) 0.45f else 0.65f),
                        modifier = Modifier.weight(1f),
                    )

                    val hasOverdue = metrics.overdueCount > 0
                    val todayValueText = if (hasOverdue) {
                        "${metrics.todayOrOverdueCount} · 逾${metrics.overdueCount}"
                    } else {
                        metrics.todayOrOverdueCount.toString()
                    }
                    DashboardMetricCell(
                        label = "今日 / 逾期",
                        valueText = todayValueText,
                        valueColor = if (hasOverdue) hw.dangerInk else hw.textPrimary,
                        containerColor = if (hasOverdue) hw.dangerSoft else hw.subtleSurface.copy(alpha = 0.72f),
                        modifier = Modifier.weight(1.18f),
                    )

                    val highStyle = rememberPriorityStyle(TodoPriority.HIGH)
                    val hasHigh = metrics.highPriorityActiveCount > 0
                    DashboardMetricCell(
                        label = "高优聚焦",
                        valueText = metrics.highPriorityActiveCount.toString(),
                        valueColor = if (hasHigh) highStyle.badgeInk else hw.textPrimary,
                        containerColor = if (hasHigh) highStyle.badgeFill else hw.subtleSurface.copy(alpha = 0.72f),
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }

        Spacer(Modifier.height(13.dp))
        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)
        Spacer(Modifier.height(12.dp))

        // 下半部：内置一键速记栏
        TodoQuickAddBar(
            title = quickTitle,
            priority = quickPriority,
            onTitleChange = onQuickTitleChange,
            onCyclePriority = onCycleQuickPriority,
            onSubmit = onSubmitQuickTodo,
        )
    }
}

/**
 * 圆润高质感待办完成度环形进度图。
 */
@Composable
private fun TodoCompletionRingChart(
    ratio: Float,
    completedCount: Int,
    totalCount: Int,
) {
    val hw = LocalHandworkColors.current
    val animatedProgress by animateFloatAsState(
        targetValue = ratio.coerceIn(0f, 1f),
        animationSpec = tween(durationMillis = 520, easing = FastOutSlowInEasing),
        label = "完成度环形进度动画",
    )
    val percentageNumber = (animatedProgress * 100f).roundToInt()
    val ringArcColor = if (totalCount > 0 && completedCount == totalCount) {
        hw.onlineGreen
    } else {
        hw.accent
    }

    Box(
        modifier = Modifier.size(78.dp),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val strokePx = 7.2.dp.toPx()
            val inset = strokePx / 2f + 2.dp.toPx()
            val diameter = (size.minDimension - inset * 2f).coerceAtLeast(1f)
            val arcTopLeft = Offset(
                x = (size.width - diameter) / 2f,
                y = (size.height - diameter) / 2f,
            )
            val arcSize = Size(diameter, diameter)

            // 绘制柔和底环
            drawArc(
                color = hw.subtleSurface,
                startAngle = 0f,
                sweepAngle = 360f,
                useCenter = false,
                topLeft = arcTopLeft,
                size = arcSize,
                style = Stroke(width = strokePx, cap = StrokeCap.Round),
            )
            drawArc(
                color = hw.stroke.copy(alpha = 0.55f),
                startAngle = 0f,
                sweepAngle = 360f,
                useCenter = false,
                topLeft = arcTopLeft,
                size = arcSize,
                style = Stroke(width = 0.8.dp.toPx()),
            )

            // 绘制圆头主题色进度弧
            if (animatedProgress > 0.004f) {
                drawArc(
                    color = ringArcColor,
                    startAngle = -90f,
                    sweepAngle = 360f * animatedProgress,
                    useCenter = false,
                    topLeft = arcTopLeft,
                    size = arcSize,
                    style = Stroke(width = strokePx, cap = StrokeCap.Round),
                )
            }
        }

        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = "$percentageNumber%",
                color = hw.textPrimary,
                fontSize = 15.5.sp,
                fontWeight = FontWeight.Bold,
                lineHeight = 17.sp,
            )
            Text(
                text = if (totalCount == 0) "就绪" else "$completedCount/$totalCount",
                color = hw.textTertiary,
                fontSize = 10.sp,
                fontWeight = FontWeight.Medium,
                lineHeight = 12.sp,
            )
        }
    }
}

/**
 * 仪表卡右侧紧凑双向同步按钮（展示同步加载态）。
 */
@Composable
private fun CompactSyncNotesButton(
    isSyncing: Boolean,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val shape = CircleShape

    Row(
        modifier = Modifier
            .clip(shape)
            .background(if (isSyncing) hw.softAccent else hw.surface)
            .border(
                width = 0.8.dp,
                color = if (isSyncing) hw.accent.copy(alpha = 0.36f) else hw.stroke,
                shape = shape,
            )
            .clickable(enabled = !isSyncing, role = Role.Button, onClick = onClick)
            .padding(horizontal = 9.5.dp, vertical = 5.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (isSyncing) {
            CircularProgressIndicator(
                modifier = Modifier.size(12.dp),
                strokeWidth = 1.7.dp,
                color = hw.inkAccent,
            )
        } else {
            Icon(
                imageVector = Icons.Outlined.Sync,
                contentDescription = "双向同步待办与笔记",
                tint = hw.inkAccent,
                modifier = Modifier.size(13.5.dp),
            )
        }
        Text(
            text = if (isSyncing) "同步中" else "同步",
            color = hw.inkAccent,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/**
 * 仪表卡单组统计指标微卡片。
 */
@Composable
private fun DashboardMetricCell(
    label: String,
    valueText: String,
    valueColor: Color,
    containerColor: Color,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val shape = RoundedCornerShape(10.dp)

    Column(
        modifier = modifier
            .clip(shape)
            .background(containerColor)
            .padding(horizontal = 8.dp, vertical = 6.5.dp),
        horizontalAlignment = Alignment.Start,
        verticalArrangement = Arrangement.spacedBy(1.5.dp),
    ) {
        Text(
            text = valueText,
            color = valueColor,
            fontSize = 13.5.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = label,
            color = hw.textSecondary,
            fontSize = 10.5.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * 一秒速记栏：左侧循环切换优先级胶囊按钮 + 中间无框柔和输入 + 右侧圆润添加按钮。
 */
@Composable
private fun TodoQuickAddBar(
    title: String,
    priority: TodoPriority,
    onTitleChange: (String) -> Unit,
    onCyclePriority: () -> Unit,
    onSubmit: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val pStyle = rememberPriorityStyle(priority)
    val canSubmit = title.trim().isNotEmpty()
    val containerShape = RoundedCornerShape(13.dp)

    val pillFill by animateColorAsState(
        targetValue = pStyle.badgeFill,
        animationSpec = tween(160),
        label = "速记优先级底色过渡",
    )
    val pillInk by animateColorAsState(
        targetValue = pStyle.badgeInk,
        animationSpec = tween(160),
        label = "速记优先级文字色过渡",
    )
    val dotColor by animateColorAsState(
        targetValue = if (priority == TodoPriority.NONE) hw.textTertiary else pStyle.ringColor,
        animationSpec = tween(160),
        label = "速记优先级圆点过渡",
    )

    val priorityMicroLabel = when (priority) {
        TodoPriority.HIGH -> "1档"
        TodoPriority.MEDIUM -> "2档"
        TodoPriority.LOW -> "3档"
        TodoPriority.NONE -> "普通"
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(hw.canvas)
            .border(0.8.dp, hw.stroke, containerShape)
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // 左侧：可点击循环切换预设优先级的圆润色点胶囊按钮
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(pillFill)
                .border(0.8.dp, pStyle.borderColor, CircleShape)
                .clickable(role = Role.Button, onClick = onCyclePriority)
                .padding(horizontal = 9.dp, vertical = 5.5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Text(
                text = priorityMicroLabel,
                color = pillInk,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }

        // 中间：无框柔和输入框
        HandworkSoftInput(
            value = title,
            onValueChange = onTitleChange,
            placeholder = "快速记下一件待办…",
            singleLine = true,
            borderless = true,
            minHeight = 0.dp,
            fontSize = 13.5.sp,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(
                onDone = {
                    if (canSubmit) onSubmit()
                },
            ),
            modifier = Modifier.weight(1f),
        )

        // 右侧：圆润「添加」按钮
        val addBg by animateColorAsState(
            targetValue = if (canSubmit) hw.accent else hw.subtleSurface,
            animationSpec = tween(160),
            label = "速记添加按钮底色",
        )
        val addInk by animateColorAsState(
            targetValue = if (canSubmit) hw.onAccent else hw.textTertiary,
            animationSpec = tween(160),
            label = "速记添加按钮文字色",
        )

        Box(
            modifier = Modifier
                .clip(CircleShape)
                .background(addBg)
                .clickable(enabled = canSubmit, role = Role.Button, onClick = onSubmit)
                .padding(horizontal = 13.dp, vertical = 6.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = "添加",
                color = addInk,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }
    }
}

/**
 * 精准双层过滤组件：第一层分段控制器 + 第二层横向滚动无勾号筛选胶囊。
 */
@Composable
private fun TodoDualFilterBar(
    primarySegment: TodoPrimarySegment,
    secondaryFilter: TodoSecondaryFilter,
    activeCount: Int,
    todayFocusCount: Int,
    completedCount: Int,
    overdueCount: Int,
    onSelectPrimary: (TodoPrimarySegment) -> Unit,
    onSelectSecondary: (TodoSecondaryFilter) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val highStyle = rememberPriorityStyle(TodoPriority.HIGH)
    val mediumStyle = rememberPriorityStyle(TodoPriority.MEDIUM)
    val lowStyle = rememberPriorityStyle(TodoPriority.LOW)

    val segmentOptions = remember(activeCount, todayFocusCount, completedCount) {
        listOf(
            HandworkSegmentOption(
                value = TodoPrimarySegment.ACTIVE,
                title = "待办",
                count = activeCount,
            ),
            HandworkSegmentOption(
                value = TodoPrimarySegment.TODAY,
                title = "今日",
                count = todayFocusCount,
            ),
            HandworkSegmentOption(
                value = TodoPrimarySegment.COMPLETED,
                title = "已完成",
                count = completedCount,
            ),
        )
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        HandworkSegmentedControl(
            options = segmentOptions,
            selectedValue = primarySegment,
            onSelect = onSelectPrimary,
        )

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HandworkFilterPill(
                label = "全部",
                selected = secondaryFilter == TodoSecondaryFilter.ALL,
                onClick = { onSelectSecondary(TodoSecondaryFilter.ALL) },
            )
            HandworkFilterPill(
                label = "1档 · 高优",
                selected = secondaryFilter == TodoSecondaryFilter.PRIORITY_HIGH,
                dotColor = highStyle.ringColor,
                selectedFill = highStyle.badgeFill,
                selectedInk = highStyle.badgeInk,
                onClick = { onSelectSecondary(TodoSecondaryFilter.PRIORITY_HIGH) },
            )
            HandworkFilterPill(
                label = "2档 · 中优",
                selected = secondaryFilter == TodoSecondaryFilter.PRIORITY_MEDIUM,
                dotColor = mediumStyle.ringColor,
                selectedFill = mediumStyle.badgeFill,
                selectedInk = mediumStyle.badgeInk,
                onClick = { onSelectSecondary(TodoSecondaryFilter.PRIORITY_MEDIUM) },
            )
            HandworkFilterPill(
                label = "3档 · 低优",
                selected = secondaryFilter == TodoSecondaryFilter.PRIORITY_LOW,
                dotColor = lowStyle.ringColor,
                selectedFill = lowStyle.badgeFill,
                selectedInk = lowStyle.badgeInk,
                onClick = { onSelectSecondary(TodoSecondaryFilter.PRIORITY_LOW) },
            )
            HandworkFilterPill(
                label = "已逾期",
                selected = secondaryFilter == TodoSecondaryFilter.OVERDUE,
                dotColor = hw.danger,
                count = overdueCount,
                selectedFill = hw.dangerSoft,
                selectedInk = hw.dangerInk,
                onClick = { onSelectSecondary(TodoSecondaryFilter.OVERDUE) },
            )
        }
    }
}

/**
 * 高颜值待办卡片组件：
 * 左侧大尺寸优先级弹性勾选圆环 + 中间标题/纯净摘要/智能相对日期与关联笔记松绿胶囊 + 右侧优雅更多菜单。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TodoRecordCard(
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
    val isCompleted = todo.completed != null
    val priority = TodoPriority.fromCode(todo.priority)
    val pStyle = rememberPriorityStyle(priority)
    var menuExpanded by remember { mutableStateOf(false) }

    val cleanSummary = remember(todo.body) {
        if (todo.body.isBlank()) "" else MarkdownMediaParser.extractCleanSummary(todo.body, 80)
    }

    val cardBg = if (isCompleted) hw.surface else pStyle.rowTint
    val cardBorder = if (isCompleted) hw.stroke else pStyle.borderColor

    HandworkCard(
        containerColor = cardBg,
        borderColor = cardBorder,
        cornerRadius = 15.dp,
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 13.dp),
        onClick = onOpenDetail,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
        ) {
            // 左侧：大尺寸优先级色彩描边圆润弹性勾选圆环
            TodoCheckCircleButton(
                completed = isCompleted,
                priority = priority,
                ringColor = pStyle.ringColor,
                subtleFill = pStyle.badgeFill,
                onClick = onToggleCompleted,
                modifier = Modifier.padding(top = 1.dp),
            )

            Spacer(Modifier.width(12.dp))

            // 中间：优先级徽章 + 标题 + 干净纯文本摘要 + 底部相对时间与关联笔记胶囊流
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (priority != TodoPriority.NONE) {
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(
                                    if (isCompleted) hw.subtleSurface else pStyle.badgeFill,
                                )
                                .padding(horizontal = 7.dp, vertical = 2.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = priority.shortLabel,
                                color = if (isCompleted) hw.textTertiary else pStyle.badgeInk,
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                            )
                        }
                    }

                    Text(
                        text = todo.title,
                        color = if (isCompleted) hw.textTertiary else hw.textPrimary,
                        fontSize = 14.5.sp,
                        fontWeight = if (isCompleted) FontWeight.Medium else FontWeight.SemiBold,
                        textDecoration = if (isCompleted) TextDecoration.LineThrough else TextDecoration.None,
                        lineHeight = 20.sp,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }

                if (cleanSummary.isNotEmpty()) {
                    Text(
                        text = cleanSummary,
                        color = if (isCompleted) hw.textTertiary.copy(alpha = 0.72f) else hw.textSecondary,
                        fontSize = 12.5.sp,
                        lineHeight = 18.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                val hasScheduled = todo.scheduled != null
                val hasLinkedNotes = linkedNotes.isNotEmpty()
                val hasTags = todo.tags.isNotEmpty()

                if (hasScheduled || hasLinkedNotes || hasTags) {
                    FlowRow(
                        modifier = Modifier.padding(top = 2.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        // 智能相对日期徽章（未完成且已逾期时以朱砂红高亮提示）
                        if (todo.scheduled != null) {
                            val isOverdue = !isCompleted && todo.scheduled < nowMillis
                            val relativeText = formatSmartRelativeSchedule(todo.scheduled, nowMillis)
                            val badgeText = if (isOverdue) "已逾期 · $relativeText" else relativeText
                            val badgeTone = when {
                                isOverdue -> HandworkTone.DANGER
                                !isCompleted && isSameLocalDay(todo.scheduled, nowMillis) -> HandworkTone.WARNING
                                else -> HandworkTone.NEUTRAL
                            }
                            HandworkBadge(
                                text = badgeText,
                                tone = badgeTone,
                                icon = Icons.Outlined.Schedule,
                            )
                        }

                        // 可点击直接跳转阅读的关联笔记松绿胶囊
                        linkedNotes.forEach { note ->
                            LinkedNoteJumpPill(
                                noteTitle = note.title,
                                onClick = { onJumpToNote(note.id) },
                            )
                        }

                        // 附带内联标签徽章（最多展示前两个保持卡片清爽）
                        todo.tags.take(2).forEach { tag ->
                            HandworkBadge(
                                text = "#$tag",
                                tone = HandworkTone.NEUTRAL,
                            )
                        }
                    }
                }
            }

            Spacer(Modifier.width(6.dp))

            // 右侧：克制优雅的更多操作下拉菜单
            Box {
                HandworkGhostIconButton(
                    icon = Icons.Outlined.MoreHoriz,
                    contentDescription = "待办更多快捷操作",
                    size = 30.dp,
                    onClick = { menuExpanded = true },
                )

                TodoQuickActionsMenu(
                    expanded = menuExpanded,
                    currentPriority = priority,
                    onDismiss = { menuExpanded = false },
                    onSelectPriority = { chosen ->
                        menuExpanded = false
                        onChangePriority(chosen)
                    },
                    onMoveUp = {
                        menuExpanded = false
                        onMoveUp()
                    },
                    onMoveDown = {
                        menuExpanded = false
                        onMoveDown()
                    },
                    onCreateLinkedNote = {
                        menuExpanded = false
                        onCreateAndJumpLinkedNote()
                    },
                    onEditDetail = {
                        menuExpanded = false
                        onOpenDetail()
                    },
                    onDelete = {
                        menuExpanded = false
                        onDelete()
                    },
                )
            }
        }
    }
}

/**
 * 大尺寸圆润弹性勾选圆环。
 */
@Composable
private fun TodoCheckCircleButton(
    completed: Boolean,
    priority: TodoPriority,
    ringColor: Color,
    subtleFill: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val fillAnim by animateColorAsState(
        targetValue = when {
            completed -> hw.accent
            priority != TodoPriority.NONE -> subtleFill.copy(alpha = if (hw.isDark) 0.5f else 0.72f)
            else -> hw.subtleSurface.copy(alpha = 0.42f)
        },
        animationSpec = tween(180),
        label = "待办勾选框填充色",
    )
    val borderAnim by animateColorAsState(
        targetValue = when {
            completed -> hw.accent
            priority != TodoPriority.NONE -> ringColor
            else -> hw.strokeStrong
        },
        animationSpec = tween(180),
        label = "待办勾选框描边色",
    )
    val scaleAnim by animateFloatAsState(
        targetValue = if (completed) 1.04f else 1f,
        animationSpec = spring(
            dampingRatio = Spring.DampingRatioMediumBouncy,
            stiffness = Spring.StiffnessMedium,
        ),
        label = "待办勾选弹性缩放",
    )

    Box(
        modifier = modifier
            .scale(scaleAnim)
            .size(24.dp)
            .clip(CircleShape)
            .background(fillAnim)
            .border(
                width = if (completed) 0.dp else 1.8.dp,
                color = if (completed) Color.Transparent else borderAnim,
                shape = CircleShape,
            )
            .clickable(role = Role.Checkbox, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (completed) {
            Icon(
                imageVector = Icons.Outlined.Check,
                contentDescription = "已完成",
                tint = hw.onAccent,
                modifier = Modifier.size(14.5.dp),
            )
        }
    }
}

/**
 * 可点击跳转至对应笔记页阅读的松绿胶囊。
 */
@Composable
private fun LinkedNoteJumpPill(
    noteTitle: String,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(hw.softAccent)
            .border(0.8.dp, hw.accent.copy(alpha = 0.30f), CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 8.5.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(
            imageVector = Icons.Outlined.BookmarkBorder,
            contentDescription = "跳转关联笔记",
            tint = hw.inkAccent,
            modifier = Modifier.size(11.5.dp),
        )
        Text(
            text = noteTitle.ifBlank { "关联笔记" },
            color = hw.inkAccent,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 172.dp),
        )
    }
}

/**
 * 待办卡片右侧快捷操作下拉菜单（背景色采用高定抬升表面色）。
 */
@Composable
private fun TodoQuickActionsMenu(
    expanded: Boolean,
    currentPriority: TodoPriority,
    onDismiss: () -> Unit,
    onSelectPriority: (TodoPriority) -> Unit,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
    onCreateLinkedNote: () -> Unit,
    onEditDetail: () -> Unit,
    onDelete: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val highStyle = priorityVisualStyleFor(TodoPriority.HIGH, hw)
    val mediumStyle = priorityVisualStyleFor(TodoPriority.MEDIUM, hw)
    val lowStyle = priorityVisualStyleFor(TodoPriority.LOW, hw)

    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        containerColor = hw.surfaceElevated,
        tonalElevation = 0.dp,
        shape = RoundedCornerShape(14.dp),
        border = BorderStroke(0.8.dp, hw.stroke),
    ) {
        PriorityMenuOptionItem(
            label = "设为 1档 · 高优",
            dotColor = highStyle.ringColor,
            selected = currentPriority == TodoPriority.HIGH,
            hw = hw,
            onClick = { onSelectPriority(TodoPriority.HIGH) },
        )
        PriorityMenuOptionItem(
            label = "设为 2档 · 中优",
            dotColor = mediumStyle.ringColor,
            selected = currentPriority == TodoPriority.MEDIUM,
            hw = hw,
            onClick = { onSelectPriority(TodoPriority.MEDIUM) },
        )
        PriorityMenuOptionItem(
            label = "设为 3档 · 低优",
            dotColor = lowStyle.ringColor,
            selected = currentPriority == TodoPriority.LOW,
            hw = hw,
            onClick = { onSelectPriority(TodoPriority.LOW) },
        )
        PriorityMenuOptionItem(
            label = "设为 无优先级",
            dotColor = hw.textTertiary,
            selected = currentPriority == TodoPriority.NONE,
            hw = hw,
            onClick = { onSelectPriority(TodoPriority.NONE) },
        )

        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)

        DropdownMenuItem(
            text = {
                Text("上移排序", color = hw.textPrimary, fontSize = 13.5.sp)
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.KeyboardArrowUp,
                    contentDescription = null,
                    tint = hw.textSecondary,
                    modifier = Modifier.size(18.dp),
                )
            },
            onClick = onMoveUp,
        )
        DropdownMenuItem(
            text = {
                Text("下移排序", color = hw.textPrimary, fontSize = 13.5.sp)
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.KeyboardArrowDown,
                    contentDescription = null,
                    tint = hw.textSecondary,
                    modifier = Modifier.size(18.dp),
                )
            },
            onClick = onMoveDown,
        )

        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)

        DropdownMenuItem(
            text = {
                Text("新建并关联笔记", color = hw.inkAccent, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.BookmarkBorder,
                    contentDescription = null,
                    tint = hw.inkAccent,
                    modifier = Modifier.size(18.dp),
                )
            },
            onClick = onCreateLinkedNote,
        )
        DropdownMenuItem(
            text = {
                Text("编辑详情", color = hw.textPrimary, fontSize = 13.5.sp)
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.Edit,
                    contentDescription = null,
                    tint = hw.textSecondary,
                    modifier = Modifier.size(18.dp),
                )
            },
            onClick = onEditDetail,
        )

        HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)

        DropdownMenuItem(
            text = {
                Text("删除待办", color = hw.dangerInk, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
            },
            leadingIcon = {
                Icon(
                    imageVector = Icons.Outlined.DeleteOutline,
                    contentDescription = null,
                    tint = hw.danger,
                    modifier = Modifier.size(18.dp),
                )
            },
            onClick = onDelete,
        )
    }
}

/**
 * 下拉菜单中的单档优先级快捷切换项。
 */
@Composable
private fun PriorityMenuOptionItem(
    label: String,
    dotColor: Color,
    selected: Boolean,
    hw: HandworkExtendedColors,
    onClick: () -> Unit,
) {
    DropdownMenuItem(
        text = {
            Text(
                text = label,
                color = if (selected) hw.inkAccent else hw.textPrimary,
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            )
        },
        leadingIcon = {
            Box(
                modifier = Modifier
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        },
        trailingIcon = if (selected) {
            {
                Icon(
                    imageVector = Icons.Outlined.Check,
                    contentDescription = "当前档位",
                    tint = hw.inkAccent,
                    modifier = Modifier.size(16.dp),
                )
            }
        } else {
            null
        },
        onClick = onClick,
    )
}

/**
 * 原生级待办详情编辑底部抽屉：
 * 含柔和无框输入、四档优先级色卡网格、原生日期与时间选择器弹窗、以及关联笔记管理区。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun TodoDetailEditorBottomSheet(
    mode: TodoEditorMode,
    allNotes: List<SyncDeskRecord>,
    notesById: Map<String, SyncDeskRecord>,
    nowMillis: Long,
    onDismiss: () -> Unit,
    onSaveTodo: (SyncDeskRecord) -> Unit,
    onDeleteTodo: (String) -> Unit,
    onCreateLinkedNote: (SyncDeskRecord) -> SyncDeskRecord,
    onJumpToNoteFromSheet: (SyncDeskRecord, String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val existingRecord = (mode as? TodoEditorMode.EditExisting)?.record
    val isCreateMode = existingRecord == null

    // 为新建态固定生成一个稳定的会话级唯一标识，避免创建关联笔记后再点保存产生重复记录
    val sessionSeedId = remember { UUID.randomUUID().toString().lowercase() }
    val draftId = existingRecord?.id ?: sessionSeedId
    val initialCreatedMillis = remember(draftId) {
        existingRecord?.created ?: System.currentTimeMillis()
    }

    var draftTitle by remember(draftId) {
        mutableStateOf(existingRecord?.title.orEmpty())
    }
    var draftBody by remember(draftId) {
        mutableStateOf(existingRecord?.body.orEmpty())
    }
    var draftPriorityCode by remember(draftId) {
        mutableIntStateOf(
            when (mode) {
                is TodoEditorMode.CreateNew -> mode.initialPriorityCode
                is TodoEditorMode.EditExisting -> mode.record.priority
            },
        )
    }
    var draftScheduledMillis by remember(draftId) {
        mutableStateOf(
            when (mode) {
                is TodoEditorMode.CreateNew -> mode.initialScheduledMillis
                is TodoEditorMode.EditExisting -> mode.record.scheduled
            },
        )
    }
    var draftCompletedMillis by remember(draftId) {
        mutableStateOf(existingRecord?.completed)
    }
    var draftNoteIds by remember(draftId) {
        mutableStateOf(existingRecord?.noteIDs.orEmpty().distinct())
    }
    var newlyCreatedNote by remember(draftId) {
        mutableStateOf<SyncDeskRecord?>(null)
    }
    var noteFilterQuery by remember(draftId) {
        mutableStateOf("")
    }

    // 原生日期选择器与时间选择器弹窗开关
    var showDatePickerDialog by remember { mutableStateOf(false) }
    var showTimePickerDialog by remember { mutableStateOf(false) }

    val buildCurrentSnapshot: () -> SyncDeskRecord = {
        val saveTime = System.currentTimeMillis()
        val resolvedTitle = draftTitle.trim().ifEmpty { "新待办事项" }
        if (existingRecord != null) {
            existingRecord.copy(
                title = resolvedTitle,
                body = draftBody.trimEnd(),
                priority = draftPriorityCode,
                scheduled = draftScheduledMillis,
                completed = draftCompletedMillis,
                noteIDs = draftNoteIds.distinct(),
                updated = saveTime,
            )
        } else {
            SyncDeskRecord(
                id = draftId,
                kind = SyncDeskRecord.KIND_TODO,
                title = resolvedTitle,
                body = draftBody.trimEnd(),
                created = initialCreatedMillis,
                updated = saveTime,
                priority = draftPriorityCode,
                scheduled = draftScheduledMillis,
                completed = draftCompletedMillis,
                noteIDs = draftNoteIds.distinct(),
            )
        }
    }

    // 三组快捷时间预设值
    val presetTodayEvening = remember(nowMillis) { computePresetTodayEveningMillis(nowMillis) }
    val presetTomorrowMorning = remember(nowMillis) { computePresetTomorrowMorningMillis(nowMillis) }
    val presetNextMondayMorning = remember(nowMillis) { computePresetNextMondayMorningMillis(nowMillis) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = hw.surface,
        contentColor = hw.textPrimary,
        tonalElevation = 0.dp,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
        dragHandle = {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 10.dp, bottom = 4.dp),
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
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // 抽屉顶部标题与完成态胶囊切换
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = if (isCreateMode) "新建待办事项" else "编辑待办详情",
                        color = hw.textPrimary,
                        fontSize = 17.5.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = "修改后自动落盘本地并同步至已连接电脑",
                        color = hw.textTertiary,
                        fontSize = 11.5.sp,
                    )
                }

                if (!isCreateMode) {
                    val done = draftCompletedMillis != null
                    HandworkFilterPill(
                        label = if (done) "已完成" else "进行中",
                        selected = done,
                        icon = if (done) Icons.Outlined.Check else Icons.Outlined.Schedule,
                        onClick = {
                            draftCompletedMillis = if (done) null else System.currentTimeMillis()
                        },
                    )
                }
            }

            // 一、沉浸式柔和标题与多行备注输入
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                DrawerSectionLabel(title = "内容与备注")
                HandworkSoftInput(
                    value = draftTitle,
                    onValueChange = { draftTitle = it },
                    placeholder = "准备做什么？输入简明清晰的待办标题…",
                    singleLine = true,
                    minHeight = 46.dp,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    containerColor = hw.surfaceElevated,
                )
                HandworkSoftInput(
                    value = draftBody,
                    onValueChange = { draftBody = it },
                    placeholder = "补充执行要点、备注说明或 #标签（卡片列表将自动清洗展示纯文本摘要）…",
                    singleLine = false,
                    minHeight = 96.dp,
                    fontSize = 13.5.sp,
                    containerColor = hw.surfaceElevated,
                )
            }

            // 二、可视化四档优先级色卡网格选择器
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                DrawerSectionLabel(title = "优先级档位")
                TodoPrioritySwatchGrid(
                    selectedCode = draftPriorityCode,
                    onSelectCode = { draftPriorityCode = it },
                )
            }

            // 三、计划日期与时间（快捷胶囊 + 原生日期与时间选择器弹窗）
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    DrawerSectionLabel(title = "计划日期与时间")
                    val currentScheduled = draftScheduledMillis
                    if (currentScheduled != null) {
                        val isOverdue = draftCompletedMillis == null && currentScheduled < nowMillis
                        HandworkBadge(
                            text = if (isOverdue) {
                                "已逾期 · ${formatSmartRelativeSchedule(currentScheduled, nowMillis)}"
                            } else {
                                formatSmartRelativeSchedule(currentScheduled, nowMillis)
                            },
                            tone = if (isOverdue) HandworkTone.DANGER else HandworkTone.ACCENT,
                            icon = Icons.Outlined.Schedule,
                        )
                    }
                }

                // 当前已设定完整时间预览槽
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(hw.surfaceElevated)
                        .border(0.8.dp, hw.stroke, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(
                        modifier = Modifier.weight(1f),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Event,
                            contentDescription = null,
                            tint = if (draftScheduledMillis != null) hw.inkAccent else hw.textTertiary,
                            modifier = Modifier.size(17.dp),
                        )
                        Text(
                            text = draftScheduledMillis?.let { formatFullSchedulePreview(it) }
                                ?: "未设置计划提醒时间",
                            color = if (draftScheduledMillis != null) hw.textPrimary else hw.textTertiary,
                            fontSize = 13.sp,
                            fontWeight = if (draftScheduledMillis != null) FontWeight.SemiBold else FontWeight.Normal,
                        )
                    }

                    if (draftScheduledMillis != null) {
                        HandworkGhostIconButton(
                            icon = Icons.Outlined.Close,
                            contentDescription = "清除时间",
                            size = 26.dp,
                            onClick = { draftScheduledMillis = null },
                        )
                    }
                }

                // 快捷时间胶囊流
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                    verticalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    HandworkFilterPill(
                        label = "今天下午 18:00",
                        selected = draftScheduledMillis == presetTodayEvening,
                        onClick = { draftScheduledMillis = presetTodayEvening },
                    )
                    HandworkFilterPill(
                        label = "明天上午 09:30",
                        selected = draftScheduledMillis == presetTomorrowMorning,
                        onClick = { draftScheduledMillis = presetTomorrowMorning },
                    )
                    HandworkFilterPill(
                        label = "下周一 09:30",
                        selected = draftScheduledMillis == presetNextMondayMorning,
                        onClick = { draftScheduledMillis = presetNextMondayMorning },
                    )
                    if (draftScheduledMillis != null) {
                        HandworkFilterPill(
                            label = "清除时间",
                            selected = false,
                            dotColor = hw.danger,
                            onClick = { draftScheduledMillis = null },
                        )
                    }
                }

                // 原生「选择日期」与「选择时间」双按钮
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HandworkSecondaryButton(
                        text = "选择日期",
                        icon = Icons.Outlined.Event,
                        tintAccent = draftScheduledMillis != null,
                        onClick = { showDatePickerDialog = true },
                        modifier = Modifier.weight(1f),
                    )
                    HandworkSecondaryButton(
                        text = "选择时间",
                        icon = Icons.Outlined.AccessTime,
                        tintAccent = draftScheduledMillis != null,
                        onClick = { showTimePickerDialog = true },
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            // 四、关联笔记管理区
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    DrawerSectionLabel(title = "关联笔记文稿")
                    if (draftNoteIds.isNotEmpty()) {
                        HandworkBadge(
                            text = "已关联 ${draftNoteIds.size} 篇",
                            tone = HandworkTone.ACCENT,
                        )
                    }
                }

                // 醒目的「+ 一键为该待办创建并关联新笔记」按钮
                HandworkSecondaryButton(
                    text = "+ 一键为该待办创建并关联新笔记",
                    icon = Icons.Outlined.BookmarkBorder,
                    tintAccent = true,
                    onClick = {
                        val currentSnapshot = buildCurrentSnapshot()
                        val created = onCreateLinkedNote(currentSnapshot)
                        draftTitle = currentSnapshot.title
                        draftNoteIds = (draftNoteIds + created.id).distinct()
                        newlyCreatedNote = created
                    },
                    modifier = Modifier.fillMaxWidth(),
                )

                // 刚创建的关联笔记一键跳转提示条
                val createdHighlight = newlyCreatedNote
                if (createdHighlight != null) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(11.dp))
                            .background(hw.softAccent)
                            .border(0.8.dp, hw.accent.copy(alpha = 0.32f), RoundedCornerShape(11.dp))
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = "已关联新笔记「${createdHighlight.title}」",
                                color = hw.inkAccent,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "可继续编辑当前待办，或立即前往撰写正文",
                                color = hw.textSecondary,
                                fontSize = 11.sp,
                            )
                        }
                        Spacer(Modifier.width(8.dp))
                        HandworkPrimaryButton(
                            text = "打开笔记",
                            compact = true,
                            onClick = {
                                onJumpToNoteFromSheet(buildCurrentSnapshot(), createdHighlight.id)
                            },
                        )
                    }
                }

                // 已关联笔记快捷阅读列表
                val selectedNoteRecords = remember(draftNoteIds, notesById, newlyCreatedNote) {
                    draftNoteIds.mapNotNull { id ->
                        notesById[id] ?: newlyCreatedNote?.takeIf { it.id == id }
                    }
                }
                if (selectedNoteRecords.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        selectedNoteRecords.forEach { note ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(11.dp))
                                    .background(hw.surfaceElevated)
                                    .border(0.8.dp, hw.accent.copy(alpha = 0.26f), RoundedCornerShape(11.dp))
                                    .padding(horizontal = 11.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clickable(role = Role.Button) {
                                            onJumpToNoteFromSheet(buildCurrentSnapshot(), note.id)
                                        },
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                                ) {
                                    Icon(
                                        imageVector = Icons.Outlined.BookmarkBorder,
                                        contentDescription = null,
                                        tint = hw.inkAccent,
                                        modifier = Modifier.size(15.dp),
                                    )
                                    Text(
                                        text = note.title.ifBlank { "未命名笔记" },
                                        color = hw.textPrimary,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }

                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(hw.softAccent)
                                            .clickable(role = Role.Button) {
                                                onJumpToNoteFromSheet(buildCurrentSnapshot(), note.id)
                                            }
                                            .padding(horizontal = 8.dp, vertical = 3.dp),
                                    ) {
                                        Text(
                                            text = "阅读",
                                            color = hw.inkAccent,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                    HandworkGhostIconButton(
                                        icon = Icons.Outlined.Close,
                                        contentDescription = "取消关联该笔记",
                                        size = 24.dp,
                                        onClick = {
                                            draftNoteIds = draftNoteIds.filterNot { it == note.id }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // 可选笔记胶囊选择器（笔记库较多时自动提供柔和搜索过滤）
                val mergedCandidateNotes = remember(allNotes, newlyCreatedNote) {
                    val extra = newlyCreatedNote
                    if (extra != null && allNotes.none { it.id == extra.id }) {
                        listOf(extra) + allNotes
                    } else {
                        allNotes
                    }
                }

                if (mergedCandidateNotes.size > 6) {
                    HandworkSearchField(
                        value = noteFilterQuery,
                        onValueChange = { noteFilterQuery = it },
                        placeholder = "筛选要关联的已有笔记…",
                        containerColor = hw.surfaceElevated,
                    )
                }

                val visibleCandidateNotes = remember(mergedCandidateNotes, noteFilterQuery) {
                    val q = noteFilterQuery.trim()
                    if (q.isEmpty()) {
                        mergedCandidateNotes
                    } else {
                        mergedCandidateNotes.filter {
                            it.title.contains(q, ignoreCase = true) ||
                                it.tags.any { tag -> tag.contains(q, ignoreCase = true) }
                        }
                    }
                }

                if (visibleCandidateNotes.isNotEmpty()) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                        verticalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        visibleCandidateNotes.take(24).forEach { candidate ->
                            val isLinked = candidate.id in draftNoteIds
                            HandworkFilterPill(
                                label = candidate.title.ifBlank { "未命名笔记" }.take(20),
                                selected = isLinked,
                                icon = Icons.Outlined.BookmarkBorder,
                                onClick = {
                                    draftNoteIds = if (isLinked) {
                                        draftNoteIds.filterNot { it == candidate.id }
                                    } else {
                                        (draftNoteIds + candidate.id).distinct()
                                    }
                                },
                            )
                        }
                    }
                } else if (mergedCandidateNotes.isEmpty()) {
                    Text(
                        text = "当前知识库暂无现成笔记，点击上方按钮即可一键创建并关联。",
                        color = hw.textTertiary,
                        fontSize = 12.sp,
                    )
                }
            }

            HorizontalDivider(thickness = 0.6.dp, color = hw.stroke)

            // 抽屉底部操作栏
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                if (existingRecord != null) {
                    HandworkDestructiveButton(
                        text = "删除待办",
                        icon = Icons.Outlined.DeleteOutline,
                        onClick = { onDeleteTodo(existingRecord.id) },
                    )
                } else {
                    HandworkSecondaryButton(
                        text = "取消",
                        onClick = onDismiss,
                    )
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    if (!isCreateMode) {
                        HandworkSecondaryButton(
                            text = "取消",
                            onClick = onDismiss,
                        )
                    }
                    HandworkPrimaryButton(
                        text = if (isCreateMode) "创建待办" else "保存修改",
                        icon = Icons.Outlined.Check,
                        enabled = draftTitle.trim().isNotEmpty() || !isCreateMode,
                        onClick = {
                            onSaveTodo(buildCurrentSnapshot())
                        },
                    )
                }
            }
        }
    }

    // 真正的原生日期选择器弹窗（选完日期后自动衔接打开精确时间选择器）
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
            colors = DatePickerDefaults.colors(
                containerColor = hw.surface,
            ),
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

    // 真正的原生时间选择器圆角对话框（精确到年-月-日 时:分）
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
                cornerRadius = 22.dp,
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
 * 抽屉内小节标题。
 */
@Composable
private fun DrawerSectionLabel(title: String) {
    val hw = LocalHandworkColors.current
    Text(
        text = title,
        color = hw.textSecondary,
        fontSize = 12.5.sp,
        fontWeight = FontWeight.SemiBold,
    )
}

/**
 * 可视化四档优先级色卡网格选择器（两行两列高质感色卡）。
 */
@Composable
private fun TodoPrioritySwatchGrid(
    selectedCode: Int,
    onSelectCode: (Int) -> Unit,
) {
    val rows = remember {
        listOf(
            listOf(
                TodoPriority.HIGH to "关键聚焦 · 立即推进",
                TodoPriority.MEDIUM to "重要计划 · 稳步完成",
            ),
            listOf(
                TodoPriority.LOW to "轻量事项 · 空闲处理",
                TodoPriority.NONE to "常规记录 · 不设档位",
            ),
        )
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        rows.forEach { rowItems ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                rowItems.forEach { (priority, subtitle) ->
                    PriorityGridCardItem(
                        priority = priority,
                        subtitle = subtitle,
                        selected = selectedCode == priority.code,
                        onClick = { onSelectCode(priority.code) },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

/**
 * 四档优先级网格中的单张色卡。
 */
@Composable
private fun PriorityGridCardItem(
    priority: TodoPriority,
    subtitle: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hw = LocalHandworkColors.current
    val pStyle = rememberPriorityStyle(priority)
    val shape = RoundedCornerShape(12.dp)

    val containerBg by animateColorAsState(
        targetValue = if (selected) pStyle.badgeFill else hw.surfaceElevated,
        animationSpec = tween(160),
        label = "优先级色卡背景",
    )
    val borderColor by animateColorAsState(
        targetValue = if (selected) {
            if (priority == TodoPriority.NONE) hw.accent else pStyle.ringColor
        } else {
            hw.stroke
        },
        animationSpec = tween(160),
        label = "优先级色卡边框",
    )
    val dotColor = if (priority == TodoPriority.NONE) hw.textTertiary else pStyle.ringColor
    val titleText = when (priority) {
        TodoPriority.HIGH -> "1档 · 高优"
        TodoPriority.MEDIUM -> "2档 · 中优"
        TodoPriority.LOW -> "3档 · 低优"
        TodoPriority.NONE -> "普通待办"
    }

    Row(
        modifier = modifier
            .clip(shape)
            .background(containerBg)
            .border(width = if (selected) 1.3.dp else 0.8.dp, color = borderColor, shape = shape)
            .clickable(role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(8.5.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                Text(
                    text = titleText,
                    color = if (selected && priority != TodoPriority.NONE) pStyle.badgeInk else hw.textPrimary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
            }
            Text(
                text = subtitle,
                color = hw.textTertiary,
                fontSize = 10.5.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Start,
            )
        }

        if (selected) {
            Box(
                modifier = Modifier
                    .size(18.dp)
                    .clip(CircleShape)
                    .background(if (priority == TodoPriority.NONE) hw.accent else pStyle.ringColor),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Outlined.Check,
                    contentDescription = "已选中",
                    tint = Color.White,
                    modifier = Modifier.size(11.5.dp),
                )
            }
        }
    }
}

// ==================== 优先级循环、空状态文案与智能日期时间工具 ====================

/**
 * 速记栏点击优先级胶囊时按「1档红 -> 2档橙 -> 3档蓝 -> 普通」顺序循环切换。
 */
private fun cycleNextQuickPriority(current: TodoPriority): TodoPriority = when (current) {
    TodoPriority.NONE -> TodoPriority.HIGH
    TodoPriority.HIGH -> TodoPriority.MEDIUM
    TodoPriority.MEDIUM -> TodoPriority.LOW
    TodoPriority.LOW -> TodoPriority.NONE
}

/**
 * 根据当前双层过滤与搜索上下文返回温润贴切的空状态引导文案。
 */
private fun resolveEmptyStateCopy(
    primarySegment: TodoPrimarySegment,
    secondaryFilter: TodoSecondaryFilter,
    hasSearchQuery: Boolean,
): Pair<String, String> {
    if (hasSearchQuery) {
        return "未找到匹配的待办事项" to "换个关键词试试，或清空搜索条件查看全部记录。"
    }
    if (secondaryFilter == TodoSecondaryFilter.OVERDUE) {
        return "太棒了，当前没有任何逾期事项" to "所有计划时间均在掌控之中，保持这份从容节奏。"
    }
    if (secondaryFilter != TodoSecondaryFilter.ALL) {
        return "该优先级档位下暂无待办" to "可重置筛选查看全部事项，或在上方速记栏直接添加。"
    }
    return when (primarySegment) {
        TodoPrimarySegment.ACTIVE ->
            "此刻清爽无待办" to "在上方速记栏随手记下一件要做的事，同局域网将无感同步至电脑端。"
        TodoPrimarySegment.TODAY ->
            "今日聚焦清单已全部清零" to "没有排在今天或逾期的待办，享受专注而松弛的一天吧。"
        TodoPrimarySegment.COMPLETED ->
            "尚无已完成的待办记录" to "勾选左侧圆环完成第一件待办后，可在此回顾你的行动足迹。"
    }
}

/**
 * 格式化仪表卡顶部的今日中文月日与星期提示。
 */
private fun formatTodayChineseHeader(): String {
    val today = LocalDate.now(ZoneId.systemDefault())
    val weekText = when (today.dayOfWeek) {
        DayOfWeek.MONDAY -> "周一"
        DayOfWeek.TUESDAY -> "周二"
        DayOfWeek.WEDNESDAY -> "周三"
        DayOfWeek.THURSDAY -> "周四"
        DayOfWeek.FRIDAY -> "周五"
        DayOfWeek.SATURDAY -> "周六"
        DayOfWeek.SUNDAY -> "周日"
    }
    return "${today.monthValue}月${today.dayOfMonth}日 $weekText"
}

/**
 * 计算本地时区今日最后一毫秒时间戳（23:59:59.999）。
 */
private fun computeEndOfTodayMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    return today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() - 1L
}

/**
 * 判断两个毫秒时间戳是否处于同一本地自然日。
 */
private fun isSameLocalDay(firstMillis: Long, secondMillis: Long): Boolean {
    val zone = ZoneId.systemDefault()
    val firstDate = Instant.ofEpochMilli(firstMillis).atZone(zone).toLocalDate()
    val secondDate = Instant.ofEpochMilli(secondMillis).atZone(zone).toLocalDate()
    return firstDate == secondDate
}

/**
 * 智能相对日期格式化：自动输出「今天 15:20」「明天 09:30」「昨天 18:00」或具体月日。
 */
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

/**
 * 详情编辑抽屉中的完整本地日期时间可读字符串。
 */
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
    val dateTimeStr = dt.format(DateTimeFormatter.ofPattern("yyyy年M月d日", Locale.CHINA))
    val clockStr = dt.format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))
    return "$dateTimeStr $weekName $clockStr"
}

/**
 * 在「今日」视图下快速创建待办时的智能默认今日时间（优先设为今日 18:00，若已过则设为下一整点或 23:30）。
 */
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

/**
 * 快捷预设：今天下午 18:00。
 */
private fun computePresetTodayEveningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    return today.atTime(18, 0).atZone(zone).toInstant().toEpochMilli()
}

/**
 * 快捷预设：明天上午 09:30。
 */
private fun computePresetTomorrowMorningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val tomorrow = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate().plusDays(1)
    return tomorrow.atTime(9, 30).atZone(zone).toInstant().toEpochMilli()
}

/**
 * 快捷预设：下周一上午 09:30。
 */
private fun computePresetNextMondayMorningMillis(nowMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val nextMonday = Instant.ofEpochMilli(nowMillis)
        .atZone(zone)
        .toLocalDate()
        .with(TemporalAdjusters.next(DayOfWeek.MONDAY))
    return nextMonday.atTime(9, 30).atZone(zone).toInstant().toEpochMilli()
}

/**
 * 将本地时区时间戳转换为原生日期选择器所需的标准零时区午夜毫秒数，消除跨时区日期偏移。
 */
private fun localMillisToUtcDatePickerMillis(localMillis: Long): Long {
    val zone = ZoneId.systemDefault()
    val localDate = Instant.ofEpochMilli(localMillis).atZone(zone).toLocalDate()
    return localDate.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
}

/**
 * 将原生日期选择器选出的零时区日期与既有（或默认 09:30）本地时分融合为精确本地毫秒数。
 */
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
