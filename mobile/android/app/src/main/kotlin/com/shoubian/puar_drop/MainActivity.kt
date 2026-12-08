package com.shoubian.puar_drop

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
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * 提供 Wi-Fi 组播/广播锁、前台保活服务控制、应用内 APK 安装升级、设备名称及系统分享文件接收能力。
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_POST_NOTIFICATIONS = 5231
    }

    private val channelName = "com.shoubian.puar_drop/native"
    private var methodChannel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var pendingSharedFiles: MutableList<Map<String, String>> = mutableListOf()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent)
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
                    requestNotificationPermissionIfNeeded()
                    result.success(true)
                }
                "startForegroundService" -> {
                    val title = call.argument<String>("title") ?: "Puar 快传运行中"
                    val content = call.argument<String>("content") ?: "后台保持局域网连接，可正常收发文件"
                    val progress = call.argument<Int>("progress") ?: -1
                    val max = call.argument<Int>("max") ?: 100
                    try {
                        TransferForegroundService.startOrUpdate(this, title, content, progress, max)
                        result.success(true)
                    } catch (e: Throwable) {
                        result.error("FGS_START_FAILED", e.message ?: "启动前台服务失败", null)
                    }
                }
                "updateForegroundService" -> {
                    val title = call.argument<String>("title") ?: "Puar 快传运行中"
                    val content = call.argument<String>("content") ?: "后台保持局域网连接，可正常收发文件"
                    val progress = call.argument<Int>("progress") ?: -1
                    val max = call.argument<Int>("max") ?: 100
                    try {
                        if (TransferForegroundService.isRunning) {
                            TransferForegroundService.startOrUpdate(this, title, content, progress, max)
                        }
                        result.success(true)
                    } catch (e: Throwable) {
                        result.error("FGS_UPDATE_FAILED", e.message ?: "更新前台服务通知失败", null)
                    }
                }
                "stopForegroundService" -> {
                    TransferForegroundService.stop(this)
                    result.success(true)
                }
                "isForegroundServiceRunning" -> {
                    result.success(TransferForegroundService.isRunning)
                }
                "canInstallApk" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                    }
                    result.success(true)
                }
                "installApk" -> {
                    val apkPath = call.argument<String>("apkPath").orEmpty()
                    if (apkPath.isEmpty()) {
                        result.error("INVALID_ARGS", "缺少 APK 文件路径", null)
                    } else {
                        try {
                            installApkFile(File(apkPath))
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("INSTALL_FAILED", e.message ?: "调起安装器失败", null)
                        }
                    }
                }
                "getUpdateCacheDir" -> {
                    result.success(cacheDir.absolutePath)
                }
                "takePendingSharedFiles" -> {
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
        releaseMulticastLock()
        if (isFinishing) {
            TransferForegroundService.stop(this)
        }
        super.onDestroy()
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_POST_NOTIFICATIONS
                )
            }
        }
    }

    private fun installApkFile(apkFile: File) {
        if (!apkFile.exists() || apkFile.length() <= 0L) {
            throw IllegalStateException("安装包文件不存在或已损坏")
        }
        val uri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
        } else {
            Uri.fromFile(apkFile)
        }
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

        val copied = mutableListOf<Map<String, String>>()
        for (uri in uris) {
            val fileItem = copyUriToShareCache(uri) ?: continue
            copied.add(fileItem)
        }
        if (copied.isEmpty()) return

        val channel = methodChannel
        if (channel != null) {
            channel.invokeMethod("onSharedFiles", copied)
        } else {
            pendingSharedFiles.addAll(copied)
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
        return try {
            val name = resolveDisplayName(uri) ?: "shared_${System.currentTimeMillis()}"
            val shareDir = File(cacheDir, "puar_shared")
            if (!shareDir.exists()) shareDir.mkdirs()
            val safeName = name.replace(Regex("[/\\\\:*?\"<>|]"), "_")
            val target = File(shareDir, "${System.currentTimeMillis()}_$safeName")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            } ?: return null
            mapOf("path" to target.absolutePath, "name" to name)
        } catch (_: Throwable) {
            null
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val value = cursor.getString(index)
                    if (!value.isNullOrBlank()) return value
                }
            }
        }
        return uri.lastPathSegment
    }

    /**
     * 将电脑传来的文件保存到手机系统「下载/PuarDrop」目录（Android 10+ 通过 MediaStore 免权限写入）。
     */
    private fun saveFileToDownloads(source: File, rawFileName: String): String {
        val safeName = rawFileName.replace(Regex("[/\\\\:*?\"<>|]"), "_").ifBlank { "file_${System.currentTimeMillis()}" }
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
                contentResolver.update(uri, values, null, null)
                source.delete()
                return "下载/PuarDrop"
            } catch (e: Throwable) {
                contentResolver.delete(uri, null, null)
                throw e
            }
        }

        val fallbackDir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir, "PuarDrop")
        if (!fallbackDir.exists()) fallbackDir.mkdirs()
        val dest = File(fallbackDir, safeName)
        FileInputStream(source).use { input ->
            FileOutputStream(dest).use { output ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        }
        source.delete()
        return dest.parentFile?.name ?: "PuarDrop"
    }
}
