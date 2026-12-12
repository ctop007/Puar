package com.tiwei.puarDrop

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.edit
import androidx.core.net.toUri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * 提供 Wi-Fi 组播/广播锁、前台保活服务控制、应用内 APK 安装升级、设备名称及系统分享文件接收能力。
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_POST_NOTIFICATIONS = 5231
        // 分享文件处理与 Activity 生命周期分离，完成后只在主线程转交给当前页面。
        private val shareWorker = Executors.newSingleThreadExecutor()
        private val pendingSharedFiles = mutableListOf<Map<String, String>>()
        private var shareConsumer: MethodChannel? = null
    }

    private val channelName = "com.tiwei.puarDrop/native"
    private var methodChannel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private val notificationRequests = mutableListOf<MethodChannel.Result>()
    private data class UpdateFile(val file: File, val size: Long = file.length(), val modified: Long = file.lastModified())
    private var verifiedUpdate: UpdateFile? = null
    private var verificationId = 0
    private val onTransferInterrupted: (String) -> Unit = { reason ->
        methodChannel?.invokeMethod("onTransferServiceStopped", reason)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel
        TransferForegroundService.onInterrupted = onTransferInterrupted
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    acquireMulticastLock()
                    result.success(true)
                }
                "releaseMulticastLock" -> {
                    releaseMulticastLock()
                    result.success(true)
                }
                "deviceDisplayName" -> {
                    val model = Build.MODEL?.trim().orEmpty()
                    val brand = Build.BRAND?.trim().orEmpty()
                    val display = when {
                        model.isEmpty() -> "Android 手机"
                        brand.isNotEmpty() && !model.startsWith(brand, ignoreCase = true) -> "$brand $model"
                        else -> model
                    }
                    result.success(display)
                }
                "getAppVersion" -> {
                    try {
                        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pkgInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pkgInfo.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                "versionCode" to versionCode
                            )
                        )
                    } catch (e: Throwable) {
                        result.error("VERSION_ERROR", e.message, null)
                    }
                }
                "requestNotificationPermission" -> {
                    requestNotificationPermissionIfNeeded(call.argument<Boolean>("explicit") == true, result)
                }
                "startForegroundService" -> {
                    TransferForegroundService.start(this) { started -> result.success(started) }
                }
                "updateForegroundService" -> {
                    TransferForegroundService.update(
                        incoming = call.argument<Boolean>("incoming") == true,
                        progress = call.argument<Int>("progress") ?: 0,
                        speed = call.argument<String>("speed").orEmpty()
                    )
                    result.success(true)
                }
                "stopForegroundService" -> {
                    TransferForegroundService.stop()
                    result.success(true)
                }
                "getTransferServiceState" -> {
                    result.success(mapOf(
                        "running" to TransferForegroundService.isRunning,
                        "notifications" to TransferForegroundService.canNotify(this)
                    ))
                }
                "canInstallApk" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "openAppSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:$packageName".toUri()))
                        result.success(true)
                    } catch (_: RuntimeException) {
                        result.success(false)
                    }
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            "package:$packageName".toUri()
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                        } catch (_: RuntimeException) {
                            return@setMethodCallHandler result.error("INSTALL_SETTINGS", "请在系统设置中允许 Puar 快传安装应用", null)
                        }
                    }
                    result.success(true)
                }
                "verifyApk" -> {
                    val id = ++verificationId
                    verifiedUpdate = null
                    val apkPath = call.argument<String>("apkPath").orEmpty()
                    if (apkPath.isEmpty()) {
                        result.error("INVALID_ARGS", "缺少 APK 文件路径", null)
                    } else {
                        Thread {
                            val verified = runCatching {
                                val snapshot = UpdateFile(File(apkPath).canonicalFile)
                                verifyUpdate(snapshot.file)
                                snapshot
                            }
                            runOnUiThread {
                                if (id != verificationId || isFinishing || isDestroyed || !hasWindowFocus()) {
                                    result.error("INSTALL_PAUSED", "返回快传后点「立即安装」继续", null)
                                } else if (verified.isFailure) {
                                    val reason = verified.exceptionOrNull()
                                    result.error("APK_INVALID", if (reason is IllegalArgumentException) reason.message
                                        else "无法校验安装包，请重新下载", null)
                                } else {
                                    verifiedUpdate = verified.getOrThrow()
                                    result.success(true)
                                }
                            }
                        }.start()
                    }
                }
                "installApk" -> {
                    // 耗时校验结束后由仍在前台的更新弹窗发起。每次核验只接受一次安装请求。
                    val verified = verifiedUpdate
                    verifiedUpdate = null
                    val apkPath = call.argument<String>("apkPath").orEmpty()
                    val current = runCatching { UpdateFile(File(apkPath).canonicalFile) }.getOrNull()
                    if (verified == null || verified != current) {
                        result.error("APK_INVALID", "安装包已更改，请重新下载", null)
                    } else if (isFinishing || isDestroyed || !hasWindowFocus()) {
                        result.error("INSTALL_PAUSED", "返回快传后点「立即安装」继续", null)
                    } else {
                        try {
                            installApkFile(verified.file)
                            result.success(true)
                        } catch (_: RuntimeException) {
                            result.error("INSTALL_FAILED", "无法打开系统安装器，请检查安装权限", null)
                        }
                    }
                }
                "getUpdateCacheDir" -> {
                    result.success(cacheDir.absolutePath)
                }
                "takePendingSharedFiles" -> {
                    // Dart 先安装监听，再领取冷启动文件；此前即使通道存在也不主动推送。
                    shareConsumer = channel
                    val items = pendingSharedFiles.toList()
                    pendingSharedFiles.clear()
                    result.success(items)
                }
                "saveToDownloads" -> {
                    val sourcePath = call.argument<String>("sourcePath").orEmpty()
                    val fileName = call.argument<String>("fileName").orEmpty()
                    if (sourcePath.isEmpty() || fileName.isEmpty()) {
                        result.error("INVALID_ARGS", "缺少源文件路径或文件名", null)
                    } else {
                        Thread {
                            try {
                                val savedLabel = saveFileToDownloads(File(sourcePath), fileName)
                                runOnUiThread { result.success(savedLabel) }
                            } catch (e: Throwable) {
                                runOnUiThread { result.error("SAVE_FAILED", e.message ?: "保存失败", null) }
                            }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        if (shareConsumer === methodChannel) shareConsumer = null
        if (TransferForegroundService.onInterrupted === onTransferInterrupted) {
            TransferForegroundService.onInterrupted = null
        }
        completeNotificationRequests(false)
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        releaseMulticastLock()
        if (isFinishing) {
            TransferForegroundService.stop()
        }
        super.onDestroy()
    }

    private fun requestNotificationPermissionIfNeeded(explicit: Boolean, result: MethodChannel.Result) {
        if (TransferForegroundService.canNotify(this)) return result.success(true)
        if (notificationRequests.isNotEmpty()) {
            notificationRequests.add(result)
            return
        }
        if (isFinishing || isDestroyed || !hasWindowFocus()) return result.success(false)

        // 仅在首次真实传输时自动询问一次。之后只响应设置页的主动操作。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val permission = Manifest.permission.POST_NOTIFICATIONS
            val prefs = getPreferences(MODE_PRIVATE)
            val asked = prefs.getBoolean("notification_requested", false)
            val canAsk = !asked || (explicit && ActivityCompat.shouldShowRequestPermissionRationale(this, permission))
            if (canAsk && ContextCompat.checkSelfPermission(this, permission) != PackageManager.PERMISSION_GRANTED) {
                notificationRequests.add(result)
                try {
                    ActivityCompat.requestPermissions(this, arrayOf(permission), REQ_POST_NOTIFICATIONS)
                    prefs.edit { putBoolean("notification_requested", true) }
                } catch (_: RuntimeException) {
                    completeNotificationRequests(false)
                }
                return
            }
        }
        if (explicit) {
            val settings = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = if (NotificationManagerCompat.from(this).areNotificationsEnabled()) {
                    Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, TransferForegroundService.CHANNEL_ID)
                } else {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                }
                intent.putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:$packageName".toUri())
            }
            try {
                startActivity(settings)
            } catch (_: RuntimeException) {
                return result.error("NOTIFICATION_SETTINGS", "请前往系统设置打开通知", null)
            }
        }
        result.success(false)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            completeNotificationRequests(
                grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED &&
                    TransferForegroundService.canNotify(this)
            )
        }
    }

    private fun completeNotificationRequests(enabled: Boolean) {
        val pending = notificationRequests.toList()
        notificationRequests.clear()
        pending.forEach { it.success(enabled) }
    }

    /** 在工作线程校验本应用的更新，不把其他应用或不同签名的文件交给安装器。 */
    @Suppress("DEPRECATION")
    private fun verifyUpdate(file: File) {
        require(file.isFile && file.length() > 0L && file.extension.equals("apk", ignoreCase = true) &&
                file.canonicalFile.parentFile == File(cacheDir, "updates").canonicalFile) {
            "安装包不存在或已损坏，请重新下载"
        }
        val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
        val flags = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val next = requireNotNull(packageManager.getPackageArchiveInfo(file.path, flags)) { "无法读取安装包，请重新下载" }
        val current = packageManager.getPackageInfo(packageName, flags)
        require(next.packageName == packageName) { "安装包与当前应用不匹配" }
        val newer = if (modern) next.longVersionCode > current.longVersionCode else next.versionCode > current.versionCode
        require(newer) { "安装包版本未高于当前版本，请重新检查更新" }
        val sameSigner = if (modern) {
            val installed = requireNotNull(current.signingInfo) { "无法获取应用签名" }
            val update = requireNotNull(next.signingInfo) { "无法核实安装包签名" }
            if (installed.hasMultipleSigners() || update.hasMultipleSigners()) {
                val signers = installed.apkContentsSigners.orEmpty().toSet()
                signers.isNotEmpty() && signers == update.apkContentsSigners.orEmpty().toSet()
            } else {
                val active = installed.signingCertificateHistory?.lastOrNull()
                active != null && update.signingCertificateHistory?.contains(active) == true
            }
        } else {
            val signers = current.signatures.orEmpty().toSet()
            signers.isNotEmpty() && signers == next.signatures.orEmpty().toSet()
        }
        require(sameSigner) { "签名与当前安装的版本不一致，已停止更新" }
    }

    private fun installApkFile(apkFile: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifi?.createMulticastLock("puar_drop_udp")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Throwable) {
        }
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        val uris = mutableListOf<Uri>()
        when (action) {
            Intent.ACTION_SEND -> {
                val uri = extractStreamUri(intent)
                if (uri != null) uris.add(uri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                uris.addAll(extractStreamUris(intent))
            }
            else -> return
        }
        if (uris.isEmpty()) return

        intent.removeExtra(Intent.EXTRA_STREAM)
        val distinct = uris.distinct()
        shareWorker.execute {
            val copied = distinct.mapNotNull(::copyUriToShareCache)
            runOnUiThread {
                val failed = distinct.size - copied.size
                if (failed > 0) {
                    Toast.makeText(applicationContext, "$failed 个文件无法读取，请重新选择", Toast.LENGTH_SHORT).show()
                }
                if (copied.isEmpty()) return@runOnUiThread
                val channel = shareConsumer
                if (channel == null) pendingSharedFiles.addAll(copied)
                else channel.invokeMethod("onSharedFiles", copied)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun extractStreamUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    @Suppress("DEPRECATION")
    private fun extractStreamUris(intent: Intent): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: emptyList()
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
        }
    }

    private fun copyUriToShareCache(uri: Uri): Map<String, String>? {
        var partial: File? = null
        return try {
            val name = runCatching { resolveDisplayName(uri) }.getOrNull() ?: "shared_${System.currentTimeMillis()}"
            val shareDir = File(cacheDir, "puar_shared")
            if (!shareDir.exists()) shareDir.mkdirs()
            val target = File.createTempFile("share_", ".tmp", shareDir)
            partial = target
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            } ?: throw IllegalStateException("无法读取分享文件")
            mapOf("path" to target.absolutePath, "name" to name)
        } catch (_: Exception) {
            partial?.delete()
            null
        }
    }

    private fun resolveDisplayName(uri: Uri, fallback: String? = uri.lastPathSegment): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val value = cursor.getString(index)
                    if (!value.isNullOrBlank()) return value
                }
            }
        }
        return fallback
    }

    /**
     * 将电脑传来的文件保存到手机系统「下载/PuarDrop」目录（Android 10+ 通过 MediaStore 免权限写入）。
     */
    private fun saveFileToDownloads(source: File, rawFileName: String): String {
        val safeName = rawFileName.replace(Regex("[/\\\\:*?\"<>|]"), "_").ifBlank { "file_${System.currentTimeMillis()}" }
        require(safeName != "." && safeName != "..") { "文件名无效" }
        val ext = safeName.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/PuarDrop")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法写入系统下载目录")
            try {
                contentResolver.openOutputStream(uri)?.use { output ->
                    FileInputStream(source).use { input ->
                        input.copyTo(output, bufferSize = 64 * 1024)
                    }
                } ?: throw IllegalStateException("无法打开下载输出流")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                check(contentResolver.update(uri, values, null, null) > 0) { "系统未能保存文件，请重试" }
                // 系统可能为重名文件自动编号，保存成功后只读回最终文件名。读不到时仍保留已保存文件。
                val savedName = runCatching { resolveDisplayName(uri, null) }.getOrNull()
                source.delete()
                return if (savedName != null && savedName != rawFileName) "下载/PuarDrop / $savedName" else "下载/PuarDrop"
            } catch (e: Throwable) {
                contentResolver.delete(uri, null, null)
                throw e
            }
        }

        val fallbackDir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir, "PuarDrop")
        if (!fallbackDir.exists()) fallbackDir.mkdirs()
        val dot = safeName.lastIndexOf('.').takeIf { it > 0 } ?: safeName.length
        val base = safeName.substring(0, dot)
        val suffix = safeName.substring(dot)
        var dest = File(fallbackDir, safeName)
        var index = 2
        while (!dest.createNewFile()) dest = File(fallbackDir, "$base (${index++})$suffix")
        try {
            FileInputStream(source).use { input ->
                FileOutputStream(dest).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            }
        } catch (error: Throwable) {
            dest.delete()
            throw error
        }
        source.delete()
        return if (dest.name != rawFileName) "应用下载/PuarDrop / " + dest.name else "应用下载/PuarDrop"
    }
}
