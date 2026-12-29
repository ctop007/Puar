package com.tiwei.puar.service

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.tiwei.puar.MainActivity
import com.tiwei.puar.PuarApplication

/**
 * Android 下拉控制中心快捷磁贴服务（`Puar 速贴`）。
 * 用户在任意应用下拉通知栏点击磁贴，即可直接弹出半透明跨端速贴面板（或引导授权悬浮窗）。
 */
class PuarQuickTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTileState()
    }

    override fun onClick() {
        super.onClick()
        val container = PuarApplication.from(this)
        if (FloatingQuickPasteManager.canDrawOverlays(this)) {
            if (!container.floatingBubbleEnabled.value) {
                container.setFloatingBubbleEnabled(true)
            }
            container.floatingOverlay.showPanel()
            refreshTileState()
        } else {
            val openIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_OPEN_TAB, "clipboard")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val pending = PendingIntent.getActivity(
                    this,
                    201,
                    openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                startActivityAndCollapse(pending)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(openIntent)
            }
        }
    }

    private fun refreshTileState() {
        val tile = qsTile ?: return
        val container = PuarApplication.from(this)
        val active = FloatingQuickPasteManager.canDrawOverlays(this) && container.floatingBubbleEnabled.value
        tile.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "Puar 速贴"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = if (active) "悬浮速贴已开启" else "点按开启速贴"
        }
        tile.updateTile()
    }
}
