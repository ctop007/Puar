package com.tiwei.puar.service

import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Puar 可选无障碍快捷输入辅助服务。
 *
 * 隐私与克制原则：
 * - 不后台监听、不读取、不上传任何用户在其他应用中的输入内容；
 * - 仅当用户主动点击 Puar 悬浮速贴面板中的条目时，将所选文本直接填入当前焦点输入框。
 */
class PuarQuickInputAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        activeInstance = this
        _isServiceRunning.value = true
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // 仅维持活动窗口焦点感知，不记录任何用户输入事件
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        if (activeInstance === this) {
            activeInstance = null
            _isServiceRunning.value = false
        }
        super.onDestroy()
    }

    /**
     * 将指定文本直接插入当前活动窗口的焦点可编辑输入框。
     * 返回 true 表示已成功直接上屏填入；返回 false 表示当前无活跃可编辑焦点，调用方将自动回退为剪贴板复制提示。
     */
    fun insertTextIntoFocusedEditor(textToInsert: String): Boolean {
        if (textToInsert.isEmpty()) return false
        val targetNode = findEditableFocusNode() ?: return false
        try {
            if (!targetNode.isEditable) return false

            // 优先在原文本光标选区位置无缝插入新文本
            val existingSeq = targetNode.text
            val isHintShowing = targetNode.isShowingHintText
            val currentText = if (existingSeq != null && !isHintShowing) existingSeq.toString() else ""
            val selStart = targetNode.textSelectionStart.takeIf { it in 0..currentText.length } ?: currentText.length
            val selEnd = targetNode.textSelectionEnd.takeIf { it in selStart..currentText.length } ?: selStart

            val mergedText = buildString {
                append(currentText.substring(0, selStart))
                append(textToInsert)
                append(currentText.substring(selEnd))
            }
            val newCursor = selStart + textToInsert.length

            val setArgs = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, mergedText)
            }
            if (targetNode.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_TEXT.id, setArgs)) {
                val selectionArgs = Bundle().apply {
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, newCursor)
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, newCursor)
                }
                targetNode.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, selectionArgs)
                return true
            }

            // 部分自绘输入框不支持 ACTION_SET_TEXT，回退为写入系统剪贴板并触发 ACTION_PASTE
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            cm?.setPrimaryClip(ClipData.newPlainText("Puar 速贴", textToInsert))
            return targetNode.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        } catch (_: Exception) {
            return false
        }
    }

    private fun findEditableFocusNode(): AccessibilityNodeInfo? {
        // 先从系统输入焦点查找
        val directFocus = findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (directFocus != null && directFocus.isEditable) {
            return directFocus
        }
        // 遍历交互窗口查找当前聚焦的可编辑节点（跳过 Puar 自身悬浮面板窗口）
        for (window in windows.orEmpty()) {
            val root = window.root ?: continue
            if (root.packageName?.toString() == packageName) continue
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            if (focused != null && focused.isEditable) return focused
            val found = searchFocusedEditableRecursive(root)
            if (found != null) return found
        }
        val activeRoot = rootInActiveWindow
        if (activeRoot != null && activeRoot.packageName?.toString() != packageName) {
            return searchFocusedEditableRecursive(activeRoot)
        }
        return null
    }

    private fun searchFocusedEditableRecursive(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        if (node.isEditable && node.isFocused) return node
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val hit = searchFocusedEditableRecursive(child)
            if (hit != null) return hit
        }
        return null
    }

    companion object {
        @Volatile
        private var activeInstance: PuarQuickInputAccessibilityService? = null

        private val _isServiceRunning = MutableStateFlow(false)
        val isServiceRunning: StateFlow<Boolean> = _isServiceRunning.asStateFlow()

        /** 尝试通过已启用的无障碍服务将文本直接填入当前输入框。 */
        fun tryDirectInsert(text: String): Boolean {
            return activeInstance?.insertTextIntoFocusedEditor(text) == true
        }

        /** 检查系统设置中是否已授权启用本无障碍服务。 */
        fun isEnabledInSettings(context: Context): Boolean {
            if (activeInstance != null) return true
            val enabledServices = runCatching {
                Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                )
            }.getOrNull().orEmpty()
            val expectedComponent = "${context.packageName}/${PuarQuickInputAccessibilityService::class.java.name}"
            val shortComponent = "${context.packageName}/.service.PuarQuickInputAccessibilityService"
            return enabledServices.contains(expectedComponent, ignoreCase = true) ||
                enabledServices.contains(shortComponent, ignoreCase = true)
        }
    }
}
