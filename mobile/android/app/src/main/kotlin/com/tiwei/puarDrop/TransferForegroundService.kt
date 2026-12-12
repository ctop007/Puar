package com.tiwei.puarDrop

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * 仅在传输队列工作时保留前台服务。服务与 Flutter 通道回调都在主线程执行。
 */
class TransferForegroundService : Service() {
    companion object {
        const val CHANNEL_ID = "puar_drop_transfer_channel"
        const val NOTIFICATION_ID = 52310

        const val ACTION_STOP = "com.tiwei.puarDrop.action.STOP_FOREGROUND"

        private var active: TransferForegroundService? = null
        private val waiting = mutableListOf<(Boolean) -> Unit>()
        val isRunning: Boolean get() = active != null
        var onInterrupted: ((String) -> Unit)? = null

        fun canNotify(context: Context): Boolean {
            val manager = NotificationManagerCompat.from(context)
            if (!manager.areNotificationsEnabled()) return false
            return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        fun start(context: Context, result: (Boolean) -> Unit) {
            if (isRunning) return result(true)
            waiting.add(result)
            if (waiting.size > 1) return
            val intent = Intent(context, TransferForegroundService::class.java)
            try {
                val component = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                if (component == null) completeStart(false)
            } catch (_: RuntimeException) {
                // 例如应用已退到后台，系统拒绝新建服务。前台传输仍可继续。
                completeStart(false)
            }
        }

        private fun completeStart(started: Boolean) {
            val callbacks = waiting.toList()
            waiting.clear()
            callbacks.forEach { it(started) }
        }

        fun update(incoming: Boolean, progress: Int, speed: String) {
            // 直接更新现有通知。迟到的进度绝不能重新启动用户已关闭的服务。
            val service = active ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                service.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                return
            }
            if (!canNotify(service)) return
            val percent = progress.coerceIn(0, 100)
            val title = if (incoming) "正在接收文件" else "正在发送文件"
            val content = if (speed.isBlank()) "$percent%" else "$percent% · $speed"
            val manager = service.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            try {
                manager.notify(NOTIFICATION_ID, service.buildNotification(title, content, percent))
            } catch (_: SecurityException) {
                // 通知权限可在检查与提交之间被收回。
            }
        }

        fun stop() {
            completeStart(false)
            active?.stopServiceGracefully()
        }
    }

    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopServiceGracefully("user")
            return START_NOT_STICKY
        }

        if (active === this) return START_NOT_STICKY
        try {
            createNotificationChannel()
            val notification = buildNotification("Puar 快传", "正在传输文件", -1)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: RuntimeException) {
            completeStart(false)
            stopServiceGracefully()
            return START_NOT_STICKY
        }
        // Flutter 可能在系统调度服务期间已取消最后一项任务。
        if (waiting.isEmpty()) {
            stopServiceGracefully()
            return START_NOT_STICKY
        }
        active = this
        acquireLocks()
        completeStart(true)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopServiceGracefully()
        super.onTaskRemoved(rootIntent)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15+ 的 dataSync 配额耗尽后必须立即停止服务。
        stopServiceGracefully("timeout")
    }

    override fun onDestroy() {
        if (active === this) {
            active = null
            onInterrupted?.invoke("system")
        }
        releaseLocks()
        super.onDestroy()
    }

    private fun stopServiceGracefully(reason: String? = null) {
        val wasRunning = active === this
        if (wasRunning) active = null
        releaseLocks()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        if (wasRunning && reason != null) onInterrupted?.invoke(reason)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = NotificationChannel(
                CHANNEL_ID,
                "文件传输进度",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "收发文件时显示进度与速度"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(
        title: String,
        content: String,
        progress: Int
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, TransferForegroundService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_transfer)
            .setContentTitle(title)
            .setContentText(content)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(openPending)
            .addAction(0, "关闭后台传输", stopPending)

        builder.setProgress(100, progress.coerceIn(0, 100), progress < 0)
        return builder.build()
    }

    @Suppress("DEPRECATION")
    private fun acquireLocks() {
        try {
            if (wifiLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wifi?.createWifiLock(mode, "puar_drop:wifi_lock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
        } catch (_: Throwable) {
        }

        try {
            if (wakeLock == null) {
                val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "puar_drop:transfer_wake")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                // 最长持有 2 小时防止异常常驻耗电。
                wakeLock?.acquire(2 * 60 * 60 * 1000L)
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseLocks() {
        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Throwable) {
        }
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {
        }
    }
}
