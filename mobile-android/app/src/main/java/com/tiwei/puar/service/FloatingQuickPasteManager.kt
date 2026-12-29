package com.tiwei.puar.service

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.Editable
import android.text.TextUtils
import android.text.TextWatcher
import android.util.Base64
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.compose.ui.graphics.toArgb
import com.tiwei.puar.clipboard.ClipColorSwatch
import com.tiwei.puar.clipboard.ClipContentClassifier
import com.tiwei.puar.clipboard.ClipSemanticKind
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.theme.ComputedAccentRoles
import com.tiwei.puar.ui.theme.buildHandworkExtendedColors
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * Android 系统级双层微光边缘悬浮速贴球与自适应圆角速贴面板控制器（基于 `SYSTEM_ALERT_WINDOW`）。
 *
 * 核心交互与视觉特性：
 * 1. 动态主题色与深浅色自适应：实时读取 `workspace.themeAccentRgb` 与系统深浅色模式，完美适配 6 套官方主题色；
 * 2. 双层微光胶囊悬浮球 + 闲置 3 秒自动贴边半透明缩进：松手自动吸附最近屏幕边缘，闲置 3000ms 平滑收窄贴边并降至 0.48 透明度，轻触瞬间恢复 1.0 饱满灵动状态并展开速贴面板；
 * 3. 焦点保护型悬浮面板：默认携带 `FLAG_NOT_FOCUSABLE` 绝不抢走底层微信/备忘录输入框光标，仅在用户主动点触搜索框时动态解锁键盘输入；
 * 4. Handwork 同款三栏分段与智能语义条目卡：支持颜色棋盘格圆角色块、URL 域名高亮、代码等宽预览与图文 44x44dp 圆角缩略图，点选条目延迟 90ms 直填底层焦点输入框。
 */
class FloatingQuickPasteManager(
    context: Context,
    private val workspace: PuarWorkspaceContainer,
) {
    private val appContext = context.applicationContext
    private val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var bubbleView: FrameLayout? = null
    private var bubbleCoreView: LinearLayout? = null
    private var bubbleLabelView: TextView? = null
    private var bubbleParams: WindowManager.LayoutParams? = null

    private var isBubbleOnLeftEdge: Boolean = false
    private var isBubbleDockedPeek: Boolean = false
    private var edgeSnapAnimator: ValueAnimator? = null
    private var dockPeekAnimator: ValueAnimator? = null

    private var panelView: View? = null
    private var panelCollectJob: Job? = null
    private var selectedTab: OverlayTab = OverlayTab.MAC_CLIPS
    private var searchQuery: String = ""

    private val idleDockRunnable = Runnable {
        if (panelView == null && bubbleView != null) {
            animateBubbleIntoDockedPeek()
        }
    }

    private enum class OverlayTab(val title: String) {
        MAC_CLIPS("电脑剪贴板"),
        PHONE_CLIPS("本机历史"),
        SNIPPETS("常用片段"),
    }

    /**
     * 悬浮球与悬浮速贴面板当前动态深浅色与主题色调色板。
     */
    private data class OverlayPalette(
        val isDark: Boolean,
        val accent: Int,
        val accentHover: Int,
        val inkAccent: Int,
        val softAccent: Int,
        val panelBg: Int,
        val panelStroke: Int,
        val trackBg: Int,
        val trackStroke: Int,
        val itemSurface: Int,
        val itemStroke: Int,
        val searchFill: Int,
        val subtleFill: Int,
        val textPrimary: Int,
        val textSecondary: Int,
        val textTertiary: Int,
        val onlineGreen: Int,
        val linkInk: Int,
        val linkTint: Int,
        val snippetInk: Int,
        val snippetTint: Int,
        val imageInk: Int,
        val imageTint: Int,
        val purpleInk: Int,
        val purpleTint: Int,
        val checkerBase: Int,
        val checkerAlt: Int,
        val backdropScrim: Int,
    )

    /** 计算当前系统深浅色模式与用户所选主题色下的完整悬浮窗配色。 */
    private fun resolvePalette(): OverlayPalette {
        val isDark = (appContext.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        val accentRgb = workspace.themeAccentRgb.value
        val roles = ComputedAccentRoles.compute(accentRgb, isDark)
        val hw = buildHandworkExtendedColors(accentRgb = accentRgb, darkTheme = isDark)

        return OverlayPalette(
            isDark = isDark,
            accent = roles.accent.toArgb(),
            accentHover = roles.accentHover.toArgb(),
            inkAccent = roles.inkAccent.toArgb(),
            softAccent = roles.softAccent.toArgb(),
            panelBg = if (isDark) Color.parseColor("#1F2422") else Color.parseColor("#FAFBF9"),
            panelStroke = if (isDark) Color.parseColor("#343D39") else Color.parseColor("#DFE5E1"),
            trackBg = if (isDark) Color.parseColor("#161918") else Color.parseColor("#EEF1EF"),
            trackStroke = if (isDark) Color.parseColor("#333B37") else Color.parseColor("#DFE5E1"),
            itemSurface = if (isDark) Color.parseColor("#262C29") else Color.parseColor("#FFFFFF"),
            itemStroke = if (isDark) Color.parseColor("#343D39") else Color.parseColor("#E1E6E2"),
            searchFill = if (isDark) Color.parseColor("#282F2C") else Color.parseColor("#EFF2F0"),
            subtleFill = hw.subtleSurface.toArgb(),
            textPrimary = hw.textPrimary.toArgb(),
            textSecondary = hw.textSecondary.toArgb(),
            textTertiary = hw.textTertiary.toArgb(),
            onlineGreen = hw.onlineGreen.toArgb(),
            linkInk = hw.linkInk.toArgb(),
            linkTint = hw.linkTint.toArgb(),
            snippetInk = hw.snippetInk.toArgb(),
            snippetTint = hw.snippetTint.toArgb(),
            imageInk = hw.imageInk.toArgb(),
            imageTint = hw.imageTint.toArgb(),
            purpleInk = hw.purpleInk.toArgb(),
            purpleTint = hw.purpleTint.toArgb(),
            checkerBase = hw.checkerBase.toArgb(),
            checkerAlt = hw.checkerAlternate.toArgb(),
            backdropScrim = if (isDark) Color.parseColor("#66070A09") else Color.parseColor("#3D0E1512"),
        )
    }

    /** 显示双层微光胶囊悬浮球，并在闲置 3 秒后自动贴边半透明缩进。 */
    @SuppressLint("ClickableViewAccessibility")
    fun showBubble() {
        if (!canDrawOverlays(appContext) || bubbleView != null) return
        val metrics = appContext.resources.displayMetrics
        val palette = resolvePalette()

        val activeWidth = dp(76)
        val bubbleHeight = dp(38)

        val badgeTv = TextView(appContext).apply {
            text = "P"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
        }

        val labelTv = TextView(appContext).apply {
            text = "· 速贴"
            setTextColor(withAlpha(Color.WHITE, 0.95f))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER_VERTICAL
            maxLines = 1
            setPadding(dp(3), 0, 0, 0)
        }

        val innerCore = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(10), 0, dp(10), 0)
            background = buildBubbleCoreDrawable(palette, docked = false, onLeft = false)
            addView(badgeTv)
            addView(labelTv)
        }

        // 外层柔和半透明主题光晕描边 + 内层立体渐变核心
        val outerGlow = FrameLayout(appContext).apply {
            val pad = dp(3)
            setPadding(pad, pad, pad, pad)
            alpha = 1.0f
            elevation = dpF(7)
            background = buildBubbleOuterGlowDrawable(palette, docked = false, onLeft = false)
            addView(
                innerCore,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
        }

        val params = WindowManager.LayoutParams(
            activeWidth,
            bubbleHeight,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = metrics.widthPixels - activeWidth - dp(6)
            y = (metrics.heightPixels * 0.36f).toInt()
        }

        isBubbleOnLeftEdge = false
        isBubbleDockedPeek = false

        var downRawX = 0f
        var downRawY = 0f
        var initialX = 0
        var initialY = 0
        var moved = false

        outerGlow.setOnTouchListener { v, event ->
            val currentMetrics = appContext.resources.displayMetrics
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cancelIdleDockAndAnimators()
                    refreshBubbleThemeColors()
                    if (isBubbleDockedPeek) {
                        restoreBubbleToFullInstant(currentMetrics.widthPixels)
                    } else {
                        v.alpha = 1.0f
                    }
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
                    if (abs(dx) > dp(6) || abs(dy) > dp(6)) {
                        moved = true
                    }
                    val curWidth = params.width.coerceAtLeast(activeWidth)
                    params.x = (initialX + dx).coerceIn(0, (currentMetrics.widthPixels - curWidth).coerceAtLeast(0))
                    params.y = (initialY + dy).coerceIn(
                        dp(48),
                        (currentMetrics.heightPixels - bubbleHeight - dp(48)).coerceAtLeast(dp(48)),
                    )
                    runCatching { windowManager.updateViewLayout(v, params) }
                    true
                }

                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!moved) {
                        // 无论此前是否处于贴边半休眠态，轻触后立即恢复 1.0f 饱满灵动状态并丝滑切换速贴面板
                        v.alpha = 1.0f
                        togglePanel()
                    } else {
                        snapBubbleToEdge(v, params, currentMetrics.widthPixels, params.width)
                    }
                    true
                }

                else -> false
            }
        }

        runCatching {
            windowManager.addView(outerGlow, params)
            bubbleView = outerGlow
            bubbleCoreView = innerCore
            bubbleLabelView = labelTv
            bubbleParams = params
            scheduleIdleDock()
        }
    }

    /** 展开或收起悬浮速贴面板。 */
    fun togglePanel() {
        if (panelView != null) {
            hidePanel()
        } else {
            showPanel()
        }
    }

    /** 立即展开自适应圆角悬浮速贴面板（亦供通知栏快捷磁贴与预览按钮直接调用）。 */
    @SuppressLint("ClickableViewAccessibility")
    fun showPanel() {
        if (!canDrawOverlays(appContext)) return
        if (bubbleView == null) {
            showBubble()
        }
        cancelIdleDockAndAnimators()
        val currentMetrics = appContext.resources.displayMetrics
        if (isBubbleDockedPeek) {
            restoreBubbleToFullInstant(currentMetrics.widthPixels)
        } else {
            bubbleView?.alpha = 1.0f
        }
        if (panelView != null) return

        // 展开瞬间异步拉取电脑端最新剪贴板与常用片段
        workspace.scope.launch {
            workspace.syncClipboardNow(silent = true)
        }

        val palette = resolvePalette()

        // 外层遮罩：点击空白处自动收起速贴面板
        val backdrop = FrameLayout(appContext).apply {
            setBackgroundColor(palette.backdropScrim)
            setOnClickListener { hidePanel() }
        }

        val cardWidth = (currentMetrics.widthPixels - dp(26)).coerceAtMost(dp(412))
        val cardHeight = (currentMetrics.heightPixels * 0.58f).toInt().coerceIn(dp(356), dp(540))

        // 22dp 大圆角高质感磨砂白 / 深色自适应卡片
        val card = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            setPadding(dp(15), dp(14), dp(15), dp(13))
            elevation = dpF(16)
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(22)
                setColor(palette.panelBg)
                setStroke(dp(1), palette.panelStroke)
            }
        }

        // 1. 顶部精致品牌栏：立体小 P 徽标 + Puar 跨端速贴 + 无障碍绿点状态胶囊 + 投送本机胶囊按钮 + 圆润关闭按钮
        val headerRow = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        val brandBadge = TextView(appContext).apply {
            text = "P"
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            elevation = dpF(2)
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(palette.accent, palette.accentHover),
            ).apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(8.5f)
                setStroke(dp(1), withAlpha(Color.WHITE, 0.24f))
            }
            layoutParams = LinearLayout.LayoutParams(dp(28), dp(28)).apply {
                marginEnd = dp(9)
            }
        }

        val titleColumn = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        val titleTv = TextView(appContext).apply {
            text = "Puar 跨端速贴"
            setTextColor(palette.textPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }

        val a11yActive = PuarQuickInputAccessibilityService.isServiceRunning.value ||
            PuarQuickInputAccessibilityService.isEnabledInSettings(appContext)
        val statusPill = buildA11yStatusPill(palette, a11yActive)

        titleColumn.addView(titleTv)
        titleColumn.addView(
            statusPill,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(3)
            },
        )

        val pushLocalBtn = TextView(appContext).apply {
            text = "投送本机"
            gravity = Gravity.CENTER
            setTextColor(palette.inkAccent)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setPadding(dp(11), dp(6), dp(11), dp(6))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(99)
                setColor(palette.softAccent)
                setStroke(dp(1), withAlpha(palette.accent, 0.36f))
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                marginEnd = dp(7)
            }
            setOnClickListener {
                workspace.pushCurrentSystemClipboard(silent = false)
                Toast.makeText(appContext, "正在投送本机剪贴板到电脑…", Toast.LENGTH_SHORT).show()
            }
        }

        val closeBtn = TextView(appContext).apply {
            text = "✕"
            gravity = Gravity.CENTER
            setTextColor(palette.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(palette.subtleFill)
            }
            layoutParams = LinearLayout.LayoutParams(dp(28), dp(28))
            setOnClickListener { hidePanel() }
        }

        headerRow.addView(brandBadge)
        headerRow.addView(titleColumn)
        headerRow.addView(pushLocalBtn)
        headerRow.addView(closeBtn)
        card.addView(
            headerRow,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(11)
            },
        )

        // 2. 圆润无框柔和填充搜索栏（点击时才动态解除 FLAG_NOT_FOCUSABLE，绝不抢夺底层应用输入框光标）
        val searchContainerBg = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dpF(12)
            setColor(palette.searchFill)
            setStroke(dp(1), Color.TRANSPARENT)
        }
        val searchRow = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(11), dp(7), dp(9), dp(7))
            background = searchContainerBg
        }
        val searchIconView = SearchMagnifierView(appContext, palette.textTertiary).apply {
            layoutParams = LinearLayout.LayoutParams(dp(16), dp(16)).apply {
                marginEnd = dp(8)
            }
        }
        val searchBox = EditText(appContext).apply {
            hint = "搜索剪贴板、链接、色值或常用片段…"
            setText(searchQuery)
            setSingleLine(true)
            background = null
            setTextColor(palette.textPrimary)
            setHintTextColor(palette.textTertiary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setPadding(0, dp(2), 0, dp(2))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val clearSearchBtn = TextView(appContext).apply {
            text = "✕"
            gravity = Gravity.CENTER
            setTextColor(palette.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f)
            visibility = if (searchQuery.isNotEmpty()) View.VISIBLE else View.GONE
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(palette.panelStroke)
            }
            layoutParams = LinearLayout.LayoutParams(dp(18), dp(18)).apply {
                marginStart = dp(6)
            }
            setOnClickListener {
                searchBox.setText("")
            }
        }
        searchRow.addView(searchIconView)
        searchRow.addView(searchBox)
        searchRow.addView(clearSearchBtn)
        card.addView(
            searchRow,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(9)
            },
        )

        // 3. Handwork 同款圆角槽三栏胶囊切换器：电脑剪贴板 / 本机历史 / 常用片段（带各自实时条数）
        val segmentTrack = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(3), dp(3), dp(3), dp(3))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(12)
                setColor(palette.trackBg)
                setStroke(dp(1), palette.trackStroke)
            }
        }

        data class SegmentTabViews(
            val container: LinearLayout,
            val titleTv: TextView,
            val countTv: TextView,
        )

        val tabViewMap = LinkedHashMap<OverlayTab, SegmentTabViews>()
        val listContainer = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
        }

        fun refreshSegmentsAndItems() {
            val q = searchQuery.trim().lowercase(Locale.ROOT)
            val allClips = workspace.allClipEntries.value
            val macMatches = allClips.filter {
                it.origin == SyncClipEntry.ORIGIN_MAC && matchesOverlayClipSearch(it, q)
            }
            val phoneMatches = allClips.filter {
                it.origin == SyncClipEntry.ORIGIN_PHONE && matchesOverlayClipSearch(it, q)
            }
            val snippetMatches = if (workspace.clipboardConfig.value.syncSnippets) {
                workspace.snippets.value.filter { snip ->
                    q.isEmpty() ||
                        snip.name.lowercase(Locale.ROOT).contains(q) ||
                        snip.groupName.lowercase(Locale.ROOT).contains(q) ||
                        snip.text.lowercase(Locale.ROOT).contains(q)
                }
            } else {
                emptyList()
            }

            val counts = mapOf(
                OverlayTab.MAC_CLIPS to macMatches.size,
                OverlayTab.PHONE_CLIPS to phoneMatches.size,
                OverlayTab.SNIPPETS to snippetMatches.size,
            )

            for ((tab, views) in tabViewMap) {
                val active = tab == selectedTab
                views.titleTv.setTextColor(if (active) palette.inkAccent else palette.textSecondary)
                views.titleTv.typeface = Typeface.create(
                    Typeface.DEFAULT,
                    if (active) Typeface.BOLD else Typeface.NORMAL,
                )
                views.countTv.text = (counts[tab] ?: 0).toString()
                views.countTv.setTextColor(if (active) palette.inkAccent else palette.textTertiary)
                views.countTv.background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dpF(99)
                    setColor(
                        if (active) {
                            withAlpha(palette.itemSurface, if (palette.isDark) 0.92f else 0.90f)
                        } else {
                            palette.subtleFill
                        },
                    )
                }
                views.container.background = if (active) {
                    GradientDrawable().apply {
                        shape = GradientDrawable.RECTANGLE
                        cornerRadius = dpF(9)
                        setColor(palette.softAccent)
                        setStroke(dp(1), withAlpha(palette.accent, 0.42f))
                    }
                } else {
                    null
                }
            }

            populateOverlayItems(
                container = listContainer,
                palette = palette,
                macEntries = macMatches,
                phoneEntries = phoneMatches,
                snippetEntries = snippetMatches,
            )
        }

        OverlayTab.entries.forEachIndexed { idx, tab ->
            val titleView = TextView(appContext).apply {
                text = tab.title
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            val countView = TextView(appContext).apply {
                text = "0"
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                setPadding(dp(5), dp(1), dp(5), dp(1))
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    marginStart = dp(4)
                }
            }
            val tabCell = LinearLayout(appContext).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
                setPadding(dp(5), dp(6), dp(5), dp(6))
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (idx < OverlayTab.entries.lastIndex) {
                        marginEnd = dp(3)
                    }
                }
                addView(titleView)
                addView(countView)
                setOnClickListener {
                    if (selectedTab != tab) {
                        selectedTab = tab
                        refreshSegmentsAndItems()
                    }
                }
            }
            tabViewMap[tab] = SegmentTabViews(tabCell, titleView, countView)
            segmentTrack.addView(tabCell)
        }

        card.addView(
            segmentTrack,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(10)
            },
        )

        // 4. 条目滚动列表区
        val scrollView = ScrollView(appContext).apply {
            isVerticalScrollBarEnabled = false
            overScrollMode = View.OVER_SCROLL_NEVER
            addView(
                listContainer,
                ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
        }
        card.addView(
            scrollView,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
        )

        backdrop.addView(
            card,
            FrameLayout.LayoutParams(cardWidth, cardHeight).apply {
                gravity = Gravity.CENTER
            },
        )

        val panelParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        )

        // 焦点保护机制：仅在用户手指触碰搜索框时解除 FLAG_NOT_FOCUSABLE，确保点选条目直填时不丢失底层光标
        searchBox.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                if ((panelParams.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) != 0) {
                    panelParams.flags = panelParams.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
                    runCatching { windowManager.updateViewLayout(backdrop, panelParams) }
                }
                searchContainerBg.setStroke(dp(1), palette.accent)
                searchIconView.setTint(palette.accent)
            }
            false
        }

        searchBox.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                searchQuery = s?.toString().orEmpty()
                clearSearchBtn.visibility = if (searchQuery.isNotEmpty()) View.VISIBLE else View.GONE
                refreshSegmentsAndItems()
            }
        })

        refreshSegmentsAndItems()

        runCatching {
            windowManager.addView(backdrop, panelParams)
            panelView = backdrop

            // 细腻轻盈的面板入场微动效
            card.alpha = 0f
            card.scaleX = 0.96f
            card.scaleY = 0.96f
            card.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(150L)
                .setInterpolator(DecelerateInterpolator())
                .start()

            // 面板打开期间实时响应后台同步与投送本机产生的数据更新
            panelCollectJob?.cancel()
            panelCollectJob = workspace.scope.launch {
                combine(
                    workspace.allClipEntries,
                    workspace.snippets,
                    workspace.clipboardConfig,
                ) { clips, snips, cfg ->
                    Triple(clips.size, snips.size, cfg)
                }.collect {
                    if (panelView === backdrop) {
                        refreshSegmentsAndItems()
                    }
                }
            }
        }
    }

    /**
     * 渲染当前选中分栏下的智能语义条目卡片列表。
     */
    private fun populateOverlayItems(
        container: LinearLayout,
        palette: OverlayPalette,
        macEntries: List<SyncClipEntry>,
        phoneEntries: List<SyncClipEntry>,
        snippetEntries: List<com.tiwei.puar.protocol.SyncSnippet>,
    ) {
        container.removeAllViews()

        when (selectedTab) {
            OverlayTab.MAC_CLIPS, OverlayTab.PHONE_CLIPS -> {
                val entries = if (selectedTab == OverlayTab.MAC_CLIPS) macEntries else phoneEntries
                if (entries.isEmpty()) {
                    val emptyText = when {
                        searchQuery.isNotBlank() -> "未找到匹配的剪贴板条目"
                        selectedTab == OverlayTab.MAC_CLIPS -> "暂无电脑同步剪贴板\n同局域网连接后自动同步电脑复制内容"
                        else -> "暂无本机剪贴板记录\n点击右上角「投送本机」可同步至电脑"
                    }
                    container.addView(buildEmptyStateView(palette, emptyText))
                    return
                }

                entries.forEach { entry ->
                    container.addView(
                        buildSemanticClipEntryView(entry, palette) {
                            // 立即收起悬浮面板，延迟 90ms 待底层应用输入框恢复焦点后执行直填或写入剪贴板
                            hidePanel()
                            workspace.scope.launch {
                                delay(90L)
                                val outcome = workspace.quickUseClipEntry(entry, preferDirectInsert = true)
                                Toast.makeText(appContext, outcome.feedbackMessage, Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                }
            }

            OverlayTab.SNIPPETS -> {
                if (!workspace.clipboardConfig.value.syncSnippets) {
                    container.addView(
                        buildEmptyStateView(
                            palette,
                            "电脑端未开启「同步常用片段」\n可在电脑端 Puar 剪贴板设置中按需开启",
                        ),
                    )
                    return
                }
                if (snippetEntries.isEmpty()) {
                    val msg = if (searchQuery.isNotBlank()) {
                        "未找到匹配的常用片段"
                    } else {
                        "暂无电脑端同步的常用片段"
                    }
                    container.addView(buildEmptyStateView(palette, msg))
                    return
                }

                snippetEntries.forEach { snip ->
                    container.addView(
                        buildSnippetCardView(
                            groupLabel = snip.groupName.ifBlank { "常用片段" },
                            snippetTitle = snip.name,
                            snippetBody = snip.text,
                            palette = palette,
                        ) {
                            hidePanel()
                            workspace.scope.launch {
                                delay(90L)
                                val outcome = workspace.quickUsePlainText(snip.text, preferDirectInsert = true)
                                Toast.makeText(appContext, outcome.feedbackMessage, Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                }
            }
        }
    }

    /**
     * 调用 `ClipContentClassifier.classify(entry)` 构建带语义色彩标签、圆角色块与 44x44dp 缩略图的精致条目卡。
     */
    private fun buildSemanticClipEntryView(
        entry: SyncClipEntry,
        palette: OverlayPalette,
        onClick: () -> Unit,
    ): View {
        val kind = ClipContentClassifier.classify(entry)
        val timeText = formatOverlayRelativeTime(entry.createdAt)
        val metaRightText = "${entry.deviceName.ifBlank { "跨端设备" }} · $timeText"

        val cardRoot = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(13)
                setColor(palette.itemSurface)
                setStroke(dp(1), palette.itemStroke)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(8)
            }
            setOnClickListener { onClick() }
        }

        when (kind) {
            is ClipSemanticKind.ColorSwatch -> {
                // 左侧真实圆角色块（含半透明棋盘格衬底）
                val swatchView = SwatchPreviewView(
                    context = appContext,
                    swatch = kind.swatch,
                    checkerBase = palette.checkerBase,
                    checkerAlt = palette.checkerAlt,
                    borderColor = withAlpha(palette.textPrimary, 0.20f),
                    cornerRadiusPx = dpF(10),
                ).apply {
                    layoutParams = LinearLayout.LayoutParams(dp(38), dp(38)).apply {
                        marginEnd = dp(11)
                    }
                }
                cardRoot.addView(swatchView)

                val textCol = LinearLayout(appContext).apply {
                    orientation = LinearLayout.VERTICAL
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                textCol.addView(
                    buildCardMetaHeaderRow(
                        badgeLabel = "颜色",
                        badgeBg = palette.purpleTint,
                        badgeInk = palette.purpleInk,
                        rightMeta = metaRightText,
                        palette = palette,
                    ),
                )
                textCol.addView(
                    TextView(appContext).apply {
                        text = "${kind.swatch.hexLabel}   ${kind.swatch.rgbLabel}"
                        setTextColor(palette.textPrimary)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(0, dp(4), 0, 0)
                    },
                )
                cardRoot.addView(textCol)
            }

            is ClipSemanticKind.WebLink -> {
                val textCol = LinearLayout(appContext).apply {
                    orientation = LinearLayout.VERTICAL
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                textCol.addView(
                    buildCardMetaHeaderRow(
                        badgeLabel = "链接 · ${kind.host}",
                        badgeBg = palette.linkTint,
                        badgeInk = palette.linkInk,
                        rightMeta = metaRightText,
                        palette = palette,
                    ),
                )
                textCol.addView(
                    TextView(appContext).apply {
                        text = kind.url
                        setTextColor(palette.linkInk)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                        maxLines = 2
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(0, dp(4), 0, 0)
                    },
                )
                cardRoot.addView(textCol)
            }

            is ClipSemanticKind.CodeSnippet -> {
                val badgeText = if (kind.languageHint == "代码") "代码" else "代码 · ${kind.languageHint}"
                val cleanPreview = stripCodeFence(entry.text.orEmpty())
                val textCol = LinearLayout(appContext).apply {
                    orientation = LinearLayout.VERTICAL
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                textCol.addView(
                    buildCardMetaHeaderRow(
                        badgeLabel = badgeText,
                        badgeBg = palette.snippetTint,
                        badgeInk = palette.snippetInk,
                        rightMeta = metaRightText,
                        palette = palette,
                    ),
                )
                textCol.addView(
                    TextView(appContext).apply {
                        text = cleanPreview
                        setTextColor(palette.textPrimary)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                        typeface = Typeface.MONOSPACE
                        maxLines = 3
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(0, dp(4), 0, 0)
                    },
                )
                cardRoot.addView(textCol)
            }

            ClipSemanticKind.Image, ClipSemanticKind.Video -> {
                val isVideo = kind == ClipSemanticKind.Video
                val sizeSuffix = entry.mediaSize?.takeIf { it > 0L }?.let {
                    " · ${PuarFormatters.formatBytes(it)}"
                }.orEmpty()
                val textCol = LinearLayout(appContext).apply {
                    orientation = LinearLayout.VERTICAL
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                textCol.addView(
                    buildCardMetaHeaderRow(
                        badgeLabel = (if (isVideo) "视频" else "图片") + sizeSuffix,
                        badgeBg = palette.imageTint,
                        badgeInk = palette.imageInk,
                        rightMeta = metaRightText,
                        palette = palette,
                    ),
                )
                textCol.addView(
                    TextView(appContext).apply {
                        text = entry.mediaFileName?.takeIf { it.isNotBlank() }
                            ?: if (isVideo) "点击写入视频到剪贴板" else "点击写入图片到剪贴板"
                        setTextColor(palette.textPrimary)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                        maxLines = 2
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(0, dp(4), 0, 0)
                    },
                )
                cardRoot.addView(textCol)

                // 右侧渲染 44x44dp 圆角缩略图 ImageView
                val thumbBitmap = decodeEntryThumbnail(entry)
                if (thumbBitmap != null) {
                    val thumbCorner = dpF(10)
                    val thumbContainer = FrameLayout(appContext).apply {
                        layoutParams = LinearLayout.LayoutParams(dp(44), dp(44)).apply {
                            marginStart = dp(10)
                        }
                        background = GradientDrawable().apply {
                            shape = GradientDrawable.RECTANGLE
                            cornerRadius = thumbCorner
                            setColor(palette.imageTint)
                            setStroke(dp(1), palette.itemStroke)
                        }
                        outlineProvider = object : ViewOutlineProvider() {
                            override fun getOutline(view: View, outline: Outline) {
                                outline.setRoundRect(0, 0, view.width, view.height, thumbCorner)
                            }
                        }
                        clipToOutline = true
                    }
                    val imageView = ImageView(appContext).apply {
                        scaleType = ImageView.ScaleType.CENTER_CROP
                        setImageBitmap(thumbBitmap)
                    }
                    thumbContainer.addView(
                        imageView,
                        FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT,
                        ),
                    )
                    cardRoot.addView(thumbContainer)
                }
            }

            ClipSemanticKind.PlainText -> {
                val textCol = LinearLayout(appContext).apply {
                    orientation = LinearLayout.VERTICAL
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                textCol.addView(
                    buildCardMetaHeaderRow(
                        badgeLabel = "文本",
                        badgeBg = palette.softAccent,
                        badgeInk = palette.inkAccent,
                        rightMeta = metaRightText,
                        palette = palette,
                    ),
                )
                textCol.addView(
                    TextView(appContext).apply {
                        text = entry.text?.takeIf { it.isNotBlank() } ?: "空白文本"
                        setTextColor(palette.textPrimary)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                        maxLines = 3
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(0, dp(4), 0, 0)
                    },
                )
                cardRoot.addView(textCol)
            }
        }

        return cardRoot
    }

    /**
     * 构建常用片段专属森绿色调条目卡片。
     */
    private fun buildSnippetCardView(
        groupLabel: String,
        snippetTitle: String,
        snippetBody: String,
        palette: OverlayPalette,
        onClick: () -> Unit,
    ): View {
        return LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(13)
                setColor(palette.itemSurface)
                setStroke(dp(1), withAlpha(palette.snippetInk, 0.24f))
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(8)
            }
            setOnClickListener { onClick() }

            val topRow = LinearLayout(appContext).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val groupBadge = TextView(appContext).apply {
                text = groupLabel
                setTextColor(palette.snippetInk)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                setPadding(dp(7), dp(2), dp(7), dp(2))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dpF(99)
                    setColor(palette.snippetTint)
                }
            }
            val nameTv = TextView(appContext).apply {
                text = snippetTitle
                setTextColor(palette.textPrimary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(dp(7), 0, 0, 0)
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }
            topRow.addView(groupBadge)
            topRow.addView(nameTv)
            addView(topRow)

            addView(
                TextView(appContext).apply {
                    text = snippetBody
                    setTextColor(palette.textSecondary)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                    maxLines = 3
                    ellipsize = TextUtils.TruncateAt.END
                    setPadding(0, dp(5), 0, 0)
                },
            )
        }
    }

    /**
     * 条目卡片顶部语义色彩胶囊与右侧来源设备/相对时间行。
     */
    private fun buildCardMetaHeaderRow(
        badgeLabel: String,
        badgeBg: Int,
        badgeInk: Int,
        rightMeta: String,
        palette: OverlayPalette,
    ): LinearLayout {
        return LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL

            val badgeTv = TextView(appContext).apply {
                text = badgeLabel
                setTextColor(badgeInk)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(dp(7), dp(2), dp(7), dp(2))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dpF(99)
                    setColor(badgeBg)
                }
            }

            val metaTv = TextView(appContext).apply {
                text = rightMeta
                setTextColor(palette.textTertiary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                gravity = Gravity.END
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(dp(8), 0, 0, 0)
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }

            addView(badgeTv)
            addView(metaTv)
        }
    }

    /**
     * 构建顶部无障碍直填绿点状态微胶囊。
     */
    private fun buildA11yStatusPill(palette: OverlayPalette, a11yActive: Boolean): LinearLayout {
        return LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(7), dp(2), dp(8), dp(2))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpF(99)
                setColor(if (a11yActive) palette.softAccent else palette.subtleFill)
            }

            val dot = View(appContext).apply {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(if (a11yActive) palette.onlineGreen else palette.textTertiary)
                }
                layoutParams = LinearLayout.LayoutParams(dp(6), dp(6)).apply {
                    marginEnd = dp(5)
                }
            }

            val label = TextView(appContext).apply {
                text = if (a11yActive) "焦点直填已就绪" else "剪贴板复制模式"
                setTextColor(if (a11yActive) palette.inkAccent else palette.textSecondary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                maxLines = 1
            }

            addView(dot)
            addView(label)
        }
    }

    /**
     * 构建温润空状态提示视图。
     */
    private fun buildEmptyStateView(palette: OverlayPalette, message: String): View {
        return LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(20), dp(42), dp(20), dp(42))

            val circleBadge = TextView(appContext).apply {
                text = "P"
                gravity = Gravity.CENTER
                setTextColor(palette.inkAccent)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(palette.softAccent)
                    setStroke(dp(1), withAlpha(palette.accent, 0.28f))
                }
                layoutParams = LinearLayout.LayoutParams(dp(44), dp(44)).apply {
                    bottomMargin = dp(10)
                }
            }

            val msgTv = TextView(appContext).apply {
                text = message
                gravity = Gravity.CENTER
                setTextColor(palette.textSecondary)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                setLineSpacing(dpF(3), 1f)
            }

            addView(circleBadge)
            addView(msgTv)
        }
    }

    /** 收起悬浮速贴面板，保留边缘悬浮球并重新启动 3 秒闲置自动贴边缩进计时。 */
    fun hidePanel() {
        panelCollectJob?.cancel()
        panelCollectJob = null
        val view = panelView ?: return
        panelView = null
        runCatching { windowManager.removeView(view) }
        if (bubbleView != null) {
            scheduleIdleDock()
        }
    }

    /** 移除悬浮速贴面板与边缘悬浮球，并彻底清理所有 Handler 延迟回调与属性动画防止泄漏。 */
    fun hideAll() {
        cancelIdleDockAndAnimators()
        panelCollectJob?.cancel()
        panelCollectJob = null
        panelView?.let { panel ->
            panelView = null
            runCatching { windowManager.removeView(panel) }
        }
        val bubble = bubbleView ?: return
        bubbleView = null
        bubbleCoreView = null
        bubbleLabelView = null
        bubbleParams = null
        isBubbleDockedPeek = false
        runCatching { windowManager.removeView(bubble) }
    }

    // ==================== 边缘吸附与闲置 3 秒自动贴边半透明缩进机制 ====================

    private fun scheduleIdleDock() {
        mainHandler.removeCallbacks(idleDockRunnable)
        mainHandler.postDelayed(idleDockRunnable, IDLE_DOCK_DELAY_MS)
    }

    private fun cancelIdleDockAndAnimators() {
        mainHandler.removeCallbacksAndMessages(null)
        edgeSnapAnimator?.cancel()
        edgeSnapAnimator = null
        dockPeekAnimator?.cancel()
        dockPeekAnimator = null
    }

    /** 拖拽松手后平滑回弹吸附至最近一侧屏幕边缘，吸附完成后启动 3000ms 闲置自动缩进计时。 */
    private fun snapBubbleToEdge(
        view: View,
        params: WindowManager.LayoutParams,
        screenWidth: Int,
        bubbleWidth: Int,
    ) {
        val snapLeft = (params.x + bubbleWidth / 2) < (screenWidth / 2)
        isBubbleOnLeftEdge = snapLeft
        val targetX = if (snapLeft) {
            dp(6)
        } else {
            (screenWidth - bubbleWidth - dp(6)).coerceAtLeast(0)
        }

        edgeSnapAnimator?.cancel()
        edgeSnapAnimator = ValueAnimator.ofInt(params.x, targetX).apply {
            duration = 190L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                params.x = anim.animatedValue as Int
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (panelView == null && bubbleView != null) {
                        scheduleIdleDock()
                    }
                }
            })
            start()
        }
    }

    /**
     * 闲置满 3 秒后执行自动贴边半透明缩进（Edge Auto-Dock & Peek）：
     * 透明度平滑降至 0.48f，胶囊向屏幕最近一侧边缘贴靠并收窄为精致微光小耳标。
     */
    private fun animateBubbleIntoDockedPeek() {
        val outer = bubbleView ?: return
        val core = bubbleCoreView ?: return
        val label = bubbleLabelView ?: return
        val params = bubbleParams ?: return
        if (isBubbleDockedPeek || panelView != null) return

        val screenWidth = appContext.resources.displayMetrics.widthPixels
        val startWidth = params.width
        val targetWidth = dp(34)
        val snapLeft = (params.x + startWidth / 2) < (screenWidth / 2)
        isBubbleOnLeftEdge = snapLeft

        val startX = params.x
        val targetX = if (snapLeft) 0 else (screenWidth - targetWidth).coerceAtLeast(0)
        val startAlpha = outer.alpha
        val targetAlpha = DOCKED_PEEK_ALPHA
        val palette = resolvePalette()

        isBubbleDockedPeek = true
        label.visibility = View.GONE
        core.setPadding(0, 0, 0, 0)
        outer.background = buildBubbleOuterGlowDrawable(palette, docked = true, onLeft = snapLeft)
        core.background = buildBubbleCoreDrawable(palette, docked = true, onLeft = snapLeft)

        dockPeekAnimator?.cancel()
        dockPeekAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                val f = anim.animatedFraction
                outer.alpha = startAlpha + (targetAlpha - startAlpha) * f
                params.width = (startWidth + (targetWidth - startWidth) * f).roundToInt()
                params.x = (startX + (targetX - startX) * f).roundToInt()
                runCatching { windowManager.updateViewLayout(outer, params) }
            }
            start()
        }
    }

    /**
     * 用户轻触或展开面板时，立即从半透明贴边缩进态恢复为 1.0f 饱满双层微光胶囊。
     */
    private fun restoreBubbleToFullInstant(screenWidth: Int) {
        val outer = bubbleView ?: return
        val core = bubbleCoreView ?: return
        val label = bubbleLabelView ?: return
        val params = bubbleParams ?: return

        val activeWidth = dp(76)
        val palette = resolvePalette()

        isBubbleDockedPeek = false
        outer.alpha = 1.0f
        label.visibility = View.VISIBLE
        core.setPadding(dp(10), 0, dp(10), 0)
        outer.background = buildBubbleOuterGlowDrawable(palette, docked = false, onLeft = isBubbleOnLeftEdge)
        core.background = buildBubbleCoreDrawable(palette, docked = false, onLeft = isBubbleOnLeftEdge)

        params.width = activeWidth
        params.x = if (isBubbleOnLeftEdge) {
            dp(6)
        } else {
            (screenWidth - activeWidth - dp(6)).coerceAtLeast(0)
        }
        runCatching { windowManager.updateViewLayout(outer, params) }
    }

    /** 刷新悬浮球双层微光配色，确保系统切换深浅色或用户切换主题色后实时同步。 */
    private fun refreshBubbleThemeColors() {
        val outer = bubbleView ?: return
        val core = bubbleCoreView ?: return
        val palette = resolvePalette()
        outer.background = buildBubbleOuterGlowDrawable(palette, docked = isBubbleDockedPeek, onLeft = isBubbleOnLeftEdge)
        core.background = buildBubbleCoreDrawable(palette, docked = isBubbleDockedPeek, onLeft = isBubbleOnLeftEdge)
    }

    private fun buildBubbleOuterGlowDrawable(
        palette: OverlayPalette,
        docked: Boolean,
        onLeft: Boolean,
    ): GradientDrawable {
        val fullR = dpF(19)
        val edgeR = dpF(4)
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            if (!docked) {
                cornerRadius = fullR
            } else if (onLeft) {
                cornerRadii = floatArrayOf(edgeR, edgeR, fullR, fullR, fullR, fullR, edgeR, edgeR)
            } else {
                cornerRadii = floatArrayOf(fullR, fullR, edgeR, edgeR, edgeR, edgeR, fullR, fullR)
            }
            setColor(withAlpha(palette.accent, if (palette.isDark) 0.25f else 0.18f))
            setStroke(dp(1), withAlpha(palette.accent, if (palette.isDark) 0.52f else 0.38f))
        }
    }

    private fun buildBubbleCoreDrawable(
        palette: OverlayPalette,
        docked: Boolean,
        onLeft: Boolean,
    ): GradientDrawable {
        val fullR = dpF(16)
        val edgeR = dpF(3)
        return GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(palette.accent, palette.accentHover),
        ).apply {
            shape = GradientDrawable.RECTANGLE
            if (!docked) {
                cornerRadius = fullR
            } else if (onLeft) {
                cornerRadii = floatArrayOf(edgeR, edgeR, fullR, fullR, fullR, fullR, edgeR, edgeR)
            } else {
                cornerRadii = floatArrayOf(fullR, fullR, edgeR, edgeR, edgeR, edgeR, fullR, fullR)
            }
            setStroke(dp(1), withAlpha(Color.WHITE, 0.28f))
        }
    }

    // ==================== 辅助解码、搜索匹配与自定义绘制小组件 ====================

    private fun matchesOverlayClipSearch(entry: SyncClipEntry, normalizedQuery: String): Boolean {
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

    /** 解码剪贴板图片或视频条目的 44x44dp 缩略图。 */
    private fun decodeEntryThumbnail(entry: SyncClipEntry): Bitmap? {
        val b64 = entry.thumbnailBase64?.takeIf { it.isNotBlank() }
        if (b64 != null) {
            val decoded = runCatching {
                val bytes = Base64.decode(b64, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            }.getOrNull()
            if (decoded != null) return decoded
        }

        // 若无内联 Base64 但本地已缓存原图片文件，按采样率轻量解码缩略图
        if (entry.kind.equals(SyncClipEntry.KIND_IMAGE, ignoreCase = true)) {
            val safeMediaId = entry.mediaId?.takeIf { PuarFormatters.isSafeMediaFileName(it) } ?: return null
            val localFile = File(workspace.clipboardMediaDir, safeMediaId)
            if (localFile.exists() && localFile.length() > 0L) {
                return runCatching {
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(localFile.absolutePath, bounds)
                    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
                    var sample = 1
                    while (bounds.outWidth / sample > 180 || bounds.outHeight / sample > 180) {
                        sample *= 2
                    }
                    BitmapFactory.decodeFile(
                        localFile.absolutePath,
                        BitmapFactory.Options().apply { inSampleSize = sample },
                    )
                }.getOrNull()
            }
        }
        return null
    }

    private fun stripCodeFence(raw: String): String {
        val trimmed = raw.trim()
        if (!trimmed.startsWith("```") || !trimmed.endsWith("```")) return trimmed
        val lines = trimmed.lines()
        return if (lines.size >= 2) {
            lines.subList(1, lines.lastIndex).joinToString("\n").ifBlank { trimmed }
        } else {
            trimmed
        }
    }

    private fun formatOverlayRelativeTime(timestampMillis: Long): String {
        if (timestampMillis <= 0L) return "刚刚"
        val diff = (System.currentTimeMillis() - timestampMillis).coerceAtLeast(0L)
        val mins = diff / 60_000L
        if (diff < 60_000L) return "刚刚"
        if (mins < 60L) return "${mins}分钟前"

        val nowCal = Calendar.getInstance()
        val clipCal = Calendar.getInstance().apply { timeInMillis = timestampMillis }
        val sameYear = nowCal.get(Calendar.YEAR) == clipCal.get(Calendar.YEAR)
        val sameDay = sameYear && nowCal.get(Calendar.DAY_OF_YEAR) == clipCal.get(Calendar.DAY_OF_YEAR)
        return when {
            sameDay -> SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(timestampMillis))
            sameYear -> SimpleDateFormat("MM-dd", Locale.getDefault()).format(Date(timestampMillis))
            else -> SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).format(Date(timestampMillis))
        }
    }

    private fun withAlpha(argb: Int, alphaFraction: Float): Int {
        val a = (alphaFraction.coerceIn(0f, 1f) * 255f).roundToInt().coerceIn(0, 255)
        return (argb and 0x00FFFFFF) or (a shl 24)
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            appContext.resources.displayMetrics,
        ).roundToInt()

    private fun dpF(value: Float): Float =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value,
            appContext.resources.displayMetrics,
        )

    private fun dpF(value: Int): Float = dpF(value.toFloat())

    /**
     * 悬浮面板专用的颜色色卡圆角棋盘格预览 View（与桌面端及 Compose 端 `HandworkCheckerboardSwatch` 1:1 对齐）。
     */
    private class SwatchPreviewView(
        context: Context,
        private val swatch: ClipColorSwatch,
        private val checkerBase: Int,
        private val checkerAlt: Int,
        borderColor: Int,
        private val cornerRadiusPx: Float,
    ) : View(context) {
        private val clipPath = Path()
        private val rect = RectF()
        private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = context.resources.displayMetrics.density * 0.9f
            color = borderColor
        }
        private val cellPx = (context.resources.displayMetrics.density * 5.5f).coerceAtLeast(4f)

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return

            rect.set(0f, 0f, w, h)
            clipPath.reset()
            clipPath.addRoundRect(rect, cornerRadiusPx, cornerRadiusPx, Path.Direction.CW)

            val checkpoint = canvas.save()
            canvas.clipPath(clipPath)

            if (swatch.hasTransparency) {
                fillPaint.color = checkerBase
                canvas.drawRect(rect, fillPaint)

                fillPaint.color = checkerAlt
                val rows = ceil(h / cellPx).toInt()
                val cols = ceil(w / cellPx).toInt()
                for (r in 0 until rows) {
                    var c = r % 2
                    while (c < cols) {
                        val left = c * cellPx
                        val top = r * cellPx
                        canvas.drawRect(left, top, left + cellPx, top + cellPx, fillPaint)
                        c += 2
                    }
                }
            }

            fillPaint.color = swatch.argbLong.toInt()
            canvas.drawRect(rect, fillPaint)
            canvas.restoreToCount(checkpoint)

            val halfStroke = borderPaint.strokeWidth / 2f
            rect.set(halfStroke, halfStroke, w - halfStroke, h - halfStroke)
            canvas.drawRoundRect(rect, cornerRadiusPx, cornerRadiusPx, borderPaint)
        }
    }

    /**
     * 轻量自绘矢量搜索放大镜图标 View，支持聚焦时平滑切换主题着色。
     */
    private class SearchMagnifierView(
        context: Context,
        initialTint: Int,
    ) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeWidth = context.resources.displayMetrics.density * 1.6f
            color = initialTint
        }

        fun setTint(color: Int) {
            if (paint.color != color) {
                paint.color = color
                invalidate()
            }
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return
            val cx = w * 0.43f
            val cy = h * 0.43f
            val radius = minOf(w, h) * 0.28f
            canvas.drawCircle(cx, cy, radius, paint)
            val handleStartX = cx + radius * 0.72f
            val handleStartY = cy + radius * 0.72f
            canvas.drawLine(handleStartX, handleStartY, w * 0.86f, h * 0.86f, paint)
        }
    }

    companion object {
        private const val IDLE_DOCK_DELAY_MS: Long = 3_000L
        private const val DOCKED_PEEK_ALPHA: Float = 0.48f

        /** 检查当前应用是否已获得悬浮窗权限。 */
        fun canDrawOverlays(context: Context): Boolean = Settings.canDrawOverlays(context)
    }
}
