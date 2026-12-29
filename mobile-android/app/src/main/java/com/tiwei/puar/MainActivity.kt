package com.tiwei.puar

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import com.tiwei.puar.protocol.TransferJobStatus
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.clipboard.ClipboardTabScreen
import com.tiwei.puar.ui.components.HandworkBottomDock
import com.tiwei.puar.ui.components.HandworkDockTabSpec
import com.tiwei.puar.ui.organizer.NotesTabScreen
import com.tiwei.puar.ui.organizer.TodoTabScreen
import com.tiwei.puar.ui.pairing.PairingAndConnectionSheet
import com.tiwei.puar.ui.settings.SettingsScreen
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.PuarHandworkTheme
import com.tiwei.puar.ui.transfer.TransferTabScreen
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/**
 * 外部 Intent 触发的路由动作模型。
 */
private sealed interface ExternalRouteAction {
    data class OpenTab(val tabIndex: Int) : ExternalRouteAction
    data object OpenTransferScreen : ExternalRouteAction
}

/**
 * Puar Android 原生旗舰客户端主界面 Activity：
 * - 极简 3-Tab 架构：默认首屏「笔记 (0)」、高频「待办 (1)」、「剪贴板 (2)」；
 * - 「快传」收归为全站顶栏无感入口，平时收起，收到文件或按需点击进入全屏二级快传页；
 * - 实时响应 6 套官方动态主题色与系统深浅色切换；
 * - 完整接收外部应用的「分享到 Puar」（`ACTION_SEND` / `ACTION_SEND_MULTIPLE`）、`puardrop://pair?...` 配对深链与控制中心磁贴跳转。
 */
class MainActivity : ComponentActivity() {
    private val externalRouteFlow = MutableStateFlow<ExternalRouteAction?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val workspace = PuarApplication.from(this)
        workspace.ensureForegroundServiceIfEnabled()
        handleIncomingIntent(intent, workspace)

        setContent {
            val accentRgb by workspace.themeAccentRgb.collectAsState()
            val externalRoute by externalRouteFlow.collectAsState()
            PuarHandworkTheme(accentRgb = accentRgb) {
                PuarMainRootScreen(
                    workspace = workspace,
                    externalRoute = externalRoute,
                    onConsumeExternalRoute = { externalRouteFlow.value = null },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, PuarApplication.from(this))
    }

    override fun onResume() {
        super.onResume()
        val workspace = PuarApplication.from(this)
        workspace.triggerDiscoveryAndReconnect()
    }

    private fun handleIncomingIntent(incoming: Intent?, workspace: PuarWorkspaceContainer) {
        if (incoming == null) return
        when (incoming.action) {
            Intent.ACTION_VIEW -> {
                val dataString = incoming.dataString
                if (!dataString.isNullOrBlank()) {
                    lifecycleScope.launch {
                        workspace.pairWithQrText(dataString)
                    }
                }
            }

            Intent.ACTION_SEND -> {
                externalRouteFlow.value = ExternalRouteAction.OpenTransferScreen
                val streamUri = extractSingleStreamUri(incoming)
                if (streamUri != null) {
                    workspace.enqueueUploadUris(listOf(streamUri))
                } else {
                    val sharedText = incoming.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
                    if (sharedText.isNotEmpty()) {
                        workspace.sendQuickTextToComputer(sharedText)
                    }
                }
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                externalRouteFlow.value = ExternalRouteAction.OpenTransferScreen
                val uris = extractMultipleStreamUris(incoming)
                if (uris.isNotEmpty()) {
                    workspace.enqueueUploadUris(uris)
                }
            }

            else -> {
                if (incoming.getStringExtra(EXTRA_OPEN_TAB) == "clipboard") {
                    externalRouteFlow.value = ExternalRouteAction.OpenTab(2)
                }
            }
        }
    }

    private fun extractSingleStreamUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    private fun extractMultipleStreamUris(intent: Intent): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        }
    }

    companion object {
        const val EXTRA_OPEN_TAB = "extra_open_tab"
    }
}

@Composable
private fun PuarMainRootScreen(
    workspace: PuarWorkspaceContainer,
    externalRoute: ExternalRouteAction?,
    onConsumeExternalRoute: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val outboxItems by workspace.outboxItems.collectAsState()
    val transferJobs by workspace.transferJobs.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }

    // 默认首屏：Tab 0（笔记），Tab 1（待办），Tab 2（剪贴板）
    var currentTab by rememberSaveable { mutableIntStateOf(0) }
    var showTransferScreen by rememberSaveable { mutableStateOf(false) }
    var showSettingsScreen by rememberSaveable { mutableStateOf(false) }
    var showPairingSheet by remember { mutableStateOf(false) }
    var jumpToNoteId by remember { mutableStateOf<String?>(null) }
    var isNoteDetailOpen by remember { mutableStateOf(false) }

    LaunchedEffect(externalRoute) {
        when (externalRoute) {
            is ExternalRouteAction.OpenTab -> {
                currentTab = externalRoute.tabIndex.coerceIn(0, 2)
                showSettingsScreen = false
                showTransferScreen = false
                onConsumeExternalRoute()
            }
            ExternalRouteAction.OpenTransferScreen -> {
                showSettingsScreen = false
                showTransferScreen = true
                onConsumeExternalRoute()
            }
            null -> Unit
        }
    }

    LaunchedEffect(Unit) {
        workspace.toastEvents.collect { msg ->
            snackbarHostState.showSnackbar(msg)
        }
    }

    val pendingOutboxCount = outboxItems.size
    val activeTransferJobCount = remember(transferJobs) {
        transferJobs.count {
            it.status == TransferJobStatus.RUNNING || it.status == TransferJobStatus.QUEUED
        }
    }

    // 底部精简 3 大日常内容 Tab
    val dockTabs = remember {
        listOf(
            HandworkDockTabSpec(
                title = "笔记",
                icon = Icons.Outlined.Description,
                selectedIcon = Icons.Filled.Description,
            ),
            HandworkDockTabSpec(
                title = "待办",
                icon = Icons.Outlined.CheckCircle,
                selectedIcon = Icons.Filled.CheckCircle,
            ),
            HandworkDockTabSpec(
                title = "剪贴板",
                icon = Icons.Outlined.ContentPaste,
                selectedIcon = Icons.Filled.ContentPaste,
            ),
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(hw.canvas),
    ) {
        Scaffold(
            containerColor = hw.canvas,
            contentWindowInsets = WindowInsets(0, 0, 0, 0),
            snackbarHost = {
                SnackbarHost(hostState = snackbarHostState) { data ->
                    Row(
                        modifier = Modifier
                            .padding(horizontal = 20.dp, vertical = 12.dp)
                            .shadow(if (hw.isDark) 2.dp else 5.dp, RoundedCornerShape(16.dp))
                            .clip(RoundedCornerShape(16.dp))
                            .background(hw.surfaceElevated)
                            .padding(horizontal = 15.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(hw.accent),
                        )
                        Spacer(Modifier.width(10.dp))
                        Text(
                            text = data.visuals.message,
                            color = hw.textPrimary,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            },
            bottomBar = {
                if (!(currentTab == 0 && isNoteDetailOpen)) {
                    HandworkBottomDock(
                        tabs = dockTabs,
                        selectedIndex = currentTab,
                        onSelectTab = { index ->
                            if (index != 0) isNoteDetailOpen = false
                            currentTab = index
                        },
                    )
                }
            },
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding),
            ) {
                Crossfade(
                    targetState = currentTab,
                    animationSpec = tween(durationMillis = 160),
                    label = "主模块三栏切换过渡",
                ) { tabIdx ->
                    when (tabIdx) {
                        0 -> NotesTabScreen(
                            workspace = workspace,
                            externalSelectedNoteId = jumpToNoteId,
                            onClearExternalSelection = { jumpToNoteId = null },
                            onDetailModeChanged = { opened -> isNoteDetailOpen = opened },
                            pendingTransferCount = pendingOutboxCount,
                            activeTransferJobCount = activeTransferJobCount,
                            onOpenTransfer = { showTransferScreen = true },
                            onOpenSettings = { showSettingsScreen = true },
                        )
                        1 -> TodoTabScreen(
                            workspace = workspace,
                            onJumpToNote = { noteId ->
                                jumpToNoteId = noteId
                                currentTab = 0
                            },
                            pendingTransferCount = pendingOutboxCount,
                            activeTransferJobCount = activeTransferJobCount,
                            onOpenTransfer = { showTransferScreen = true },
                            onOpenSettings = { showSettingsScreen = true },
                        )
                        else -> ClipboardTabScreen(
                            workspace = workspace,
                            pendingTransferCount = pendingOutboxCount,
                            activeTransferJobCount = activeTransferJobCount,
                            onOpenTransfer = { showTransferScreen = true },
                            onOpenSettings = { showSettingsScreen = true },
                            onRequestPairSheet = { showPairingSheet = true },
                        )
                    }
                }
            }
        }

        // 按需唤起的全屏二级「快传」页面（无底栏干扰，拦截返回键）
        AnimatedVisibility(
            visible = showTransferScreen,
            enter = fadeIn(tween(180)) + slideInHorizontally(tween(220)) { it / 5 },
            exit = fadeOut(tween(160)) + slideOutHorizontally(tween(200)) { it / 5 },
        ) {
            TransferTabScreen(
                workspace = workspace,
                onBack = { showTransferScreen = false },
                onRequestPairSheet = { showPairingSheet = true },
            )
        }

        // 统一二级「设置中心」全屏页面
        AnimatedVisibility(
            visible = showSettingsScreen,
            enter = fadeIn(tween(180)) + slideInHorizontally(tween(220)) { it / 5 },
            exit = fadeOut(tween(160)) + slideOutHorizontally(tween(200)) { it / 5 },
        ) {
            SettingsScreen(
                workspace = workspace,
                onBack = { showSettingsScreen = false },
                onOpenPairingSheet = { showPairingSheet = true },
            )
        }
    }

    // 独立「设备连接与配对」模态抽屉
    if (showPairingSheet) {
        PairingAndConnectionSheet(
            workspace = workspace,
            onDismiss = { showPairingSheet = false },
        )
    }
}
