package com.tiwei.puar

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckBox
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.clipboard.ClipboardTabScreen
import com.tiwei.puar.ui.organizer.NotesTabScreen
import com.tiwei.puar.ui.organizer.TodoTabScreen
import com.tiwei.puar.ui.pairing.PairingAndConnectionSheet
import com.tiwei.puar.ui.theme.LocalHandworkColors
import com.tiwei.puar.ui.theme.PuarHandworkTheme
import com.tiwei.puar.ui.transfer.TransferTabScreen
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/**
 * Puar Android 原生主界面 Activity：
 * - 统一承载「快传」「待办」「笔记」「剪贴板」四大模块；
 * - 接收从其他应用发起的「分享到 Puar」（`ACTION_SEND` / `ACTION_SEND_MULTIPLE`）直达发送；
 * - 接收 `puardrop://pair?...` DeepLink 一键授权配对；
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
            PuarHandworkTheme {
                val externalTab by requestedTabFlow.collectAsState()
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
        workspace.triggerDiscoveryAndReconnect(forceProbe = false)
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

private data class NavTabSpec(
    val title: String,
    val icon: ImageVector,
)

@Composable
private fun PuarMainRootScreen(
    workspace: PuarWorkspaceContainer,
    requestedTab: Int?,
    onConsumeRequestedTab: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val connectionState by workspace.connectionState.collectAsState()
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

    val tabs = remember {
        listOf(
            NavTabSpec("快传", Icons.Outlined.SwapHoriz),
            NavTabSpec("待办", Icons.Outlined.CheckBox),
            NavTabSpec("笔记", Icons.Outlined.Description),
            NavTabSpec("剪贴板", Icons.Outlined.ContentPaste),
        )
    }

    Scaffold(
        containerColor = hw.canvasBackground,
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            HandworkTopConnectionBar(
                connectionState = connectionState,
                onClick = { showPairingSheet = true },
            )
        },
        bottomBar = {
            NavigationBar(
                containerColor = hw.cardSurface,
                tonalElevation = 0.dp,
            ) {
                tabs.forEachIndexed { index, spec ->
                    NavigationBarItem(
                        selected = currentTab == index,
                        onClick = { currentTab = index },
                        icon = { Icon(spec.icon, contentDescription = spec.title) },
                        label = { Text(spec.title, fontWeight = if (currentTab == index) FontWeight.Bold else FontWeight.Normal) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = hw.pineAccent,
                            selectedTextColor = hw.pineAccent,
                            indicatorColor = hw.pineSoft,
                            unselectedIconColor = hw.inkSecondary,
                            unselectedTextColor = hw.inkSecondary,
                        ),
                    )
                }
            }
        },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        ) {
            Crossfade(targetState = currentTab, label = "puar_main_tab") { tabIdx ->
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

@Composable
private fun HandworkTopConnectionBar(
    connectionState: PuarConnectionState,
    onClick: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val (dotColor, statusTitle, statusAction) = when (connectionState) {
        is PuarConnectionState.Connected ->
            Triple(hw.onlineGreen, "已连接 · ${connectionState.computer.deviceName}", "同网互通")
        is PuarConnectionState.Verifying ->
            Triple(hw.warningAmber, "正在连接 ${connectionState.paired.deviceName}…", "验证中")
        is PuarConnectionState.Searching ->
            Triple(hw.warningAmber, "守候 ${connectionState.paired.deviceName}", "自动重连")
        is PuarConnectionState.AuthRevoked ->
            Triple(hw.dangerRed, "凭证已失效 · 请重新配对", "去绑定")
        is PuarConnectionState.Paused ->
            Triple(hw.inkSecondary, "跨端自动连接已暂停", "点击恢复")
        PuarConnectionState.Unpaired ->
            Triple(hw.inkSecondary, "未配对 Mac 电脑", "扫码连接")
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(hw.canvasBackground)
            .statusBarsPadding()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(hw.pineAccent),
                contentAlignment = Alignment.Center,
            ) {
                Text("P", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
            }
            Spacer(Modifier.width(10.dp))
            Text("Puar", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = hw.inkPrimary)
        }

        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(20.dp))
                .background(hw.cardSurface)
                .border(1.dp, hw.cardBorder, RoundedCornerShape(20.dp))
                .clickable { onClick() }
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Spacer(Modifier.width(7.dp))
            Text(
                text = statusTitle,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Medium,
                color = hw.inkPrimary,
            )
            Spacer(Modifier.width(6.dp))
            Text(
                text = statusAction,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = hw.pineAccent,
            )
        }
    }
}
