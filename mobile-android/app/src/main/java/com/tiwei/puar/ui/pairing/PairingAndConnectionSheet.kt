package com.tiwei.puar.ui.pairing

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.LinkOff
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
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
import com.tiwei.puar.ui.theme.HandworkCard
import com.tiwei.puar.ui.theme.HandworkPillBadge
import com.tiwei.puar.ui.theme.LocalHandworkColors
import kotlinx.coroutines.launch
import java.util.concurrent.Executors

/**
 * 跨端连接与首次配对底部抽屉：
 * - 支持相机一码通扫二维码（兼容 `puardrop://pair?...` 与 `http://host:port/?...`）；
 * - 支持自动列出同局域网 UDP 52311 / Bonjour 发现的在线 Mac，输入 6 位密码（或免密）一键连接；
 * - 支持手动输入 IP 地址与管理本机显示名称、暂停/解除信任绑定。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PairingAndConnectionSheet(
    workspace: PuarWorkspaceContainer,
    onDismiss: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    val scope = rememberCoroutineScope()
    val connectionState by workspace.connectionState.collectAsState()
    val discoveredList by workspace.discoveredComputers.collectAsState()

    var showScanner by remember { mutableStateOf(false) }
    var selectedDiscovered by remember { mutableStateOf<DiscoveredComputer?>(null) }
    var passcodeInput by remember { mutableStateOf("") }
    var manualAddressInput by remember { mutableStateOf("") }
    var manualPasscodeInput by remember { mutableStateOf("") }
    var qrPasteInput by remember { mutableStateOf("") }
    var phoneNameInput by remember { mutableStateOf(workspace.prefsStore.getClientName()) }
    var busyPairing by remember { mutableStateOf(false) }
    var inlineError by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = hw.canvasBackground,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column {
                    Text(
                        text = "跨端互联与自动重连",
                        fontSize = 19.sp,
                        fontWeight = FontWeight.Bold,
                        color = hw.inkPrimary,
                    )
                    Text(
                        text = "首次扫码或密码授权后，同一局域网永久自动无感连接",
                        fontSize = 12.sp,
                        color = hw.inkSecondary,
                    )
                }
                IconButton(onClick = { workspace.triggerDiscoveryAndReconnect() }) {
                    Icon(Icons.Outlined.Refresh, contentDescription = "刷新局域网探测", tint = hw.pineAccent)
                }
            }

            // 当前已绑定电脑状态卡片
            CurrentConnectionCard(
                state = connectionState,
                onReconnect = { workspace.triggerDiscoveryAndReconnect() },
                onPauseToggle = { paused -> workspace.togglePauseConnection(paused) },
                onUnbind = { workspace.unbindPairedComputer() },
            )

            // 扫码配对区
            if (showScanner) {
                HandworkCard {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("对准电脑端 Puar 快传二维码", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                        TextButton(onClick = { showScanner = false }) {
                            Text("收起相机")
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    InlineQrCameraPreview(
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
                                        inlineError = err.message
                                    }
                                }
                            }
                        },
                    )
                }
            } else {
                Button(
                    onClick = {
                        inlineError = null
                        showScanner = true
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                ) {
                    Icon(Icons.Outlined.QrCodeScanner, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("扫描电脑端二维码一键绑定")
                }
            }

            if (inlineError != null) {
                Text(
                    text = inlineError.orEmpty(),
                    color = hw.dangerRed,
                    fontSize = 12.5.sp,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }

            // 局域网自动嗅探到的附近 Mac 列表
            HandworkCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("附近在线的 Mac 电脑", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                    HandworkPillBadge(text = "UDP 52311 + mDNS")
                }
                Spacer(Modifier.height(10.dp))
                if (discoveredList.isEmpty()) {
                    Text(
                        text = "正在监听同局域网广播… 请确保电脑已开启 Puar「局域网快传」且处于同一 Wi-Fi。",
                        fontSize = 12.5.sp,
                        color = hw.inkSecondary,
                    )
                } else {
                    discoveredList.forEachIndexed { idx, comp ->
                        if (idx > 0) {
                            HorizontalDivider(
                                modifier = Modifier.padding(vertical = 8.dp),
                                color = hw.cardBorder,
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(
                                    Icons.Outlined.Computer,
                                    contentDescription = null,
                                    tint = hw.pineAccent,
                                    modifier = Modifier.size(22.dp),
                                )
                                Spacer(Modifier.width(10.dp))
                                Column {
                                    Text(comp.deviceName, fontWeight = FontWeight.Medium, color = hw.inkPrimary)
                                    Text(
                                        "${comp.host}:${comp.port}" + if (comp.requiresPasscode) " · 需 6 位密码" else " · 开放连接",
                                        fontSize = 11.5.sp,
                                        color = hw.inkSecondary,
                                    )
                                }
                            }
                            FilledTonalButton(
                                onClick = {
                                    if (comp.requiresPasscode) {
                                        selectedDiscovered = comp
                                        passcodeInput = ""
                                    } else {
                                        busyPairing = true
                                        inlineError = null
                                        scope.launch {
                                            val res = workspace.pairWithAddressAndPasscode(
                                                hosts = comp.hosts,
                                                port = comp.port,
                                                passcode = null,
                                                expectedDeviceId = comp.deviceId,
                                            )
                                            busyPairing = false
                                            res.onSuccess { onDismiss() }
                                                .onFailure { inlineError = it.message }
                                        }
                                    }
                                },
                                enabled = !busyPairing,
                            ) {
                                Text("配对")
                            }
                        }

                        if (selectedDiscovered?.deviceId == comp.deviceId) {
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                OutlinedTextField(
                                    value = passcodeInput,
                                    onValueChange = { passcodeInput = it.filter { ch -> ch.isDigit() }.take(16) },
                                    label = { Text("输入电脑端 6 位连接密码") },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                                    modifier = Modifier.weight(1f),
                                )
                                Button(
                                    enabled = passcodeInput.length >= 4 && !busyPairing,
                                    onClick = {
                                        busyPairing = true
                                        inlineError = null
                                        scope.launch {
                                            val res = workspace.pairWithAddressAndPasscode(
                                                hosts = comp.hosts,
                                                port = comp.port,
                                                passcode = passcodeInput,
                                                expectedDeviceId = comp.deviceId,
                                            )
                                            busyPairing = false
                                            res.onSuccess { onDismiss() }
                                                .onFailure { inlineError = it.message }
                                        }
                                    },
                                ) {
                                    if (busyPairing) {
                                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                                    } else {
                                        Text("确认")
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 手动输入 IP / 粘贴配对链接
            HandworkCard {
                Text("手动输入电脑 IP 或配对链接", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = manualAddressInput,
                    onValueChange = { manualAddressInput = it },
                    label = { Text("电脑 IP 地址（例如 192.168.1.10:52310）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(8.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = manualPasscodeInput,
                        onValueChange = { manualPasscodeInput = it.take(16) },
                        label = { Text("6 位密码（未设可留空）") },
                        singleLine = true,
                        leadingIcon = { Icon(Icons.Outlined.Lock, contentDescription = null, modifier = Modifier.size(18.dp)) },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                        modifier = Modifier.weight(1f),
                    )
                    Button(
                        enabled = manualAddressInput.isNotBlank() && !busyPairing,
                        onClick = {
                            busyPairing = true
                            inlineError = null
                            scope.launch {
                                val res = workspace.pairWithManualInput(manualAddressInput, manualPasscodeInput)
                                busyPairing = false
                                res.onSuccess { onDismiss() }
                                    .onFailure { inlineError = it.message }
                            }
                        },
                    ) {
                        Text("连接")
                    }
                }

                Spacer(Modifier.height(10.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = qrPasteInput,
                        onValueChange = { qrPasteInput = it },
                        label = { Text("或粘贴二维码链接（puardrop:// 或 http://）") },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedButton(
                        enabled = qrPasteInput.isNotBlank() && !busyPairing,
                        onClick = {
                            busyPairing = true
                            inlineError = null
                            scope.launch {
                                val res = workspace.pairWithQrText(qrPasteInput)
                                busyPairing = false
                                res.onSuccess { onDismiss() }
                                    .onFailure { inlineError = it.message }
                            }
                        },
                    ) {
                        Text("识别")
                    }
                }
            }

            // 本机设备名称设置
            HandworkCard {
                Text("手机显示名称", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                Spacer(Modifier.height(6.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = phoneNameInput,
                        onValueChange = { phoneNameInput = it.take(48) },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                    )
                    FilledTonalButton(
                        onClick = { workspace.updatePhoneDisplayName(phoneNameInput) },
                    ) {
                        Text("保存")
                    }
                }
            }

            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun CurrentConnectionCard(
    state: PuarConnectionState,
    onReconnect: () -> Unit,
    onPauseToggle: (Boolean) -> Unit,
    onUnbind: () -> Unit,
) {
    val hw = LocalHandworkColors.current
    HandworkCard(
        containerColor = when (state) {
            is PuarConnectionState.Connected -> hw.pineSoft
            else -> hw.cardSurface
        },
    ) {
        when (state) {
            is PuarConnectionState.Connected -> {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        HandworkPillBadge(
                            text = "已自动连接 · 免密信任生效中",
                            backgroundColor = hw.pineAccent,
                            contentColor = Color.White,
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(state.computer.deviceName, fontWeight = FontWeight.Bold, fontSize = 17.sp, color = hw.inkPrimary)
                        Text(
                            "地址 ${state.activeHost}:${state.activePort} · 保存目录 ${state.computer.saveDirName}",
                            fontSize = 12.sp,
                            color = hw.inkSecondary,
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { onPauseToggle(true) }) {
                        Text("暂停连接")
                    }
                    TextButton(onClick = onUnbind) {
                        Icon(Icons.Outlined.LinkOff, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("解除绑定", color = hw.dangerRed)
                    }
                }
            }

            is PuarConnectionState.Searching -> {
                Text("已绑定：${state.paired.deviceName}", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                Text(state.message, fontSize = 12.sp, color = hw.inkSecondary)
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilledTonalButton(onClick = onReconnect) { Text("立即重连") }
                    TextButton(onClick = onUnbind) { Text("解除绑定", color = hw.dangerRed) }
                }
            }

            is PuarConnectionState.Verifying -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text("正在与 ${state.paired.deviceName} (${state.candidateHost}) 握手验证…", fontSize = 13.sp)
                }
            }

            is PuarConnectionState.AuthRevoked -> {
                Text("信任已被电脑端移除：${state.previous.deviceName}", fontWeight = FontWeight.Bold, color = hw.dangerRed)
                Text(state.reason, fontSize = 12.sp, color = hw.inkSecondary)
                Spacer(Modifier.height(8.dp))
                TextButton(onClick = onUnbind) { Text("清除旧记录并重新配对") }
            }

            is PuarConnectionState.Paused -> {
                Text("已暂停自动连接", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                Spacer(Modifier.height(8.dp))
                Button(onClick = { onPauseToggle(false) }) { Text("恢复同网自动连接") }
            }

            PuarConnectionState.Unpaired -> {
                Text("尚未绑定电脑", fontWeight = FontWeight.SemiBold, color = hw.inkPrimary)
                Text("请使用下方相机扫描电脑端 Puar 二维码，或选择附近在线的 Mac 完成首次授权。", fontSize = 12.5.sp, color = hw.inkSecondary)
            }
        }
    }
}

/**
 * 基于 CameraX + ZXing 本地解码的二维码实时预览组件（无需 Google Play Services）。
 */
@Composable
private fun InlineQrCameraPreview(
    onQrDetected: (String) -> Unit,
) {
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
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(180.dp)
                .clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center,
        ) {
            Button(onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) }) {
                Text("授予相机权限以扫描二维码")
            }
        }
        return
    }

    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    var triggered by remember { mutableStateOf(false) }

    DisposableEffect(Unit) {
        onDispose {
            analysisExecutor.shutdown()
        }
    }

    AndroidView(
        modifier = Modifier
            .fillMaxWidth()
            .height(220.dp)
            .clip(RoundedCornerShape(14.dp)),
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
}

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
