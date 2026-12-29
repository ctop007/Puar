package com.tiwei.puar

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.SwapHoriz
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
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.clipboard.ClipboardTabScreen
import com.tiwei.puar.ui.components.HandworkBottomDock
import com.tiwei.puar.ui.components.HandworkDockTabSpec
import com.tiwei.puar.ui.components.HandworkTopBar
import com.tiwei.puar.ui.organizer.NotesTabScreen
import com.tiwei.puar.ui.organizer.TodoTabScreen
import com.tiwei.puar.ui.pairing.PairingAndConnectionSheet
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.PuarHandworkTheme
import com.tiwei.puar.ui.transfer.TransferTabScreen
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/**
 * Puar Android 原生旗舰客户端主界面 Activity：
 * - 统一承载「快传」「待办」「笔记」「剪贴板」四大 Handwork 模块；
 * - 实时响应 6 套桌面端同款主题色动态切换；
 * - 接收从其他应用发起的「分享到 Puar」（`ACTION_SEND` / `ACTION_SEND_MULTIPLE`）直达发送；
 * - 接收 `puardrop://pair?...` 一键授权配对；
 * - 前台恢复时自动触发同局域网无感重连与双向同步。
 */
class MainActivity : ComponentActivity() {
    private val requestedTabFlow = MutableStateFlow<Int?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val workspace = PuarApplication.from(this)
        workspace.ensureForegroundServiceIfEnabled()
        handleIncomingIntent(intent, workspace)

        setContent {
            val accentRgb by workspace.themeAccentRgb.collectAsState()
            val externalTab by requestedTabFlow.collectAsState()
            PuarHandworkTheme(accentRgb = accentRgb) {
                PuarMainRootScreen(
                    workspace = workspace,
                    requestedTab = externalTab,
                    onConsumeRequestedTab = { requestedTabFlow.value = null },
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
                requestedTabFlow.value = 0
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
                requestedTabFlow.value = 0
                val uris = extractMultipleStreamUris(incoming)
                if (uris.isNotEmpty()) {
                    workspace.enqueueUploadUris(uris)
                }
            }

            else -> {
                if (incoming.getStringExtra(EXTRA_OPEN_TAB) == "clipboard") {
                    requestedTabFlow.value = 3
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
    requestedTab: Int?,
    onConsumeRequestedTab: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val connectionState by workspace.connectionState.collectAsState()
    val outboxItems by workspace.outboxItems.collectAsState()
    val deskRecords by workspace.activeDeskRecords.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }

    var currentTab by rememberSaveable { mutableIntStateOf(0) }
    var showPairingSheet by remember { mutableStateOf(false) }
    var jumpToNoteId by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(requestedTab) {
        if (requestedTab != null) {
            currentTab = requestedTab
            onConsumeRequestedTab()
        }
    }

    LaunchedEffect(Unit) {
        workspace.toastEvents.collect { msg ->
            snackbarHostState.showSnackbar(msg)
        }
    }

    val pendingOutboxCount = outboxItems.size
    val activeTodoCount = remember(deskRecords) {
        deskRecords.count { it.kind == SyncDeskRecord.KIND_TODO && it.completed == null }
    }

    val dockTabs = remember(pendingOutboxCount, activeTodoCount) {
        listOf(
            HandworkDockTabSpec(
                title = "快传",
                icon = Icons.Outlined.SwapHoriz,
                selectedIcon = Icons.Filled.SwapHoriz,
                badgeCount = pendingOutboxCount,
            ),
            HandworkDockTabSpec(
                title = "待办",
                icon = Icons.Outlined.CheckCircle,
                selectedIcon = Icons.Filled.CheckCircle,
                badgeCount = activeTodoCount,
            ),
            HandworkDockTabSpec(
                title = "笔记",
                icon = Icons.Outlined.Description,
                selectedIcon = Icons.Filled.Description,
            ),
            HandworkDockTabSpec(
                title = "剪贴板",
                icon = Icons.Outlined.ContentPaste,
                selectedIcon = Icons.Filled.ContentPaste,
            ),
        )
    }

    val moduleTitle = when (currentTab) {
        0 -> "快传"
        1 -> "待办"
        2 -> "笔记"
        else -> "剪贴板"
    }

    Scaffold(
        containerColor = hw.canvas,
        snackbarHost = {
            SnackbarHost(hostState = snackbarHostState) { data ->
                Row(
                    modifier = Modifier
                        .padding(horizontal = 20.dp, vertical = 12.dp)
                        .shadow(4.dp, RoundedCornerShape(14.dp))
                        .clip(RoundedCornerShape(14.dp))
                        .background(hw.surfaceElevated)
                        .border(0.8.dp, hw.accent.copy(alpha = 0.35f), RoundedCornerShape(14.dp))
                        .padding(horizontal = 14.dp, vertical = 11.dp),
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
        topBar = {
            HandworkTopBar(
                moduleTitle = moduleTitle,
                connectionState = connectionState,
                onConnectionClick = { showPairingSheet = true },
            )
        },
        bottomBar = {
            HandworkBottomDock(
                tabs = dockTabs,
                selectedIndex = currentTab,
                onSelectTab = { currentTab = it },
            )
        },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        ) {
            Crossfade(
                targetState = currentTab,
                animationSpec = tween(durationMillis = 180),
                label = "puar_main_tab",
            ) { tabIdx ->
                when (tabIdx) {
                    0 -> TransferTabScreen(
                        workspace = workspace,
                        onRequestPairSheet = { showPairingSheet = true },
                    )
                    1 -> TodoTabScreen(
                        workspace = workspace,
                        onJumpToNote = { noteId ->
                            jumpToNoteId = noteId
                            currentTab = 2
                        },
                    )
                    2 -> NotesTabScreen(
                        workspace = workspace,
                        externalSelectedNoteId = jumpToNoteId,
                        onClearExternalSelection = { jumpToNoteId = null },
                    )
                    else -> ClipboardTabScreen(workspace = workspace)
                }
            }
        }
    }

    if (showPairingSheet) {
        PairingAndConnectionSheet(
            workspace = workspace,
            onDismiss = { showPairingSheet = false },
        )
    }
}
