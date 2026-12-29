package com.tiwei.puar.data

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.tiwei.puar.protocol.ClipboardSyncConfig
import com.tiwei.puar.protocol.PairedComputer
import com.tiwei.puar.protocol.PuarProtocol
import kotlinx.serialization.encodeToString
import java.util.UUID

/**
 * 手机端安全凭证与同步游标存储接口（便于单元测试替换内存实现）。
 */
interface PairingPreferencesStore {
    fun getOrCreateClientId(): String
    fun getClientName(): String
    fun setClientName(name: String)
    fun loadPairedComputer(): PairedComputer?
    fun savePairedComputer(computer: PairedComputer?)
    fun getNotesSyncSince(): Long
    fun setNotesSyncSince(timestampMillis: Long)
    fun getClipboardSyncSince(): Long
    fun setClipboardSyncSince(timestampMillis: Long)
    fun loadClipboardConfig(): ClipboardSyncConfig
    fun saveClipboardConfig(config: ClipboardSyncConfig)
    fun isBackgroundServiceEnabled(): Boolean
    fun setBackgroundServiceEnabled(enabled: Boolean)
    fun isFloatingBubbleEnabled(): Boolean
    fun setFloatingBubbleEnabled(enabled: Boolean)
    fun getThemeAccentRgb(): Int = DEFAULT_THEME_ACCENT_RGB
    fun setThemeAccentRgb(rgb: Int) {}

    companion object {
        const val DEFAULT_THEME_ACCENT_RGB: Int = 0x0B8762
    }
}

/**
 * 基于 Android `EncryptedSharedPreferences`（AES256-GCM）的安全存储实现。
 * 首次扫码或密码配对后加密持久化 `(deviceId, deviceName, token, lastHosts, port)`。
 */
class SecurePairingStore(context: Context) : PairingPreferencesStore {
    private val appContext = context.applicationContext
    private val prefs: SharedPreferences = createEncryptedOrFallbackPrefs(appContext)

    override fun getOrCreateClientId(): String {
        val existing = prefs.getString(KEY_CLIENT_ID, null)?.trim()
        if (!existing.isNullOrEmpty()) return existing
        val generated = UUID.randomUUID().toString().lowercase()
        prefs.edit().putString(KEY_CLIENT_ID, generated).apply()
        return generated
    }

    override fun getClientName(): String {
        val saved = prefs.getString(KEY_CLIENT_NAME, null)?.trim()
        if (!saved.isNullOrEmpty()) return saved
        val brand = Build.MANUFACTURER?.trim().orEmpty().replaceFirstChar { it.uppercase() }
        val model = Build.MODEL?.trim().orEmpty()
        val defaultName = when {
            model.startsWith(brand, ignoreCase = true) -> model
            brand.isNotEmpty() && model.isNotEmpty() -> "$brand $model"
            model.isNotEmpty() -> model
            else -> "Android 手机"
        }.take(48)
        prefs.edit().putString(KEY_CLIENT_NAME, defaultName).apply()
        return defaultName
    }

    override fun setClientName(name: String) {
        val cleaned = name.trim().take(48)
        if (cleaned.isNotEmpty()) {
            prefs.edit().putString(KEY_CLIENT_NAME, cleaned).apply()
        }
    }

    override fun loadPairedComputer(): PairedComputer? {
        val raw = prefs.getString(KEY_PAIRED_COMPUTER, null) ?: return null
        return runCatching { PuarProtocol.json.decodeFromString<PairedComputer>(raw) }.getOrNull()
            ?.takeIf { it.deviceId.isNotBlank() && it.token.isNotBlank() && it.port in 1..65535 }
    }

    override fun savePairedComputer(computer: PairedComputer?) {
        if (computer == null) {
            prefs.edit().remove(KEY_PAIRED_COMPUTER).apply()
        } else {
            val encoded = PuarProtocol.json.encodeToString(computer)
            prefs.edit().putString(KEY_PAIRED_COMPUTER, encoded).apply()
        }
    }

    override fun getNotesSyncSince(): Long = prefs.getLong(KEY_NOTES_SINCE, 0L)

    override fun setNotesSyncSince(timestampMillis: Long) {
        prefs.edit().putLong(KEY_NOTES_SINCE, timestampMillis.coerceAtLeast(0L)).apply()
    }

    override fun getClipboardSyncSince(): Long = prefs.getLong(KEY_CLIPBOARD_SINCE, 0L)

    override fun setClipboardSyncSince(timestampMillis: Long) {
        prefs.edit().putLong(KEY_CLIPBOARD_SINCE, timestampMillis.coerceAtLeast(0L)).apply()
    }

    override fun loadClipboardConfig(): ClipboardSyncConfig {
        val raw = prefs.getString(KEY_CLIPBOARD_CONFIG, null) ?: return ClipboardSyncConfig()
        return runCatching { PuarProtocol.json.decodeFromString<ClipboardSyncConfig>(raw) }
            .getOrDefault(ClipboardSyncConfig())
    }

    override fun saveClipboardConfig(config: ClipboardSyncConfig) {
        val raw = PuarProtocol.json.encodeToString(config)
        prefs.edit().putString(KEY_CLIPBOARD_CONFIG, raw).apply()
    }

    override fun isBackgroundServiceEnabled(): Boolean =
        prefs.getBoolean(KEY_BG_SERVICE_ENABLED, true)

    override fun setBackgroundServiceEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_BG_SERVICE_ENABLED, enabled).apply()
    }

    override fun isFloatingBubbleEnabled(): Boolean =
        prefs.getBoolean(KEY_FLOATING_BUBBLE_ENABLED, false)

    override fun setFloatingBubbleEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_FLOATING_BUBBLE_ENABLED, enabled).apply()
    }

    override fun getThemeAccentRgb(): Int {
        val saved = prefs.getInt(KEY_THEME_ACCENT_RGB, PairingPreferencesStore.DEFAULT_THEME_ACCENT_RGB)
        return if (saved in 0..0xFFFFFF) saved else PairingPreferencesStore.DEFAULT_THEME_ACCENT_RGB
    }

    override fun setThemeAccentRgb(rgb: Int) {
        val normalized = rgb and 0xFFFFFF
        prefs.edit().putInt(KEY_THEME_ACCENT_RGB, normalized).apply()
    }

    companion object {
        private const val PREF_FILE_NAME = "puar_secure_pairing_v2"
        private const val KEY_CLIENT_ID = "client_id"
        private const val KEY_CLIENT_NAME = "client_name"
        private const val KEY_PAIRED_COMPUTER = "paired_computer_json"
        private const val KEY_NOTES_SINCE = "notes_sync_since_ms"
        private const val KEY_CLIPBOARD_SINCE = "clipboard_sync_since_ms"
        private const val KEY_CLIPBOARD_CONFIG = "clipboard_sync_config_json"
        private const val KEY_BG_SERVICE_ENABLED = "background_service_enabled"
        private const val KEY_FLOATING_BUBBLE_ENABLED = "floating_bubble_enabled"
        private const val KEY_THEME_ACCENT_RGB = "appearance_accent_rgb"

        private fun createEncryptedOrFallbackPrefs(context: Context): SharedPreferences {
            return runCatching {
                val masterKey = MasterKey.Builder(context)
                    .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                    .build()
                EncryptedSharedPreferences.create(
                    context,
                    PREF_FILE_NAME,
                    masterKey,
                    EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                    EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
                )
            }.getOrElse {
                // 部分定制系统 Keystore 异常时回退为私有模式存储，防止崩溃
                context.getSharedPreferences("${PREF_FILE_NAME}_fallback", Context.MODE_PRIVATE)
            }
        }
    }
}
