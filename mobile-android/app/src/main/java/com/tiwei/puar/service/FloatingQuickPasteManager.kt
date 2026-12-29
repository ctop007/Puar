package com.tiwei.puar.service

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.text.Editable
import android.text.TextUtils
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.protocol.SyncClipEntry
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * Android 边缘吸附轻量悬浮速贴球 + 半透明优雅速贴面板（基于 `SYSTEM_ALERT_WINDOW`）。
 *
 * 特性：
 * - 平时贴靠屏幕左右边缘呈现 Handwork 松青色微光胶囊球，支持拖拽与松手自动回弹吸附屏幕边缘；
 * - 点击悬浮球即展开半透明卡片面板（设置 `FLAG_NOT_TOUCH_MODAL` 与按需输入焦点，点击条目时不抢走底层应用焦点）；
 * - 支持「电脑剪贴板 / 本机历史 / 常用片段」三栏切换与关键字实时搜索；
 * - 点击任意条目优先通过 `PuarQuickInputAccessibilityService` 直接填入当前焦点输入框，未开启无障碍时自动写入系统剪贴板并弹出轻提示。
 */
class FloatingQuickPasteManager(
    context: Context,
    private val workspace: PuarWorkspaceContainer,
) {
    private val appContext = context.applicationContext
    private val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private var bubbleView: View? = null
    private var bubbleParams: WindowManager.LayoutParams? = null

    private var panelView: View? = null
    private var selectedTab: OverlayTab = OverlayTab.MAC_CLIPS
    private var searchQuery: String = ""

    private enum class OverlayTab(val title: String) {
        MAC_CLIPS("电脑剪贴板"),
        PHONE_CLIPS("本机历史"),
        SNIPPETS("常用片段"),
    }

    /** 显示边缘吸附轻量悬浮球。 */
    @SuppressLint("ClickableViewAccessibility")
    fun showBubble() {
        if (!canDrawOverlays(appContext) || bubbleView != null) return
        val metrics = appContext.resources.displayMetrics
        val bubbleSize = dp(46)

        val pill = TextView(appContext).apply {
            text = "速贴"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            alpha = 0.88f
            elevation = dp(6).toFloat()
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(23).toFloat()
                setColor(COLOR_PINE_GREEN)
                setStroke(dp(1), Color.parseColor("#88A7E0C4"))
            }
        }

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val params = WindowManager.LayoutParams(
            bubbleSize,
            bubbleSize,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = metrics.widthPixels - bubbleSize - dp(6)
            y = (metrics.heightPixels * 0.36f).toInt()
        }

        var downRawX = 0f
        var downRawY = 0f
        var initialX = 0
        var initialY = 0
        var moved = false

        pill.setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.alpha = 1.0f
                    downRawX = event.rawX
                    downRawY = event.rawY
                    initialX = params.x
                    initialY = params.y
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downRawX).toInt()
                    val dy = (event.rawY - downRawY).toInt()
                    if (abs(dx) > dp(6) || abs(dy) > dp(6)) moved = true
                    params.x = (initialX + dx).coerceIn(0, metrics.widthPixels - bubbleSize)
                    params.y = (initialY + dy).coerceIn(dp(48), metrics.heightPixels - bubbleSize - dp(48))
                    runCatching { windowManager.updateViewLayout(v, params) }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!moved) {
                        togglePanel()
                    } else {
                        snapBubbleToEdge(v, params, metrics.widthPixels, bubbleSize)
                    }
                    v.alpha = 0.85f
                    true
                }
                else -> false
            }
        }

        runCatching {
            windowManager.addView(pill, params)
            bubbleView = pill
            bubbleParams = params
        }
    }

    /** 展开或收起半透明速贴面板。 */
    fun togglePanel() {
        if (panelView != null) {
            hidePanel()
        } else {
            showPanel()
        }
    }

    /** 立即展开半透明速贴面板（供通知栏快捷磁贴直接唤起）。 */
    fun showPanel() {
        if (!canDrawOverlays(appContext)) return
        if (bubbleView == null) showBubble()
        if (panelView != null) return

        // 展开瞬间异步拉取最新电脑端剪贴板
        workspace.scope.launch {
            workspace.syncClipboardNow(silent = true)
        }

        val metrics = appContext.resources.displayMetrics
        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        // 外层点击空白遮罩自动收起面板
        val backdrop = FrameLayout(appContext).apply {
            setBackgroundColor(Color.parseColor("#400E1512"))
            setOnClickListener { hidePanel() }
        }

        val cardWidth = (metrics.widthPixels - dp(28)).coerceAtMost(dp(400))
        val cardHeight = (metrics.heightPixels * 0.56f).toInt().coerceAtLeast(dp(340))

        val card = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            setPadding(dp(16), dp(14), dp(16), dp(14))
            elevation = dp(12).toFloat()
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(20).toFloat()
                setColor(Color.parseColor("#F5F7F8F6"))
                setStroke(dp(1), Color.parseColor("#DCE3DE"))
            }
        }

        val listContainer = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
        }

        // 顶部标题栏 + 同步剪贴板 + 关闭按钮
        val headerRow = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val titleTv = TextView(appContext).apply {
            text = "Puar 跨端速贴"
            setTextColor(COLOR_INK_DARK)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            typeface = Typeface.DEFAULT_BOLD
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val pushBtn = buildPillActionButton("发本机剪贴板", filled = false) {
            workspace.pushCurrentSystemClipboard(silent = false)
            Toast.makeText(appContext, "正在推送当前剪贴板到电脑…", Toast.LENGTH_SHORT).show()
        }
        val closeBtn = TextView(appContext).apply {
            text = "✕"
            setTextColor(COLOR_INK_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setPadding(dp(12), dp(4), dp(4), dp(4))
            setOnClickListener { hidePanel() }
        }
        headerRow.addView(titleTv)
        headerRow.addView(pushBtn)
        headerRow.addView(closeBtn)
        card.addView(headerRow)

        // 无障碍直填状态副标题
        val a11yActive = PuarQuickInputAccessibilityService.isEnabledInSettings(appContext)
        val subHint = TextView(appContext).apply {
            text = if (a11yActive) {
                "无障碍直填已启用 · 点击条目直接填入当前输入框"
            } else {
                "点击条目自动写入剪贴板（开启无障碍辅助可一键直填输入框）"
            }
            setTextColor(if (a11yActive) COLOR_PINE_GREEN else COLOR_INK_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            setPadding(0, dp(4), 0, dp(8))
        }
        card.addView(subHint)

        // 搜索过滤输入框（默认不抢夺底层窗口输入焦点，轻触搜索框时才动态允许输入）
        val searchBox = EditText(appContext).apply {
            hint = "搜索剪贴板或常用片段…"
            setText(searchQuery)
            setSingleLine(true)
            setTextColor(COLOR_INK_DARK)
            setHintTextColor(Color.parseColor("#8A958F"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(12).toFloat()
                setColor(Color.WHITE)
                setStroke(dp(1), Color.parseColor("#D8E0DA"))
            }
        }
        card.addView(
            searchBox,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = dp(10)
            },
        )

        // 三栏分段切换条：电脑剪贴板 / 本机历史 / 常用片段
        val tabRow = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(12).toFloat()
                setColor(Color.parseColor("#E9EEEB"))
            }
            setPadding(dp(3), dp(3), dp(3), dp(3))
        }
        val tabButtons = mutableMapOf<OverlayTab, TextView>()
        val config = workspace.clipboardConfig.value
        val availableTabs = buildList {
            add(OverlayTab.MAC_CLIPS)
            add(OverlayTab.PHONE_CLIPS)
            if (config.syncSnippets) add(OverlayTab.SNIPPETS)
        }
        if (selectedTab !in availableTabs) selectedTab = OverlayTab.MAC_CLIPS

        fun refreshTabsAndItems() {
            for ((tab, tv) in tabButtons) {
                val active = tab == selectedTab
                tv.setTextColor(if (active) Color.WHITE else COLOR_INK_DARK)
                tv.background = if (active) {
                    GradientDrawable().apply {
                        shape = GradientDrawable.RECTANGLE
                        cornerRadius = dp(9).toFloat()
                        setColor(COLOR_PINE_GREEN)
                    }
                } else {
                    null
                }
            }
            populateOverlayItems(listContainer)
        }

        for (tab in availableTabs) {
            val tabTv = TextView(appContext).apply {
                text = tab.title
                gravity = Gravity.CENTER
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                typeface = Typeface.DEFAULT_BOLD
                setPadding(dp(6), dp(7), dp(6), dp(7))
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                setOnClickListener {
                    selectedTab = tab
                    refreshTabsAndItems()
                }
            }
            tabButtons[tab] = tabTv
            tabRow.addView(tabTv)
        }
        card.addView(
            tabRow,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = dp(10)
            },
        )

        val scrollView = ScrollView(appContext).apply {
            isVerticalScrollBarEnabled = false
            addView(
                listContainer,
                ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT),
            )
        }
        card.addView(scrollView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        backdrop.addView(
            card,
            FrameLayout.LayoutParams(cardWidth, cardHeight).apply {
                gravity = Gravity.CENTER
            },
        )

        // 默认设置 FLAG_NOT_FOCUSABLE 以保留用户原本在其他应用输入框的光标焦点，仅当点入搜索框时临时解锁键盘输入
        val panelParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        )

        searchBox.setOnTouchListener { _, event ->
            if (event.action == MotionEvent.ACTION_DOWN) {
                panelParams.flags = panelParams.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
                runCatching { windowManager.updateViewLayout(backdrop, panelParams) }
            }
            false
        }
        searchBox.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                searchQuery = s?.toString()?.trim().orEmpty()
                populateOverlayItems(listContainer)
            }
        })

        refreshTabsAndItems()

        runCatching {
            windowManager.addView(backdrop, panelParams)
            panelView = backdrop
        }
    }

    private fun populateOverlayItems(container: LinearLayout) {
        container.removeAllViews()
        val q = searchQuery.lowercase()

        when (selectedTab) {
            OverlayTab.MAC_CLIPS, OverlayTab.PHONE_CLIPS -> {
                val targetOrigin = if (selectedTab == OverlayTab.MAC_CLIPS) {
                    SyncClipEntry.ORIGIN_MAC
                } else {
                    SyncClipEntry.ORIGIN_PHONE
                }
                val entries = workspace.allClipEntries.value
                    .filter { it.origin == targetOrigin }
                    .filter { entry ->
                        q.isEmpty() ||
                            entry.text.orEmpty().lowercase().contains(q) ||
                            entry.mediaFileName.orEmpty().lowercase().contains(q)
                    }
                if (entries.isEmpty()) {
                    container.addView(buildEmptyView(if (selectedTab == OverlayTab.MAC_CLIPS) "暂无电脑同步剪贴板" else "暂无本机剪贴板记录"))
                    return
                }
                entries.forEach { entry ->
                    val badge = when (entry.kind) {
                        SyncClipEntry.KIND_IMAGE -> "图片 · ${entry.deviceName}"
                        SyncClipEntry.KIND_VIDEO -> "视频 · ${entry.deviceName}"
                        else -> "文本 · ${entry.deviceName}"
                    }
                    val display = entry.text?.takeIf { it.isNotBlank() }
                        ?: entry.mediaFileName
                        ?: "多媒体内容"
                    container.addView(
                        buildEntryCardView(title = badge, content = display) {
                            // 先关闭悬浮面板让底层应用输入框立刻恢复焦点，随后执行直接填入或剪贴板写入
                            hidePanel()
                            workspace.scope.launch {
                                kotlinx.coroutines.delay(90L)
                                val outcome = workspace.quickUseClipEntry(entry, preferDirectInsert = true)
                                Toast.makeText(appContext, outcome.feedbackMessage, Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                }
            }

            OverlayTab.SNIPPETS -> {
                val items = workspace.snippets.value.filter { snip ->
                    q.isEmpty() ||
                        snip.name.lowercase().contains(q) ||
                        snip.groupName.lowercase().contains(q) ||
                        snip.text.lowercase().contains(q)
                }
                if (items.isEmpty()) {
                    container.addView(buildEmptyView("暂无同步的电脑端常用片段"))
                    return
                }
                items.forEach { snip ->
                    val groupPrefix = snip.groupName.takeIf { it.isNotBlank() }?.let { "$it · " }.orEmpty()
                    container.addView(
                        buildEntryCardView(
                            title = "$groupPrefix${snip.name}",
                            content = snip.text,
                        ) {
                            hidePanel()
                            workspace.scope.launch {
                                kotlinx.coroutines.delay(90L)
                                val outcome = workspace.quickUsePlainText(snip.text, preferDirectInsert = true)
                                Toast.makeText(appContext, outcome.feedbackMessage, Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                }
            }
        }
    }

    private fun buildEntryCardView(title: String, content: String, onClick: () -> Unit): View {
        return LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(12).toFloat()
                setColor(Color.WHITE)
                setStroke(dp(1), Color.parseColor("#E1E6E2"))
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(8)
            }
            setOnClickListener { onClick() }

            addView(
                TextView(appContext).apply {
                    text = title
                    setTextColor(COLOR_PINE_GREEN)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                    typeface = Typeface.DEFAULT_BOLD
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                },
            )
            addView(
                TextView(appContext).apply {
                    text = content
                    setTextColor(COLOR_INK_DARK)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                    maxLines = 3
                    ellipsize = TextUtils.TruncateAt.END
                    setPadding(0, dp(3), 0, 0)
                },
            )
        }
    }

    private fun buildEmptyView(message: String): View {
        return TextView(appContext).apply {
            text = message
            gravity = Gravity.CENTER
            setTextColor(COLOR_INK_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setPadding(dp(16), dp(36), dp(16), dp(36))
        }
    }

    private fun buildPillActionButton(label: String, filled: Boolean, onClick: () -> Unit): TextView {
        return TextView(appContext).apply {
            text = label
            setTextColor(if (filled) Color.WHITE else COLOR_PINE_GREEN)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(10), dp(5), dp(10), dp(5))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(10).toFloat()
                if (filled) {
                    setColor(COLOR_PINE_GREEN)
                } else {
                    setColor(Color.parseColor("#E6F2EC"))
                    setStroke(dp(1), Color.parseColor("#B6D8C7"))
                }
            }
            setOnClickListener { onClick() }
        }
    }

    /** 收起半透明速贴面板，保留边缘悬浮球。 */
    fun hidePanel() {
        val view = panelView ?: return
        panelView = null
        runCatching { windowManager.removeView(view) }
    }

    /** 移除悬浮速贴面板与边缘悬浮球。 */
    fun hideAll() {
        hidePanel()
        val bubble = bubbleView ?: return
        bubbleView = null
        bubbleParams = null
        runCatching { windowManager.removeView(bubble) }
    }

    private fun snapBubbleToEdge(view: View, params: WindowManager.LayoutParams, screenWidth: Int, bubbleWidth: Int) {
        val targetX = if (params.x + bubbleWidth / 2 < screenWidth / 2) {
            dp(6)
        } else {
            screenWidth - bubbleWidth - dp(6)
        }
        ValueAnimator.ofInt(params.x, targetX).apply {
            duration = 180L
            addUpdateListener { anim ->
                params.x = anim.animatedValue as Int
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            start()
        }
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            appContext.resources.displayMetrics,
        ).toInt()

    companion object {
        private val COLOR_PINE_GREEN = Color.parseColor("#2E7D5B")
        private val COLOR_INK_DARK = Color.parseColor("#181C1A")
        private val COLOR_INK_MUTED = Color.parseColor("#5C6862")

        /** 检查当前应用是否已获得悬浮窗权限。 */
        fun canDrawOverlays(context: Context): Boolean = Settings.canDrawOverlays(context)
    }
}
