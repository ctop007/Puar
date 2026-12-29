package com.tiwei.puar.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.tiwei.puar.MainActivity
import com.tiwei.puar.PuarApplication
import com.tiwei.puar.R
import com.tiwei.puar.discovery.PuarConnectionState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Puar 极低功耗后台常驻同步前台服务（`foregroundServiceType="dataSync"`）。
 *
 * 职责：
 * 1. 让应用在后台以极低开销维持局域网自动发现与已信任电脑免密自动重连；
 * 2. 在通知栏提供简洁优雅的状态卡片与三大快捷按钮：
 *    - 「同步当前剪贴板」
 *    - 「开关悬浮速贴球」
 *    - 「断开/暂停」
 */
class PuarSyncForegroundService : Service() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var heartbeatJob: Job? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
        startForegroundCompat(buildNotification("Puar 跨端互联已就绪", "同网待命中 · 等待电脑上线", bubbleOn = false))

        val container = PuarApplication.from(this)
        serviceScope.launch {
            combine(
                container.connectionState,
                container.floatingBubbleEnabled,
            ) { connState, bubbleOn ->
                connState to bubbleOn
            }.collect { (connState, bubbleOn) ->
                val (title, subtitle) = describeConnection(connState)
                updateNotification(buildNotification(title, subtitle, bubbleOn))
            }
        }

        // 轻量后台同步心跳：仅在已连接状态下按需拉取电脑新剪贴板与待收文件，离线时不耗电轮询 HTTP
        heartbeatJob = serviceScope.launch(Dispatchers.IO) {
            while (isActive) {
                delay(12_000L)
                val state = container.connectionState.value
                if (state is PuarConnectionState.Connected) {
                    container.refreshOutbox(silent = true)
                    container.syncClipboardNow(silent = true)
                } else if (state is PuarConnectionState.Searching) {
                    container.reconnectMachine.attemptReconnect()
                }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val container = PuarApplication.from(this)
        when (intent?.action) {
            ACTION_PUSH_CLIPBOARD -> {
                container.pushCurrentSystemClipboard(silent = false)
            }
            ACTION_TOGGLE_BUBBLE -> {
                container.toggleFloatingBubbleFromService()
            }
            ACTION_PAUSE_OR_STOP -> {
                container.togglePauseConnection(paused = true)
                container.setBackgroundServiceEnabled(false)
                stopSelf()
                return START_NOT_STICKY
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        heartbeatJob?.cancel()
        serviceScope.cancel()
        super.onDestroy()
    }

    private fun describeConnection(state: PuarConnectionState): Pair<String, String> {
        return when (state) {
            is PuarConnectionState.Connected ->
                "已自动连接 · ${state.computer.deviceName}" to "笔记、剪贴板与双向快传实时互通（${state.activeHost}）"
            is PuarConnectionState.Verifying ->
                "正在验证连接 · ${state.paired.deviceName}" to "发现同网电脑 ${state.candidateHost}，正在免密握手…"
            is PuarConnectionState.Searching ->
                "同网静默守候 · ${state.paired.deviceName}" to state.message
            is PuarConnectionState.AuthRevoked ->
                "需重新授权 · ${state.previous.deviceName}" to state.reason
            is PuarConnectionState.Paused ->
                "跨端互联已暂停" to "点击打开 Puar 即可恢复同网自动连接"
            PuarConnectionState.Unpaired ->
                "Puar 跨端互联待配对" to "打开应用扫码一次，此后同局域网自动无感连接"
        }
    }

    private fun buildNotification(title: String, content: String, bubbleOn: Boolean): Notification {
        val openAppPending = PendingIntent.getActivity(
            this,
            100,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val pushClipPending = PendingIntent.getService(
            this,
            101,
            Intent(this, PuarSyncForegroundService::class.java).apply { action = ACTION_PUSH_CLIPBOARD },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val toggleBubblePending = PendingIntent.getService(
            this,
            102,
            Intent(this, PuarSyncForegroundService::class.java).apply { action = ACTION_TOGGLE_BUBBLE },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val pausePending = PendingIntent.getService(
            this,
            103,
            Intent(this, PuarSyncForegroundService::class.java).apply { action = ACTION_PAUSE_OR_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val bubbleLabel = if (bubbleOn) "隐藏速贴球" else "开启速贴球"

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_tile_quick_paste)
            .setContentTitle(title)
            .setContentText(content)
            .setStyle(NotificationCompat.BigTextStyle().bigText(content))
            .setContentIntent(openAppPending)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, "同步当前剪贴板", pushClipPending)
            .addAction(0, bubbleLabel, toggleBubblePending)
            .addAction(0, "断开/暂停", pausePending)
            .build()
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(notification: Notification) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.notify(NOTIFICATION_ID, notification)
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Puar 跨端后台同步与速贴",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "保持局域网免密自动连接、笔记图床同步与剪贴板速贴服务"
                setShowBadge(false)
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.createNotificationChannel(channel)
        }
    }

    companion object {
        private const val CHANNEL_ID = "puar_cross_device_sync"
        private const val NOTIFICATION_ID = 52310

        const val ACTION_PUSH_CLIPBOARD = "com.tiwei.puar.action.PUSH_CLIPBOARD"
        const val ACTION_TOGGLE_BUBBLE = "com.tiwei.puar.action.TOGGLE_BUBBLE"
        const val ACTION_PAUSE_OR_STOP = "com.tiwei.puar.action.PAUSE_OR_STOP"

        fun start(context: Context) {
            val intent = Intent(context, PuarSyncForegroundService::class.java)
            runCatching {
                ContextCompat.startForegroundService(context, intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, PuarSyncForegroundService::class.java)
            runCatching {
                context.stopService(intent)
            }
        }
    }
}
