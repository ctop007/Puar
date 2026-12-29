package com.tiwei.puar.ui.pairing

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.LinkOff
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.WifiTethering
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.QrPairPayload
import com.tiwei.puar.repository.PuarWorkspaceContainer
import com.tiwei.puar.ui.components.HandworkAccentChooser
import com.tiwei.puar.ui.components.HandworkBadge
import com.tiwei.puar.ui.components.HandworkCard
import com.tiwei.puar.ui.components.HandworkDestructiveButton
import com.tiwei.puar.ui.components.HandworkGhostIconButton
import com.tiwei.puar.ui.components.HandworkIconBadge
import com.tiwei.puar.ui.components.HandworkPrimaryButton
import com.tiwei.puar.ui.components.HandworkSecondaryButton
import com.tiwei.puar.ui.components.HandworkSectionHeader
import com.tiwei.puar.ui.components.HandworkSoftInput
import com.tiwei.puar.ui.components.HandworkStatusBanner
import com.tiwei.puar.ui.theme.HandworkTone
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.launch
import java.util.concurrent.Executors

/**
 * Puar 跨端配对中心与设备外观控制舱抽屉：
 * 1. 顶部集成 6 套桌面端同款 Handwork 主题色动态选择器与本机设备名即点即改胶囊；
 * 2. 已连接态呈现高颜值 Mac 工作舱卡片，支持全站并发同步、暂停连接与解除信任绑定；
 * 3. 未连接与发现区配备雷达同心脉冲动画、四角修饰框+往返激光线扫码取景窗、附近 Mac 6 位独立密码方格与折叠式手动连接面板。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PairingAndConnectionSheet(
    workspace: PuarWorkspaceContainer,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val connectionState by workspace.connectionState.collectAsState()
    val discoveredList by workspace.discoveredComputers.collectAsState()
    val accentRgb by workspace.themeAccentRgb.collectAsState()
    val isSyncingNotes by workspace.isSyncingNotes.collectAsState()
    val isSyncingClipboard by workspace.isSyncingClipboard.collectAsState()
    val lastSyncSummary by workspace.lastSyncSummary.collectAsState()

    var showScanner by remember { mutableStateOf(false) }
    var selectedDiscoveredId by remember { mutableStateOf<String?>(null) }
    var passcodeInput by remember { mutableStateOf("") }
    var manualExpanded by remember { mutableStateOf(false) }
    var manualAddressInput by remember { mutableStateOf("") }
    var manualPasscodeInput by remember { mutableStateOf("") }
    var qrPasteInput by remember { mutableStateOf("") }

    var currentPhoneName by remember { mutableStateOf(workspace.prefsStore.getClientName()) }
    var editingPhoneName by remember { mutableStateOf(false) }
    var draftPhoneName by remember { mutableStateOf(currentPhoneName) }

    var busyPairing by remember { mutableStateOf(false) }
    var inlineError by remember { mutableStateOf<String?>(null) }

    /** 统一发起密码或免密配对动作。 */
    fun triggerDiscoveredPair(comp: DiscoveredComputer, code: String?) {
        if (busyPairing) return
        busyPairing = true
        inlineError = null
        scope.launch {
            val res = workspace.pairWithAddressAndPasscode(
                hosts = comp.hosts,
                port = comp.port,
                passcode = code,
                expectedDeviceId = comp.deviceId,
            )
            busyPairing = false
            res.onSuccess {
                selectedDiscoveredId = null
                passcodeInput = ""
                onDismiss()
            }.onFailure { err ->
                inlineError = err.message ?: "配对失败，请核对连接密码后重试"
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = hw.canvas,
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        dragHandle = {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 12.dp, bottom = 6.dp),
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
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .imePadding()
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 抽屉顶栏标题与探测刷新/关闭操作
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "跨端互联与控制舱",
                        fontSize = 19.sp,
                        fontWeight = FontWeight.Bold,
                        color = hw.textPrimary,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "首次扫码或密码授权后，同局域网永久自动无感重连",
                        fontSize = 12.sp,
                        color = hw.textSecondary,
                    )
                }
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.Refresh,
                        contentDescription = "刷新局域网探测",
                        tint = hw.inkAccent,
                        active = true,
                        onClick = {
                            inlineError = null
                            workspace.triggerDiscoveryAndReconnect(userInitiated = true)
                        },
                    )
                    HandworkGhostIconButton(
                        icon = Icons.Outlined.Close,
                        contentDescription = "关闭控制舱",
                        onClick = onDismiss,
                    )
                }
            }

            // 一、顶部外观主题色与本机设备名控制卡
            AppearanceAndDeviceNameCard(
                accentRgb = accentRgb,
                onSelectAccentRgb = { workspace.selectThemeAccent(it) },
                currentPhoneName = currentPhoneName,
                editingPhoneName = editingPhoneName,
                draftPhoneName = draftPhoneName,
                onStartEditName = {
                    draftPhoneName = currentPhoneName
                    editingPhoneName = true
                },
                onDraftNameChange = { draftPhoneName = it.take(48) },
                onCancelEditName = {
                    draftPhoneName = currentPhoneName
                    editingPhoneName = false
                },
                onSavePhoneName = {
                    val cleaned = draftPhoneName.trim().take(48)
                    if (cleaned.isNotEmpty()) {
                        workspace.updatePhoneDisplayName(cleaned)
                        currentPhoneName = cleaned
                        draftPhoneName = cleaned
                    }
                    editingPhoneName = false
                },
            )

            // 二、当前跨端连接状态 / 已连接高颜值 Mac 工作舱卡片
            ConnectionWorkspaceStatusSection(
                state = connectionState,
                isSyncing = isSyncingNotes || isSyncingClipboard,
                lastSyncSummary = lastSyncSummary,
                onSyncAllNow = { workspace.syncAllNow() },
                onReconnect = {
                    inlineError = null
                    workspace.triggerDiscoveryAndReconnect(userInitiated = true)
                },
                onPauseToggle = { paused -> workspace.togglePauseConnection(paused) },
                onUnbind = { workspace.unbindPairedComputer() },
                onRequestScan = {
                    inlineError = null
                    showScanner = true
                },
            )

            // 三、雷达脉冲扫码头部与激光修饰线相机取景窗
            RadarAndQrScannerSection(
                isAlreadyConnected = connectionState is PuarConnectionState.Connected,
                showScanner = showScanner,
                busyPairing = busyPairing,
                onOpenScanner = {
                    inlineError = null
                    showScanner = true
                },
                onCloseScanner = { showScanner = false },
                onQrDetected = { rawQr ->
                    if (!busyPairing) {
                        busyPairing = true
                        inlineError = null
                        scope.launch {
                            val res = workspace.pairWithQrText(rawQr)
                            busyPairing = false
                            res.onSuccess {
                                showScanner = false
                                onDismiss()
                            }.onFailure { err ->
                                inlineError = err.message ?: "二维码校验失败，请重试"
                            }
                        }
                    }
                },
            )

            // 内联错误状态横幅
            AnimatedVisibility(
                visible = !inlineError.isNullOrBlank(),
                enter = fadeIn() + expandVertically(),
                exit = fadeOut() + shrinkVertically(),
            ) {
                HandworkStatusBanner(
                    message = inlineError.orEmpty(),
                    tone = HandworkTone.DANGER,
                    icon = Icons.Outlined.ErrorOutline,
                    actionTitle = "知道了",
                    onAction = { inlineError = null },
                )
            }

            // 四、附近自动嗅探到的在线 Mac 卡片列表（含 6 位数字密码方格）
            NearbyDiscoveredMacSection(
                discoveredList = discoveredList,
                connectedDeviceId = (connectionState as? PuarConnectionState.Connected)?.computer?.deviceId,
                selectedDeviceId = selectedDiscoveredId,
                passcodeInput = passcodeInput,
                busyPairing = busyPairing,
                onRefreshProbe = { workspace.triggerDiscoveryAndReconnect(userInitiated = true) },
                onClickComputer = { comp ->
                    inlineError = null
                    if (comp.requiresPasscode) {
                        if (selectedDiscoveredId == comp.deviceId) {
                            selectedDiscoveredId = null
                            passcodeInput = ""
                        } else {
                            selectedDiscoveredId = comp.deviceId
                            passcodeInput = ""
                        }
                    } else {
                        triggerDiscoveredPair(comp, null)
                    }
                },
                onPasscodeChange = { comp, nextDigits ->
                    val filtered = nextDigits.filter { it.isDigit() }.take(6)
                    val previousLen = passcodeInput.length
                    passcodeInput = filtered
                    // 输满 6 位数字自动发起配对验证
                    if (filtered.length == 6 && previousLen < 6 && !busyPairing) {
                        triggerDiscoveredPair(comp, filtered)
                    }
                },
                onConfirmPasscode = { comp ->
                    if (passcodeInput.isNotBlank()) {
                        triggerDiscoveredPair(comp, passcodeInput)
                    }
                },
                onCancelPasscode = {
                    selectedDiscoveredId = null
                    passcodeInput = ""
                },
            )

            // 五、折叠式「手动 IP / 粘贴配对链接」面板
            CollapsibleManualPairPanel(
                expanded = manualExpanded,
                onToggleExpand = { manualExpanded = !manualExpanded },
                manualAddressInput = manualAddressInput,
                onManualAddressChange = { manualAddressInput = it },
                manualPasscodeInput = manualPasscodeInput,
                onManualPasscodeChange = { manualPasscodeInput = it.filter { ch -> ch.isDigit() }.take(16) },
                qrPasteInput = qrPasteInput,
                onQrPasteChange = { qrPasteInput = it },
                busyPairing = busyPairing,
                onPasteFromClipboard = {
                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    val clipText = cm?.primaryClip
                        ?.takeIf { it.itemCount > 0 }
                        ?.getItemAt(0)
                        ?.coerceToText(context)
                        ?.toString()
                        ?.trim()
                        .orEmpty()
                    if (clipText.isNotEmpty()) {
                        qrPasteInput = clipText
                    } else {
                        workspace.postToast("系统剪贴板暂无链接内容")
                    }
                },
                onConnectManualIp = {
                    if (manualAddressInput.isNotBlank() && !busyPairing) {
                        busyPairing = true
                        inlineError = null
                        scope.launch {
                            val res = workspace.pairWithManualInput(manualAddressInput, manualPasscodeInput)
                            busyPairing = false
                            res.onSuccess { onDismiss() }
                                .onFailure { inlineError = it.message }
                        }
                    }
                },
                onRecognizeQrLink = {
                    if (qrPasteInput.isNotBlank() && !busyPairing) {
                        busyPairing = true
                        inlineError = null
                        scope.launch {
                            val res = workspace.pairWithQrText(qrPasteInput)
                            busyPairing = false
                            res.onSuccess { onDismiss() }
                                .onFailure { inlineError = it.message }
                        }
                    }
                },
            )

            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 顶部外观主题色与本机设备名称即点即改控制卡。
 */
@Composable
private fun AppearanceAndDeviceNameCard(
    accentRgb: Int,
    onSelectAccentRgb: (Int) -> Unit,
    currentPhoneName: String,
    editingPhoneName: Boolean,
    draftPhoneName: String,
    onStartEditName: () -> Unit,
    onDraftNameChange: (String) -> Unit,
    onCancelEditName: () -> Unit,
    onSavePhoneName: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val nameFocusRequester = remember { FocusRequester() }

    LaunchedEffect(editingPhoneName) {
        if (editingPhoneName) {
            runCatching { nameFocusRequester.requestFocus() }
        }
    }

    HandworkCard(
        contentPadding = PaddingValues(15.dp),
    ) {
        // 6 套桌面端同款主题色动态选择器
        HandworkAccentChooser(
            selectedRgb = accentRgb,
            onSelectRgb = onSelectAccentRgb,
        )

        HorizontalDivider(
            thickness = 0.6.dp,
            color = hw.stroke,
            modifier = Modifier.padding(vertical = 12.dp),
        )

        // 本机显示名称即点即改行
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
                modifier = Modifier.weight(1f),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.Smartphone,
                    tone = HandworkTone.ACCENT,
                    size = 34.dp,
                    cornerRadius = 10.dp,
                    iconSize = 17.dp,
                )
                Column {
                    Text(
                        text = "本机设备名称",
                        color = hw.textPrimary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        text = "在 Mac 快传与剪贴板来源中展示",
                        color = hw.textSecondary,
                        fontSize = 11.sp,
                    )
                }
            }

            if (!editingPhoneName) {
                // 清爽即点即改名称胶囊
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(hw.softAccent)
                        .border(0.8.dp, hw.accent.copy(alpha = 0.32f), CircleShape)
                        .clickable(role = Role.Button, onClick = onStartEditName)
                        .padding(horizontal = 11.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = currentPhoneName,
                        color = hw.inkAccent,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 128.dp),
                    )
                    Icon(
                        imageVector = Icons.Outlined.Edit,
                        contentDescription = "修改设备名称",
                        tint = hw.inkAccent,
                        modifier = Modifier.size(12.5.dp),
                    )
                }
            }
        }

        // 平滑展开的内联设备名编辑区
        AnimatedVisibility(
            visible = editingPhoneName,
            enter = fadeIn(tween(160)) + expandVertically(tween(180)),
            exit = fadeOut(tween(140)) + shrinkVertically(tween(160)),
        ) {
            Column {
                Spacer(Modifier.height(10.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkSoftInput(
                        value = draftPhoneName,
                        onValueChange = onDraftNameChange,
                        placeholder = "输入手机显示名称",
                        singleLine = true,
                        minHeight = 38.dp,
                        fontSize = 13.5.sp,
                        containerColor = hw.surfaceElevated,
                        focusRequester = nameFocusRequester,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { onSavePhoneName() }),
                        modifier = Modifier.weight(1f),
                    )
                    HandworkPrimaryButton(
                        text = "保存",
                        compact = true,
                        enabled = draftPhoneName.isNotBlank(),
                        onClick = onSavePhoneName,
                    )
                    HandworkSecondaryButton(
                        text = "取消",
                        compact = true,
                        onClick = onCancelEditName,
                    )
                }
            }
        }
    }
}

/**
 * 跨端连接状态卡片：
 * - 已连接态呈现柔和主题衬底的高颜值 Mac 工作舱卡片；
 * - 同时精细覆盖守候探测、握手验证、连接暂停与信任被移除状态。
 */
@Composable
private fun ConnectionWorkspaceStatusSection(
    state: PuarConnectionState,
    isSyncing: Boolean,
    lastSyncSummary: String,
    onSyncAllNow: () -> Unit,
    onReconnect: () -> Unit,
    onPauseToggle: (Boolean) -> Unit,
    onUnbind: () -> Unit,
    onRequestScan: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val pulseTransition = rememberInfiniteTransition(label = "mac_pod_pulse")
    val onlineHaloAlpha by pulseTransition.animateFloat(
        initialValue = 0.22f,
        targetValue = 0.68f,
        animationSpec = infiniteRepeatable(
            animation = tween(1350, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "mac_online_halo",
    )

    when (state) {
        is PuarConnectionState.Connected -> {
            // 高颜值 Mac 工作舱卡片（柔和主题色衬底 + 细描边）
            HandworkCard(
                elevated = true,
                containerColor = hw.softAccent.copy(alpha = if (hw.isDark) 0.56f else 0.78f),
                borderColor = hw.accent.copy(alpha = 0.42f),
                contentPadding = PaddingValues(16.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.Computer,
                        tone = HandworkTone.ACCENT,
                        size = 46.dp,
                        cornerRadius = 14.dp,
                        iconSize = 24.dp,
                    )

                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = state.computer.deviceName,
                                color = hw.textPrimary,
                                fontSize = 17.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .weight(1f)
                                    .padding(end = 8.dp),
                            )

                            // 呼吸在线绿点状态胶囊
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(hw.surface.copy(alpha = 0.90f))
                                    .border(0.8.dp, hw.onlineGreen.copy(alpha = 0.35f), CircleShape)
                                    .padding(horizontal = 8.5.dp, vertical = 3.5.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Box(
                                    modifier = Modifier.size(11.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(11.dp)
                                            .clip(CircleShape)
                                            .background(hw.onlineGreen.copy(alpha = onlineHaloAlpha * 0.42f)),
                                    )
                                    Box(
                                        modifier = Modifier
                                            .size(6.5.dp)
                                            .clip(CircleShape)
                                            .background(hw.onlineGreen),
                                    )
                                }
                                Text(
                                    text = "已在线互通",
                                    color = hw.onlineGreen,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }

                        Spacer(Modifier.height(6.dp))

                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = "${state.activeHost}:${state.activePort}",
                                color = hw.textSecondary,
                                fontSize = 12.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.Medium,
                            )
                            HandworkBadge(
                                text = state.computer.saveDirName.ifBlank { "Downloads" },
                                tone = HandworkTone.ACCENT,
                                icon = Icons.Outlined.Folder,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(11.dp))

                // 工作舱同步状态条
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(hw.surface.copy(alpha = if (hw.isDark) 0.55f else 0.72f))
                        .padding(horizontal = 11.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = "免密信任生效中 · $lastSyncSummary",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "协议 v${state.computer.syncVersion}",
                        color = hw.inkAccent,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }

                Spacer(Modifier.height(12.dp))

                // 底部三个精致动作按钮
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HandworkPrimaryButton(
                        text = "立即同步全站",
                        icon = Icons.Outlined.Sync,
                        compact = true,
                        loading = isSyncing,
                        onClick = onSyncAllNow,
                        modifier = Modifier.weight(1.24f),
                    )
                    HandworkSecondaryButton(
                        text = "暂停连接",
                        icon = Icons.Outlined.Pause,
                        compact = true,
                        onClick = { onPauseToggle(true) },
                        modifier = Modifier.weight(0.92f),
                    )
                    HandworkDestructiveButton(
                        text = "解除绑定",
                        icon = Icons.Outlined.LinkOff,
                        compact = true,
                        onClick = onUnbind,
                        modifier = Modifier.weight(0.92f),
                    )
                }
            }
        }

        is PuarConnectionState.Searching -> {
            HandworkCard(
                containerColor = hw.warningSoft.copy(alpha = if (hw.isDark) 0.52f else 0.72f),
                borderColor = hw.warning.copy(alpha = 0.35f),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.WifiTethering,
                        tone = HandworkTone.WARNING,
                        size = 42.dp,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            Text(
                                text = state.paired.deviceName,
                                color = hw.textPrimary,
                                fontSize = 15.5.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            HandworkBadge(
                                text = "同网守候中",
                                tone = HandworkTone.WARNING,
                                showDot = true,
                            )
                        }
                        Spacer(Modifier.height(3.dp))
                        Text(
                            text = state.message,
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkPrimaryButton(
                        text = "立即探测重连",
                        icon = Icons.Outlined.Refresh,
                        compact = true,
                        onClick = onReconnect,
                        modifier = Modifier.weight(1.2f),
                    )
                    HandworkSecondaryButton(
                        text = "暂停连接",
                        compact = true,
                        onClick = { onPauseToggle(true) },
                        modifier = Modifier.weight(0.9f),
                    )
                    HandworkDestructiveButton(
                        text = "解除绑定",
                        compact = true,
                        onClick = onUnbind,
                        modifier = Modifier.weight(0.9f),
                    )
                }
            }
        }

        is PuarConnectionState.Verifying -> {
            HandworkCard(
                containerColor = hw.softAccent.copy(alpha = 0.45f),
                borderColor = hw.accent.copy(alpha = 0.32f),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(40.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(hw.surface),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(20.dp),
                            strokeWidth = 2.2.dp,
                            color = hw.accent,
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            Text(
                                text = "正在握手验证 · ${state.paired.deviceName}",
                                color = hw.textPrimary,
                                fontSize = 14.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            HandworkBadge(text = "鉴权中", tone = HandworkTone.ACCENT)
                        }
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = "正在核验候选主机 ${state.candidateHost}:${state.paired.port} 信任凭证…",
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                }
            }
        }

        is PuarConnectionState.Paused -> {
            HandworkCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.Pause,
                        tone = HandworkTone.NEUTRAL,
                        size = 40.dp,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            Text(
                                text = "跨端自动连接已暂停",
                                color = hw.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            HandworkBadge(text = "已暂停", tone = HandworkTone.NEUTRAL)
                        }
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = if (state.paired != null) {
                                "已保存受信任电脑「${state.paired.deviceName}」，恢复后同网即刻无感重连"
                            } else {
                                "恢复后将自动监听同局域网在线 Mac 设备"
                            },
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkPrimaryButton(
                        text = "恢复同网自动连接",
                        icon = Icons.Outlined.PlayArrow,
                        compact = true,
                        onClick = { onPauseToggle(false) },
                        modifier = Modifier.weight(1.3f),
                    )
                    if (state.paired != null) {
                        HandworkDestructiveButton(
                            text = "解除绑定",
                            icon = Icons.Outlined.LinkOff,
                            compact = true,
                            onClick = onUnbind,
                            modifier = Modifier.weight(0.8f),
                        )
                    }
                }
            }
        }

        is PuarConnectionState.AuthRevoked -> {
            HandworkCard(
                containerColor = hw.dangerSoft.copy(alpha = if (hw.isDark) 0.52f else 0.78f),
                borderColor = hw.danger.copy(alpha = 0.36f),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.WarningAmber,
                        tone = HandworkTone.DANGER,
                        size = 42.dp,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "电脑端已移除信任：${state.previous.deviceName}",
                            color = hw.dangerInk,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Spacer(Modifier.height(3.dp))
                        Text(
                            text = state.reason,
                            color = hw.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkPrimaryButton(
                        text = "重新扫码授权",
                        icon = Icons.Outlined.QrCodeScanner,
                        compact = true,
                        onClick = onRequestScan,
                        modifier = Modifier.weight(1.2f),
                    )
                    HandworkDestructiveButton(
                        text = "清除旧记录",
                        icon = Icons.Outlined.LinkOff,
                        compact = true,
                        onClick = onUnbind,
                        modifier = Modifier.weight(0.9f),
                    )
                }
            }
        }

        PuarConnectionState.Unpaired -> {
            // 未配对状态由下方雷达脉冲头部主卡直接承接，避免重复冗余卡片
        }
    }
}

/**
 * 精致雷达同心脉冲动画头部 + 大尺寸「扫码极速绑定」主按钮 + 四角松绿取景框激光扫描相机视图。
 */
@Composable
private fun RadarAndQrScannerSection(
    isAlreadyConnected: Boolean,
    showScanner: Boolean,
    busyPairing: Boolean,
    onOpenScanner: () -> Unit,
    onCloseScanner: () -> Unit,
    onQrDetected: (String) -> Unit,
) {
    val hw = LocalHandworkColors.current

    if (showScanner) {
        HandworkCard(
            elevated = true,
            borderColor = hw.accent.copy(alpha = 0.38f),
            contentPadding = PaddingValues(15.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.QrCodeScanner,
                        tone = HandworkTone.ACCENT,
                        size = 32.dp,
                        cornerRadius = 9.dp,
                        iconSize = 17.dp,
                    )
                    Column {
                        Text(
                            text = "扫描 Mac 端快传二维码",
                            color = hw.textPrimary,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = "支持 puardrop:// 与 http:// 一码通扫",
                            color = hw.textSecondary,
                            fontSize = 11.sp,
                        )
                    }
                }
                HandworkSecondaryButton(
                    text = "收起相机",
                    compact = true,
                    onClick = onCloseScanner,
                )
            }

            Spacer(Modifier.height(12.dp))

            InlineQrCameraPreview(
                busyPairing = busyPairing,
                onQrDetected = onQrDetected,
            )
        }
    } else if (!isAlreadyConnected) {
        // 未连接态：展示完整雷达同心波纹脉冲头部 + 大尺寸高质感「扫码极速绑定」主按钮
        HandworkCard(
            elevated = true,
            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 20.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                PineRadarPulseHeader()

                Spacer(Modifier.height(12.dp))

                Text(
                    text = "一码通扫 · 同网永久无感互联",
                    color = hw.textPrimary,
                    fontSize = 16.5.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    text = "在 Mac 端打开 Puar「局域网快传」展示二维码，扫一扫即可完成首次信任绑定",
                    color = hw.textSecondary,
                    fontSize = 12.5.sp,
                    lineHeight = 18.sp,
                    textAlign = TextAlign.Center,
                )

                Spacer(Modifier.height(16.dp))

                HandworkPrimaryButton(
                    text = "扫码极速绑定",
                    icon = Icons.Outlined.QrCodeScanner,
                    loading = busyPairing,
                    onClick = onOpenScanner,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    } else {
        // 已连接态：提供清爽的扫码切换其他电脑入口
        HandworkCard(
            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 11.dp),
            onClick = onOpenScanner,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HandworkIconBadge(
                        icon = Icons.Outlined.QrCodeScanner,
                        tone = HandworkTone.ACCENT,
                        size = 34.dp,
                        cornerRadius = 10.dp,
                        iconSize = 17.dp,
                    )
                    Column {
                        Text(
                            text = "扫码切换绑定其他 Mac",
                            color = hw.textPrimary,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = "打开相机扫描另一台电脑的快传二维码",
                            color = hw.textSecondary,
                            fontSize = 11.5.sp,
                        )
                    }
                }
                HandworkSecondaryButton(
                    text = "扫码",
                    compact = true,
                    tintAccent = true,
                    onClick = onOpenScanner,
                )
            }
        }
    }
}

/**
 * Canvas 绘制的柔和松绿/主题色同心雷达脉冲波纹头部。
 */
@Composable
private fun PineRadarPulseHeader() {
    val hw = LocalHandworkColors.current
    val infiniteTransition = rememberInfiniteTransition(label = "radar_waves")
    val basePhase by infiniteTransition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 2600, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "radar_phase",
    )

    Box(
        modifier = Modifier.size(116.dp),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2f, size.height / 2f)
            val maxRadius = size.minDimension / 2f
            val minRadius = 22.dp.toPx()

            // 背景柔和径向底晕
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(hw.softAccent, hw.softAccent.copy(alpha = 0f)),
                    center = center,
                    radius = maxRadius,
                ),
                radius = maxRadius,
                center = center,
            )

            // 三层相位错开的同心脉冲扩散波纹
            val offsets = floatArrayOf(0f, 0.33f, 0.66f)
            for (phaseOffset in offsets) {
                val p = (basePhase + phaseOffset) % 1f
                val currentRadius = minRadius + (maxRadius - minRadius) * p
                val fadeAlpha = (1f - p) * (1f - p)
                drawCircle(
                    color = hw.accent.copy(alpha = 0.22f * fadeAlpha),
                    radius = currentRadius,
                    center = center,
                )
                drawCircle(
                    color = hw.accent.copy(alpha = 0.48f * fadeAlpha),
                    radius = currentRadius,
                    center = center,
                    style = Stroke(width = 1.3.dp.toPx()),
                )
            }
        }

        // 中心立体渐变雷达核心徽标
        Box(
            modifier = Modifier
                .size(48.dp)
                .shadow(if (hw.isDark) 0.dp else 4.dp, RoundedCornerShape(15.dp))
                .clip(RoundedCornerShape(15.dp))
                .background(
                    Brush.linearGradient(
                        colors = listOf(hw.accent, hw.accentHover),
                    ),
                )
                .border(1.dp, Color.White.copy(alpha = 0.26f), RoundedCornerShape(15.dp)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Outlined.QrCodeScanner,
                contentDescription = null,
                tint = hw.onAccent,
                modifier = Modifier.size(24.dp),
            )
        }
    }
}

/**
 * 附近在线 Mac 发现列表（点击需密码的 Mac 时平滑展开 6 位独立圆角数字密码方格）。
 */
@Composable
private fun NearbyDiscoveredMacSection(
    discoveredList: List<DiscoveredComputer>,
    connectedDeviceId: String?,
    selectedDeviceId: String?,
    passcodeInput: String,
    busyPairing: Boolean,
    onRefreshProbe: () -> Unit,
    onClickComputer: (DiscoveredComputer) -> Unit,
    onPasscodeChange: (DiscoveredComputer, String) -> Unit,
    onConfirmPasscode: (DiscoveredComputer) -> Unit,
    onCancelPasscode: () -> Unit,
) {
    val hw = LocalHandworkColors.current

    HandworkCard(contentPadding = PaddingValues(16.dp)) {
        HandworkSectionHeader(
            title = "附近在线的 Mac",
            count = discoveredList.size,
            subtitle = "UDP 52311 + Bonjour 双通道实时发现",
            trailing = {
                HandworkBadge(
                    text = "同网嗅探",
                    tone = HandworkTone.ACCENT,
                    showDot = true,
                )
            },
        )

        Spacer(Modifier.height(12.dp))

        if (discoveredList.isEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(hw.subtleSurface.copy(alpha = 0.65f))
                    .padding(horizontal = 12.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = "正在监听局域网广播… 请确认手机与 Mac 处于同一 Wi-Fi 且已开启快传。",
                    color = hw.textSecondary,
                    fontSize = 12.sp,
                    lineHeight = 17.sp,
                    modifier = Modifier
                        .weight(1f)
                        .padding(end = 10.dp),
                )
                HandworkSecondaryButton(
                    text = "探测",
                    compact = true,
                    onClick = onRefreshProbe,
                )
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                discoveredList.forEach { comp ->
                    val isCurrentConnected = connectedDeviceId == comp.deviceId
                    val isPasscodeOpen = selectedDeviceId == comp.deviceId

                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(13.dp))
                            .background(if (isPasscodeOpen) hw.softAccent.copy(alpha = 0.36f) else hw.surfaceElevated)
                            .border(
                                width = 0.8.dp,
                                color = if (isPasscodeOpen || isCurrentConnected) hw.accent.copy(alpha = 0.42f) else hw.stroke,
                                shape = RoundedCornerShape(13.dp),
                            )
                            .padding(12.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                modifier = Modifier
                                    .weight(1f)
                                    .padding(end = 8.dp),
                            ) {
                                HandworkIconBadge(
                                    icon = Icons.Outlined.Computer,
                                    tone = if (isCurrentConnected) HandworkTone.ACCENT else HandworkTone.INFO,
                                    size = 38.dp,
                                    cornerRadius = 11.dp,
                                    iconSize = 19.dp,
                                )
                                Column {
                                    Text(
                                        text = comp.deviceName,
                                        color = hw.textPrimary,
                                        fontSize = 14.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Spacer(Modifier.height(3.dp))
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Text(
                                            text = "${comp.host}:${comp.port}",
                                            color = hw.textSecondary,
                                            fontSize = 11.5.sp,
                                            fontFamily = FontFamily.Monospace,
                                        )
                                        HandworkBadge(
                                            text = if (comp.requiresPasscode) "需 6 位密码" else "免密开放",
                                            tone = if (comp.requiresPasscode) HandworkTone.WARNING else HandworkTone.ACCENT,
                                            icon = if (comp.requiresPasscode) Icons.Outlined.Lock else Icons.Outlined.Check,
                                        )
                                    }
                                }
                            }

                            if (isCurrentConnected) {
                                HandworkBadge(
                                    text = "已连接",
                                    tone = HandworkTone.ACCENT,
                                    showDot = true,
                                )
                            } else {
                                HandworkPrimaryButton(
                                    text = if (isPasscodeOpen) "收起" else "配对",
                                    compact = true,
                                    enabled = !busyPairing,
                                    onClick = { onClickComputer(comp) },
                                )
                            }
                        }

                        // 展开精致的 6 位独立圆角密码方格
                        AnimatedVisibility(
                            visible = isPasscodeOpen && !isCurrentConnected,
                            enter = fadeIn(tween(160)) + expandVertically(tween(180)),
                            exit = fadeOut(tween(140)) + shrinkVertically(tween(160)),
                        ) {
                            Column {
                                HorizontalDivider(
                                    thickness = 0.6.dp,
                                    color = hw.stroke,
                                    modifier = Modifier.padding(vertical = 10.dp),
                                )
                                Text(
                                    text = "输入 Mac 端 Puar 快传显示的 6 位连接密码（输满自动验证）",
                                    color = hw.textSecondary,
                                    fontSize = 11.5.sp,
                                )
                                Spacer(Modifier.height(10.dp))

                                SixDigitPasscodeGrid(
                                    value = passcodeInput,
                                    enabled = !busyPairing,
                                    onValueChange = { next -> onPasscodeChange(comp, next) },
                                    onDone = { onConfirmPasscode(comp) },
                                )

                                Spacer(Modifier.height(10.dp))
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.End,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    HandworkSecondaryButton(
                                        text = "取消",
                                        compact = true,
                                        onClick = onCancelPasscode,
                                    )
                                    Spacer(Modifier.width(8.dp))
                                    HandworkPrimaryButton(
                                        text = "确认连接",
                                        compact = true,
                                        loading = busyPairing,
                                        enabled = passcodeInput.length >= 4 && !busyPairing,
                                        onClick = { onConfirmPasscode(comp) },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * 6 位独立圆角数字密码方格：
 * - 6 个独立圆角卡片实时回显已输入数字与焦点呼吸光标；
 * - 底层铺满透明 `BasicTextField` 承接系统数字软键盘输入，点击任意方格即刻唤起数字键盘。
 */
@Composable
private fun SixDigitPasscodeGrid(
    value: String,
    enabled: Boolean,
    onValueChange: (String) -> Unit,
    onDone: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val focusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current
    val interactionSource = remember { MutableInteractionSource() }
    val isFocused by interactionSource.collectIsFocusedAsState()

    val cursorTransition = rememberInfiniteTransition(label = "passcode_cursor")
    val cursorAlpha by cursorTransition.animateFloat(
        initialValue = 0.15f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(550, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "cursor_blink",
    )

    LaunchedEffect(Unit) {
        runCatching { focusRequester.requestFocus() }
    }

    Box(
        modifier = Modifier.fillMaxWidth(),
        contentAlignment = Alignment.Center,
    ) {
        // 视觉层：6 个独立圆角密码方格
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    enabled = enabled,
                ) {
                    runCatching { focusRequester.requestFocus() }
                    keyboardController?.show()
                },
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (index in 0 until 6) {
                val digitChar = value.getOrNull(index)
                val isCurrentSlot = isFocused && (index == value.length || (value.length == 6 && index == 5))
                val isFilled = digitChar != null

                val boxBg by animateColorAsState(
                    targetValue = when {
                        isFilled -> hw.surface
                        isCurrentSlot -> hw.surface
                        else -> hw.canvas
                    },
                    animationSpec = tween(140),
                    label = "slot_bg",
                )
                val boxBorder by animateColorAsState(
                    targetValue = when {
                        isCurrentSlot -> hw.accent
                        isFilled -> hw.accent.copy(alpha = 0.55f)
                        else -> hw.stroke
                    },
                    animationSpec = tween(140),
                    label = "slot_border",
                )
                val boxShape = RoundedCornerShape(11.dp)

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(48.dp)
                        .clip(boxShape)
                        .background(boxBg)
                        .border(
                            width = if (isCurrentSlot) 1.5.dp else 0.9.dp,
                            color = boxBorder,
                            shape = boxShape,
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    if (digitChar != null) {
                        Text(
                            text = digitChar.toString(),
                            color = hw.textPrimary,
                            fontSize = 19.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace,
                        )
                    } else if (isCurrentSlot) {
                        Box(
                            modifier = Modifier
                                .width(2.dp)
                                .height(18.dp)
                                .clip(CircleShape)
                                .background(hw.accent.copy(alpha = cursorAlpha)),
                        )
                    }
                }
            }
        }

        // 输入承接层：完全透明的底层 BasicTextField
        BasicTextField(
            value = value,
            onValueChange = { raw ->
                if (enabled) {
                    onValueChange(raw.filter { it.isDigit() }.take(6))
                }
            },
            enabled = enabled,
            singleLine = true,
            interactionSource = interactionSource,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.NumberPassword,
                imeAction = ImeAction.Done,
            ),
            keyboardActions = KeyboardActions(onDone = { onDone() }),
            cursorBrush = SolidColor(Color.Transparent),
            textStyle = TextStyle(
                color = Color.Transparent,
                fontSize = 1.sp,
            ),
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .focusRequester(focusRequester),
        )
    }
}

/**
 * 折叠式「手动 IP / 粘贴配对链接」面板（默认收起，内部 100% 使用 `HandworkSoftInput`）。
 */
@Composable
private fun CollapsibleManualPairPanel(
    expanded: Boolean,
    onToggleExpand: () -> Unit,
    manualAddressInput: String,
    onManualAddressChange: (String) -> Unit,
    manualPasscodeInput: String,
    onManualPasscodeChange: (String) -> Unit,
    qrPasteInput: String,
    onQrPasteChange: (String) -> Unit,
    busyPairing: Boolean,
    onPasteFromClipboard: () -> Unit,
    onConnectManualIp: () -> Unit,
    onRecognizeQrLink: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val arrowRotation by animateFloatAsState(
        targetValue = if (expanded) 180f else 0f,
        animationSpec = tween(200),
        label = "manual_arrow_rot",
    )

    HandworkCard(contentPadding = PaddingValues(15.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .clickable(role = Role.Button, onClick = onToggleExpand)
                .padding(vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                HandworkIconBadge(
                    icon = Icons.Outlined.Dns,
                    tone = HandworkTone.NEUTRAL,
                    size = 34.dp,
                    cornerRadius = 10.dp,
                    iconSize = 17.dp,
                )
                Column {
                    Text(
                        text = "手动输入 IP / 粘贴配对链接",
                        color = hw.textPrimary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        text = "跨子网路由或相机不便时使用",
                        color = hw.textSecondary,
                        fontSize = 11.5.sp,
                    )
                }
            }
            Icon(
                imageVector = Icons.Outlined.ExpandMore,
                contentDescription = if (expanded) "收起面板" else "展开面板",
                tint = hw.textSecondary,
                modifier = Modifier
                    .size(20.dp)
                    .graphicsLayer { rotationZ = arrowRotation },
            )
        }

        AnimatedVisibility(
            visible = expanded,
            enter = fadeIn(tween(180)) + expandVertically(tween(200)),
            exit = fadeOut(tween(150)) + shrinkVertically(tween(170)),
        ) {
            Column {
                HorizontalDivider(
                    thickness = 0.6.dp,
                    color = hw.stroke,
                    modifier = Modifier.padding(vertical = 12.dp),
                )

                Text(
                    text = "通过局域网地址连接",
                    color = hw.textSecondary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                Spacer(Modifier.height(7.dp))

                HandworkSoftInput(
                    value = manualAddressInput,
                    onValueChange = onManualAddressChange,
                    placeholder = "电脑 IP 地址（例如 192.168.1.10:52310）",
                    singleLine = true,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 13.5.sp,
                    leadingContent = {
                        Icon(
                            imageVector = Icons.Outlined.Computer,
                            contentDescription = null,
                            tint = hw.textTertiary,
                            modifier = Modifier.size(16.dp),
                        )
                    },
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Uri,
                        imeAction = ImeAction.Next,
                    ),
                )

                Spacer(Modifier.height(8.dp))

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HandworkSoftInput(
                        value = manualPasscodeInput,
                        onValueChange = onManualPasscodeChange,
                        placeholder = "6 位连接密码（免密可留空）",
                        singleLine = true,
                        fontSize = 13.5.sp,
                        leadingContent = {
                            Icon(
                                imageVector = Icons.Outlined.Lock,
                                contentDescription = null,
                                tint = hw.textTertiary,
                                modifier = Modifier.size(16.dp),
                            )
                        },
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.NumberPassword,
                            imeAction = ImeAction.Done,
                        ),
                        keyboardActions = KeyboardActions(onDone = { onConnectManualIp() }),
                        modifier = Modifier.weight(1f),
                    )
                    HandworkPrimaryButton(
                        text = "连接",
                        loading = busyPairing,
                        enabled = manualAddressInput.isNotBlank() && !busyPairing,
                        onClick = onConnectManualIp,
                    )
                }

                HorizontalDivider(
                    thickness = 0.6.dp,
                    color = hw.stroke,
                    modifier = Modifier.padding(vertical = 12.dp),
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "粘贴一码通配对链接",
                        color = hw.textSecondary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(hw.subtleSurface)
                            .clickable(role = Role.Button, onClick = onPasteFromClipboard)
                            .padding(horizontal = 9.dp, vertical = 3.5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.ContentPaste,
                            contentDescription = null,
                            tint = hw.inkAccent,
                            modifier = Modifier.size(12.dp),
                        )
                        Text(
                            text = "粘贴剪贴板",
                            color = hw.inkAccent,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }

                Spacer(Modifier.height(7.dp))

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HandworkSoftInput(
                        value = qrPasteInput,
                        onValueChange = onQrPasteChange,
                        placeholder = "puardrop://pair?... 或 http://...",
                        singleLine = true,
                        fontSize = 13.sp,
                        leadingContent = {
                            Icon(
                                imageVector = Icons.Outlined.Link,
                                contentDescription = null,
                                tint = hw.textTertiary,
                                modifier = Modifier.size(16.dp),
                            )
                        },
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Uri,
                            imeAction = ImeAction.Done,
                        ),
                        keyboardActions = KeyboardActions(onDone = { onRecognizeQrLink() }),
                        modifier = Modifier.weight(1f),
                    )
                    HandworkSecondaryButton(
                        text = "识别绑定",
                        tintAccent = true,
                        loading = busyPairing,
                        enabled = qrPasteInput.isNotBlank() && !busyPairing,
                        onClick = onRecognizeQrLink,
                    )
                }
            }
        }
    }
}

/**
 * 基于 CameraX + ZXing 本地二维码实时解码取景窗（无 GMS 依赖，兼容所有国产机型），
 * 顶层叠加四角松绿圆角取景框修饰线与上下平滑往返的松绿激光扫描线动画。
 */
@Composable
private fun InlineQrCameraPreview(
    busyPairing: Boolean,
    onQrDetected: (String) -> Unit,
) {
    val hw = LocalHandworkColors.current
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED,
        )
    }
    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasCameraPermission = granted
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPermission) {
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    if (!hasCameraPermission) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(15.dp))
                .background(hw.subtleSurface)
                .border(0.8.dp, hw.stroke, RoundedCornerShape(15.dp))
                .padding(horizontal = 20.dp, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            HandworkIconBadge(
                icon = Icons.Outlined.QrCodeScanner,
                tone = HandworkTone.ACCENT,
                size = 44.dp,
            )
            Text(
                text = "需要相机权限以扫描配对二维码",
                color = hw.textPrimary,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = "二维码仅在本地实时解析，不上传任何图像数据",
                color = hw.textSecondary,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
            )
            HandworkPrimaryButton(
                text = "授予相机权限",
                compact = true,
                onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) },
            )
        }
        return
    }

    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    var triggered by remember { mutableStateOf(false) }

    // 若配对失败重置锁，允许继续扫描重拾
    LaunchedEffect(busyPairing) {
        if (!busyPairing) {
            triggered = false
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            analysisExecutor.shutdown()
        }
    }

    val laserTransition = rememberInfiniteTransition(label = "qr_laser_scan")
    val laserProgress by laserTransition.animateFloat(
        initialValue = 0.10f,
        targetValue = 0.90f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 2000, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "laser_y_progress",
    )

    val frameColor = Color(0xFF22C58B)

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(242.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(Color(0xFF0E1311)),
        contentAlignment = Alignment.Center,
    ) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { ctx ->
                val previewView = PreviewView(ctx).apply {
                    implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                }
                val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
                cameraProviderFuture.addListener({
                    val provider = runCatching { cameraProviderFuture.get() }.getOrNull() ?: return@addListener
                    val preview = Preview.Builder().build().also {
                        it.surfaceProvider = previewView.surfaceProvider
                    }
                    val reader = MultiFormatReader().apply {
                        setHints(
                            mapOf(
                                DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
                                DecodeHintType.CHARACTER_SET to "UTF-8",
                            ),
                        )
                    }
                    val analysis = ImageAnalysis.Builder()
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                        .also { imageAnalysis ->
                            imageAnalysis.setAnalyzer(analysisExecutor) { proxy ->
                                decodeQrFromImageProxy(proxy, reader)?.let { text ->
                                    if (!triggered && QrPairPayload.tryParse(text) != null) {
                                        triggered = true
                                        previewView.post { onQrDetected(text) }
                                    }
                                }
                            }
                        }

                    runCatching {
                        provider.unbindAll()
                        provider.bindToLifecycle(
                            lifecycleOwner,
                            CameraSelector.DEFAULT_BACK_CAMERA,
                            preview,
                            analysis,
                        )
                    }
                }, ContextCompat.getMainExecutor(ctx))
                previewView
            },
        )

        // 顶层叠加：四角松绿圆角取景框修饰线 + 上下往返平滑移动的松绿激光扫描线
        Canvas(modifier = Modifier.fillMaxSize()) {
            val boxSide = (size.minDimension * 0.68f).coerceAtMost(176.dp.toPx())
            val left = (size.width - boxSide) / 2f
            val top = (size.height - boxSide) / 2f - 8.dp.toPx()
            val right = left + boxSide
            val bottom = top + boxSide
            val cornerRadius = 14.dp.toPx()
            val armLen = 26.dp.toPx()
            val strokePx = 3.2.dp.toPx()

            // 取景框内极细辅助微边
            drawRoundRect(
                color = Color.White.copy(alpha = 0.18f),
                topLeft = Offset(left, top),
                size = Size(boxSide, boxSide),
                cornerRadius = CornerRadius(cornerRadius, cornerRadius),
                style = Stroke(width = 0.8.dp.toPx()),
            )

            // 绘制四个松绿圆角修饰导角框
            val cornerPath = Path().apply {
                // 左上角
                moveTo(left, top + armLen)
                lineTo(left, top + cornerRadius)
                quadraticTo(left, top, left + cornerRadius, top)
                lineTo(left + armLen, top)

                // 右上角
                moveTo(right - armLen, top)
                lineTo(right - cornerRadius, top)
                quadraticTo(right, top, right, top + cornerRadius)
                lineTo(right, top + armLen)

                // 右下角
                moveTo(right, bottom - armLen)
                lineTo(right, bottom - cornerRadius)
                quadraticTo(right, bottom, right - cornerRadius, bottom)
                lineTo(right - armLen, bottom)

                // 左下角
                moveTo(left + armLen, bottom)
                lineTo(left + cornerRadius, bottom)
                quadraticTo(left, bottom, left, bottom - cornerRadius)
                lineTo(left, bottom - armLen)
            }

            drawPath(
                path = cornerPath,
                color = frameColor,
                style = Stroke(
                    width = strokePx,
                    cap = StrokeCap.Round,
                    join = StrokeJoin.Round,
                ),
            )

            // 上下平滑往返的松绿激光扫描线与柔光幕
            val laserY = top + boxSide * laserProgress
            val laserLeft = left + 8.dp.toPx()
            val laserRight = right - 8.dp.toPx()
            val glowHeight = 18.dp.toPx()

            drawRect(
                brush = Brush.verticalGradient(
                    colors = listOf(
                        frameColor.copy(alpha = 0f),
                        frameColor.copy(alpha = 0.22f),
                        frameColor.copy(alpha = 0f),
                    ),
                    startY = laserY - glowHeight / 2f,
                    endY = laserY + glowHeight / 2f,
                ),
                topLeft = Offset(laserLeft, laserY - glowHeight / 2f),
                size = Size(laserRight - laserLeft, glowHeight),
            )

            drawLine(
                brush = Brush.horizontalGradient(
                    colors = listOf(
                        frameColor.copy(alpha = 0f),
                        frameColor,
                        Color(0xFF8FF5CE),
                        frameColor,
                        frameColor.copy(alpha = 0f),
                    ),
                    startX = laserLeft,
                    endX = laserRight,
                ),
                start = Offset(laserLeft, laserY),
                end = Offset(laserRight, laserY),
                strokeWidth = 2.4.dp.toPx(),
                cap = StrokeCap.Round,
            )
        }

        // 底部悬浮取景引导微胶囊
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 10.dp)
                .clip(CircleShape)
                .background(Color.Black.copy(alpha = 0.56f))
                .padding(horizontal = 12.dp, vertical = 5.dp),
        ) {
            Text(
                text = "将二维码置于松绿取景框内即可自动识别",
                color = Color.White.copy(alpha = 0.92f),
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
            )
        }

        // 握手配对中遮罩
        if (busyPairing) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.55f)),
                contentAlignment = Alignment.Center,
            ) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(hw.surface)
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = hw.accent,
                    )
                    Text(
                        text = "正在建立安全信任连接…",
                        color = hw.textPrimary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
        }
    }
}

/**
 * 从 CameraX 帧数据中本地解析二维码文本。
 */
private fun decodeQrFromImageProxy(image: ImageProxy, reader: MultiFormatReader): String? {
    return try {
        val plane = image.planes.firstOrNull() ?: return null
        val buffer = plane.buffer
        val bytes = ByteArray(buffer.remaining())
        buffer.get(bytes)
        val width = image.width
        val height = image.height
        val source = PlanarYUVLuminanceSource(
            bytes,
            plane.rowStride,
            height,
            0,
            0,
            width.coerceAtMost(plane.rowStride),
            height,
            false,
        )
        val bitmap = BinaryBitmap(HybridBinarizer(source))
        reader.decodeWithState(bitmap).text
    } catch (_: Exception) {
        null
    } finally {
        reader.reset()
        image.close()
    }
}
