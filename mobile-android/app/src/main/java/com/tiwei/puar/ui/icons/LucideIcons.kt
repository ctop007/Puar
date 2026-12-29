package com.tiwei.puar.ui.icons

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

/**
 * Puar 官方 Lucide（https://lucide.dev/）矢量图标库（与 iOS 端像素级同源生成）。
 * 统一 24×24 视口、1.9dp 优雅细圆线、圆角端点与圆角折点，确保全应用视觉风格高度统一。
 */
object LucideIcons {
    /** 根据标准 SVG 路径列表构建带缓存的 Lucide 线条矢量图标。 */
    private fun buildStrokeIcon(
        name: String,
        vararg paths: String,
        strokeWidth: Float = 1.9f,
    ): ImageVector {
        val builder = ImageVector.Builder(
            name = "Lucide.$name",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        )
        val strokeBrush = SolidColor(Color.Black)
        for (d in paths) {
            val nodes = PathParser().parsePathString(d).toNodes()
            builder.addPath(
                pathData = nodes,
                stroke = strokeBrush,
                strokeLineWidth = strokeWidth,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
        return builder.build()
    }

    /** 官方 Lucide 图标：accessibility */
    val Accessibility: ImageVector by lazy { buildStrokeIcon("Accessibility", "M13.76 17.5a5 5 0 0 0-6.88-6", "M18 19v-5.78a1 1 0 0 0-1.196-.98L13 13", "M4.24 14.5a5 5 0 0 0 6.88 6", "m5 8 2.527-2.527a1 1 0 0 1 1.091-.215l4.802 2a.5.5 0 0 1 .215.753L11.14 11.5", "M15 4A1 1 0 1 0 17 4A1 1 0 1 0 15 4Z") }
    /** 官方 Lucide 图标：arrow-down */
    val ArrowDown: ImageVector by lazy { buildStrokeIcon("ArrowDown", "M12 5v14", "m19 12-7 7-7-7") }
    /** 官方 Lucide 图标：arrow-left */
    val ArrowLeft: ImageVector by lazy { buildStrokeIcon("ArrowLeft", "m12 19-7-7 7-7", "M19 12H5") }
    /** 官方 Lucide 图标：arrow-left-right */
    val ArrowLeftRight: ImageVector by lazy { buildStrokeIcon("ArrowLeftRight", "M8 3 4 7l4 4", "M4 7h16", "m16 21 4-4-4-4", "M20 17H4") }
    /** 官方 Lucide 图标：arrow-up */
    val ArrowUp: ImageVector by lazy { buildStrokeIcon("ArrowUp", "m5 12 7-7 7 7", "M12 19V5") }
    /** 官方 Lucide 图标：arrow-up-down */
    val ArrowUpDown: ImageVector by lazy { buildStrokeIcon("ArrowUpDown", "m21 16-4 4-4-4", "M17 20V4", "m3 8 4-4 4 4", "M7 4v16") }
    /** 官方 Lucide 图标：bell */
    val Bell: ImageVector by lazy { buildStrokeIcon("Bell", "M10.268 21a2 2 0 0 0 3.464 0", "M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326") }
    /** 官方 Lucide 图标：bold */
    val Bold: ImageVector by lazy { buildStrokeIcon("Bold", "M6 12h9a4 4 0 0 1 0 8H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1h7a4 4 0 0 1 0 8") }
    /** 官方 Lucide 图标：book-open */
    val BookOpen: ImageVector by lazy { buildStrokeIcon("BookOpen", "M12 5v16", "M20.001 19A2 2 0 0 0 22 17V5a2 2 0 0 0-1.999-2L16 3.002A5 5 0 0 0 12 5a5 5 0 0 0-4-2H4a2 2 0 0 0-2 2v12a2 2 0 0 0 1.999 2H8a5 5 0 0 1 4 2 5 5 0 0 1 4-2z") }
    /** 官方 Lucide 图标：bookmark */
    val Bookmark: ImageVector by lazy { buildStrokeIcon("Bookmark", "M17 3a2 2 0 0 1 2 2v15a1 1 0 0 1-1.496.868l-4.512-2.578a2 2 0 0 0-1.984 0l-4.512 2.578A1 1 0 0 1 5 20V5a2 2 0 0 1 2-2z") }
    /** 官方 Lucide 图标：calendar */
    val Calendar: ImageVector by lazy { buildStrokeIcon("Calendar", "M8 2v3", "M16 2v3", "M5 3H19A2 2 0 0 1 21 5V19A2 2 0 0 1 19 21H5A2 2 0 0 1 3 19V5A2 2 0 0 1 5 3Z", "M3 9h18") }
    /** 官方 Lucide 图标：camera */
    val Camera: ImageVector by lazy { buildStrokeIcon("Camera", "M13.997 4a2 2 0 0 1 1.76 1.05l.486.9A2 2 0 0 0 18.003 7H20a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2h1.997a2 2 0 0 0 1.759-1.048l.489-.904A2 2 0 0 1 10.004 4z", "M9 13A3 3 0 1 0 15 13A3 3 0 1 0 9 13Z") }
    /** 官方 Lucide 图标：check */
    val Check: ImageVector by lazy { buildStrokeIcon("Check", "M20 6 9 17l-5-5") }
    /** 官方 Lucide 图标：chevron-down */
    val ChevronDown: ImageVector by lazy { buildStrokeIcon("ChevronDown", "m6 9 6 6 6-6") }
    /** 官方 Lucide 图标：chevron-left */
    val ChevronLeft: ImageVector by lazy { buildStrokeIcon("ChevronLeft", "m15 18-6-6 6-6") }
    /** 官方 Lucide 图标：chevron-right */
    val ChevronRight: ImageVector by lazy { buildStrokeIcon("ChevronRight", "m9 18 6-6-6-6") }
    /** 官方 Lucide 图标：chevron-up */
    val ChevronUp: ImageVector by lazy { buildStrokeIcon("ChevronUp", "m18 15-6-6-6 6") }
    /** 官方 Lucide 图标：circle */
    val Circle: ImageVector by lazy { buildStrokeIcon("Circle", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z") }
    /** 官方 Lucide 图标：circle-alert */
    val CircleAlert: ImageVector by lazy { buildStrokeIcon("CircleAlert", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M12 8L12 12", "M12 16L12.01 16") }
    /** 官方 Lucide 图标：circle-check */
    val CircleCheck: ImageVector by lazy { buildStrokeIcon("CircleCheck", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "m16 9-5.5 5.5L8 12") }
    /** 官方 Lucide 图标：circle-check-big */
    val CircleCheckBig: ImageVector by lazy { buildStrokeIcon("CircleCheckBig", "M21.801 10A10 10 0 1 1 17 3.335", "m9 11 3 3L22 4") }
    /** 官方 Lucide 图标：circle-pause */
    val CirclePause: ImageVector by lazy { buildStrokeIcon("CirclePause", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M10 15L10 9", "M14 15L14 9") }
    /** 官方 Lucide 图标：circle-plus */
    val CirclePlus: ImageVector by lazy { buildStrokeIcon("CirclePlus", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M8 12h8", "M12 8v8") }
    /** 官方 Lucide 图标：circle-x */
    val CircleX: ImageVector by lazy { buildStrokeIcon("CircleX", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "m15 9-6 6", "m9 9 6 6") }
    /** 官方 Lucide 图标：clipboard */
    val Clipboard: ImageVector by lazy { buildStrokeIcon("Clipboard", "M9 2H15A1 1 0 0 1 16 3V5A1 1 0 0 1 15 6H9A1 1 0 0 1 8 5V3A1 1 0 0 1 9 2Z", "M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2") }
    /** 官方 Lucide 图标：clipboard-list */
    val ClipboardList: ImageVector by lazy { buildStrokeIcon("ClipboardList", "M9 2H15A1 1 0 0 1 16 3V5A1 1 0 0 1 15 6H9A1 1 0 0 1 8 5V3A1 1 0 0 1 9 2Z", "M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2", "M12 11h4", "M12 16h4", "M8 11h.01", "M8 16h.01") }
    /** 官方 Lucide 图标：clipboard-paste */
    val ClipboardPaste: ImageVector by lazy { buildStrokeIcon("ClipboardPaste", "M12 14h8", "M16 4h2a2 2 0 0 1 2 2v2.37", "m17 17 3-3-3-3", "M8 4H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-.37", "M9 2H15A1 1 0 0 1 16 3V5A1 1 0 0 1 15 6H9A1 1 0 0 1 8 5V3A1 1 0 0 1 9 2Z") }
    /** 官方 Lucide 图标：clock */
    val Clock: ImageVector by lazy { buildStrokeIcon("Clock", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M12 6v6l4 2") }
    /** 官方 Lucide 图标：cloud-download */
    val CloudDownload: ImageVector by lazy { buildStrokeIcon("CloudDownload", "M12 21v-8", "M5 16.748A7 7 0 1 1 15.71 9h1.79a4.5 4.5 0 0 1 1.5 8.742", "m9 18 3 3 3-3") }
    /** 官方 Lucide 图标：code */
    val Code: ImageVector by lazy { buildStrokeIcon("Code", "m16 18 6-6-6-6", "m8 6-6 6 6 6") }
    /** 官方 Lucide 图标：contrast */
    val Contrast: ImageVector by lazy { buildStrokeIcon("Contrast", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M12 18a6 6 0 0 0 0-12z") }
    /** 官方 Lucide 图标：copy */
    val Copy: ImageVector by lazy { buildStrokeIcon("Copy", "M10 8H20A2 2 0 0 1 22 10V20A2 2 0 0 1 20 22H10A2 2 0 0 1 8 20V10A2 2 0 0 1 10 8Z", "M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2") }
    /** 官方 Lucide 图标：corner-down-left */
    val CornerDownLeft: ImageVector by lazy { buildStrokeIcon("CornerDownLeft", "M20 4v7a4 4 0 0 1-4 4H4", "m9 10-5 5 5 5") }
    /** 官方 Lucide 图标：delete */
    val Delete: ImageVector by lazy { buildStrokeIcon("Delete", "M10 5a2 2 0 0 0-1.344.519l-6.328 5.74a1 1 0 0 0 0 1.481l6.328 5.741A2 2 0 0 0 10 19h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2z", "m12 9 6 6", "m18 9-6 6") }
    /** 官方 Lucide 图标：download */
    val Download: ImageVector by lazy { buildStrokeIcon("Download", "M12 15V3", "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4", "m7 10 5 5 5-5") }
    /** 官方 Lucide 图标：ellipsis */
    val Ellipsis: ImageVector by lazy { buildStrokeIcon("Ellipsis", "M11 12A1 1 0 1 0 13 12A1 1 0 1 0 11 12Z", "M18 12A1 1 0 1 0 20 12A1 1 0 1 0 18 12Z", "M4 12A1 1 0 1 0 6 12A1 1 0 1 0 4 12Z") }
    /** 官方 Lucide 图标：external-link */
    val ExternalLink: ImageVector by lazy { buildStrokeIcon("ExternalLink", "M15 3h6v6", "M10 14 21 3", "M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6") }
    /** 官方 Lucide 图标：eye */
    val Eye: ImageVector by lazy { buildStrokeIcon("Eye", "M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0", "M9 12A3 3 0 1 0 15 12A3 3 0 1 0 9 12Z") }
    /** 官方 Lucide 图标：file-archive */
    val FileArchive: ImageVector by lazy { buildStrokeIcon("FileArchive", "M13.659 22H18a2 2 0 0 0 2-2V8a2.4 2.4 0 0 0-.706-1.706l-3.588-3.588A2.4 2.4 0 0 0 14 2H6a2 2 0 0 0-2 2v11.5", "M14 2v5a1 1 0 0 0 1 1h5", "M8 12v-1", "M8 18v-2", "M8 7V6", "M6 20A2 2 0 1 0 10 20A2 2 0 1 0 6 20Z") }
    /** 官方 Lucide 图标：file-code */
    val FileCode: ImageVector by lazy { buildStrokeIcon("FileCode", "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z", "M14 2v5a1 1 0 0 0 1 1h5", "M10 12.5 8 15l2 2.5", "m14 12.5 2 2.5-2 2.5") }
    /** 官方 Lucide 图标：file-plus */
    val FilePlus: ImageVector by lazy { buildStrokeIcon("FilePlus", "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z", "M14 2v5a1 1 0 0 0 1 1h5", "M9 15h6", "M12 18v-6") }
    /** 官方 Lucide 图标：file-text */
    val FileText: ImageVector by lazy { buildStrokeIcon("FileText", "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z", "M14 2v5a1 1 0 0 0 1 1h5", "M10 9H8", "M16 13H8", "M16 17H8") }
    /** 官方 Lucide 图标：film */
    val Film: ImageVector by lazy { buildStrokeIcon("Film", "M5 3H19A2 2 0 0 1 21 5V19A2 2 0 0 1 19 21H5A2 2 0 0 1 3 19V5A2 2 0 0 1 5 3Z", "M7 3v18", "M3 7.5h4", "M3 12h18", "M3 16.5h4", "M17 3v18", "M17 7.5h4", "M17 16.5h4") }
    /** 官方 Lucide 图标：flag */
    val Flag: ImageVector by lazy { buildStrokeIcon("Flag", "M4 22V4a1 1 0 0 1 .4-.8A6 6 0 0 1 8 2c3 0 5 2 7.333 2q2 0 3.067-.8A1 1 0 0 1 20 4v10a1 1 0 0 1-.4.8A6 6 0 0 1 16 16c-3 0-5-2-8-2a6 6 0 0 0-4 1.528") }
    /** 官方 Lucide 图标：folder */
    val Folder: ImageVector by lazy { buildStrokeIcon("Folder", "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z") }
    /** 官方 Lucide 图标：folder-open */
    val FolderOpen: ImageVector by lazy { buildStrokeIcon("FolderOpen", "m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2") }
    /** 官方 Lucide 图标：globe */
    val Globe: ImageVector by lazy { buildStrokeIcon("Globe", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20", "M2 12h20") }
    /** 官方 Lucide 图标：hard-drive */
    val HardDrive: ImageVector by lazy { buildStrokeIcon("HardDrive", "M10 16h.01", "M2.212 11.577a2 2 0 0 0-.212.896V18a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-5.527a2 2 0 0 0-.212-.896L18.55 5.11A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z", "M21.946 12.013H2.054", "M6 16h.01") }
    /** 官方 Lucide 图标：heading */
    val Heading: ImageVector by lazy { buildStrokeIcon("Heading", "M18 20V4", "M6 12h12", "M6 20V4") }
    /** 官方 Lucide 图标：image */
    val Image: ImageVector by lazy { buildStrokeIcon("Image", "M5 3H19A2 2 0 0 1 21 5V19A2 2 0 0 1 19 21H5A2 2 0 0 1 3 19V5A2 2 0 0 1 5 3Z", "M7 9A2 2 0 1 0 11 9A2 2 0 1 0 7 9Z", "m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21") }
    /** 官方 Lucide 图标：image-plus */
    val ImagePlus: ImageVector by lazy { buildStrokeIcon("ImagePlus", "M16 5h6", "M19 2v6", "M21 11.5V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h7.5", "m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21", "M7 9A2 2 0 1 0 11 9A2 2 0 1 0 7 9Z") }
    /** 官方 Lucide 图标：images */
    val Images: ImageVector by lazy { buildStrokeIcon("Images", "m22 11-1.296-1.296a2.4 2.4 0 0 0-3.408 0L11 16", "M4 8a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2", "M12 7A1 1 0 1 0 14 7A1 1 0 1 0 12 7Z", "M10 2H20A2 2 0 0 1 22 4V14A2 2 0 0 1 20 16H10A2 2 0 0 1 8 14V4A2 2 0 0 1 10 2Z") }
    /** 官方 Lucide 图标：inbox */
    val Inbox: ImageVector by lazy { buildStrokeIcon("Inbox", "M22 12L16 12L14 15L10 15L8 12L2 12", "M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11") }
    /** 官方 Lucide 图标：info */
    val Info: ImageVector by lazy { buildStrokeIcon("Info", "M2 12A10 10 0 1 0 22 12A10 10 0 1 0 2 12Z", "M12 16v-4", "M12 8h.01") }
    /** 官方 Lucide 图标：key-round */
    val KeyRound: ImageVector by lazy { buildStrokeIcon("KeyRound", "M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z", "M16 7.5A0.5 0.5 0 1 0 17 7.5A0.5 0.5 0 1 0 16 7.5Z") }
    /** 官方 Lucide 图标：keyboard */
    val Keyboard: ImageVector by lazy { buildStrokeIcon("Keyboard", "M10 8h.01", "M12 12h.01", "M14 8h.01", "M16 12h.01", "M18 8h.01", "M6 8h.01", "M7 16h10", "M8 12h.01", "M4 4H20A2 2 0 0 1 22 6V18A2 2 0 0 1 20 20H4A2 2 0 0 1 2 18V6A2 2 0 0 1 4 4Z") }
    /** 官方 Lucide 图标：keyboard-off */
    val KeyboardOff: ImageVector by lazy { buildStrokeIcon("KeyboardOff", "M20 4a2 2 0 0 1 2 2", "M22 6v10.41", "M7 16h9", "M9.69 4H20", "M14 8h.01", "M18 8h.01", "m2 2 20 20", "M20 20H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2", "M6 8h.01", "M8 12h.01") }
    /** 官方 Lucide 图标：laptop */
    val Laptop: ImageVector by lazy { buildStrokeIcon("Laptop", "M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7a2 2 0 0 1 2-2z", "M20.054 15.987H3.946") }
    /** 官方 Lucide 图标：layers */
    val Layers: ImageVector by lazy { buildStrokeIcon("Layers", "M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z", "M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12", "M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17") }
    /** 官方 Lucide 图标：layout-grid */
    val LayoutGrid: ImageVector by lazy { buildStrokeIcon("LayoutGrid", "M4 3H9A1 1 0 0 1 10 4V9A1 1 0 0 1 9 10H4A1 1 0 0 1 3 9V4A1 1 0 0 1 4 3Z", "M15 3H20A1 1 0 0 1 21 4V9A1 1 0 0 1 20 10H15A1 1 0 0 1 14 9V4A1 1 0 0 1 15 3Z", "M15 14H20A1 1 0 0 1 21 15V20A1 1 0 0 1 20 21H15A1 1 0 0 1 14 20V15A1 1 0 0 1 15 14Z", "M4 14H9A1 1 0 0 1 10 15V20A1 1 0 0 1 9 21H4A1 1 0 0 1 3 20V15A1 1 0 0 1 4 14Z") }
    /** 官方 Lucide 图标：layout-template */
    val LayoutTemplate: ImageVector by lazy { buildStrokeIcon("LayoutTemplate", "M4 3H20A1 1 0 0 1 21 4V9A1 1 0 0 1 20 10H4A1 1 0 0 1 3 9V4A1 1 0 0 1 4 3Z", "M4 14H11A1 1 0 0 1 12 15V20A1 1 0 0 1 11 21H4A1 1 0 0 1 3 20V15A1 1 0 0 1 4 14Z", "M17 14H20A1 1 0 0 1 21 15V20A1 1 0 0 1 20 21H17A1 1 0 0 1 16 20V15A1 1 0 0 1 17 14Z") }
    /** 官方 Lucide 图标：link */
    val Link: ImageVector by lazy { buildStrokeIcon("Link", "m11 6 1.5-1.5a5 5 0 0 1 8.415 3.51A5 5 0 0 1 19.5 11.5L18 13", "m13 18-1.5 1.5a5 5 0 0 1-8.415-3.51A5 5 0 0 1 4.5 12.5L6 11", "m9 15 6-6") }
    /** 官方 Lucide 图标：list-todo */
    val ListTodo: ImageVector by lazy { buildStrokeIcon("ListTodo", "M13 5h8", "M13 12h8", "M13 19h8", "m3 17 2 2 4-4", "M4 4H8A1 1 0 0 1 9 5V9A1 1 0 0 1 8 10H4A1 1 0 0 1 3 9V5A1 1 0 0 1 4 4Z") }
    /** 官方 Lucide 图标：lock */
    val Lock: ImageVector by lazy { buildStrokeIcon("Lock", "M5 11H19A2 2 0 0 1 21 13V20A2 2 0 0 1 19 22H5A2 2 0 0 1 3 20V13A2 2 0 0 1 5 11Z", "M7 11V7a5 5 0 0 1 10 0v4") }
    /** 官方 Lucide 图标：maximize-2 */
    val Maximize2: ImageVector by lazy { buildStrokeIcon("Maximize2", "M15 3h6v6", "m21 3-7 7", "m3 21 7-7", "M9 21H3v-6") }
    /** 官方 Lucide 图标：minus */
    val Minus: ImageVector by lazy { buildStrokeIcon("Minus", "M5 12h14") }
    /** 官方 Lucide 图标：monitor */
    val Monitor: ImageVector by lazy { buildStrokeIcon("Monitor", "M4 3H20A2 2 0 0 1 22 5V15A2 2 0 0 1 20 17H4A2 2 0 0 1 2 15V5A2 2 0 0 1 4 3Z", "M8 21L16 21", "M12 17L12 21") }
    /** 官方 Lucide 图标：music */
    val Music: ImageVector by lazy { buildStrokeIcon("Music", "M21 16V3a1 1 0 0 0-1.28-.96l-10 2.917a1 1 0 0 0-.72.96V19", "M15 16A3 3 0 1 0 21 16A3 3 0 1 0 15 16Z", "M3 19A3 3 0 1 0 9 19A3 3 0 1 0 3 19Z") }
    /** 官方 Lucide 图标：notebook-text */
    val NotebookText: ImageVector by lazy { buildStrokeIcon("NotebookText", "M2 6h4", "M2 10h4", "M2 14h4", "M2 18h4", "M6 2H18A2 2 0 0 1 20 4V20A2 2 0 0 1 18 22H6A2 2 0 0 1 4 20V4A2 2 0 0 1 6 2Z", "M9.5 8h5", "M9.5 12H16", "M9.5 16H14") }
    /** 官方 Lucide 图标：palette */
    val Palette: ImageVector by lazy { buildStrokeIcon("Palette", "M12 22a1 1 0 0 1 0-20 10 9 0 0 1 10 9 5 5 0 0 1-5 5h-2.25a1.75 1.75 0 0 0-1.4 2.8l.3.4a1.75 1.75 0 0 1-1.4 2.8z", "M13 6.5A0.5 0.5 0 1 0 14 6.5A0.5 0.5 0 1 0 13 6.5Z", "M17 10.5A0.5 0.5 0 1 0 18 10.5A0.5 0.5 0 1 0 17 10.5Z", "M6 12.5A0.5 0.5 0 1 0 7 12.5A0.5 0.5 0 1 0 6 12.5Z", "M8 7.5A0.5 0.5 0 1 0 9 7.5A0.5 0.5 0 1 0 8 7.5Z") }
    /** 官方 Lucide 图标：pause */
    val Pause: ImageVector by lazy { buildStrokeIcon("Pause", "M15 3H18A1 1 0 0 1 19 4V20A1 1 0 0 1 18 21H15A1 1 0 0 1 14 20V4A1 1 0 0 1 15 3Z", "M6 3H9A1 1 0 0 1 10 4V20A1 1 0 0 1 9 21H6A1 1 0 0 1 5 20V4A1 1 0 0 1 6 3Z") }
    /** 官方 Lucide 图标：pencil */
    val Pencil: ImageVector by lazy { buildStrokeIcon("Pencil", "M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z", "m15 5 4 4") }
    /** 官方 Lucide 图标：pin */
    val Pin: ImageVector by lazy { buildStrokeIcon("Pin", "M12 17v5", "M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z") }
    /** 官方 Lucide 图标：pin-off */
    val PinOff: ImageVector by lazy { buildStrokeIcon("PinOff", "M12 17v5", "M15 9.34V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H7.89", "m2 2 20 20", "M9 9v1.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h11") }
    /** 官方 Lucide 图标：pipette */
    val Pipette: ImageVector by lazy { buildStrokeIcon("Pipette", "m12 9-8.414 8.414A2 2 0 0 0 3 18.828v1.344a2 2 0 0 1-.586 1.414A2 2 0 0 1 3.828 21h1.344a2 2 0 0 0 1.414-.586L15 12", "m18 9 .4.4a1 1 0 1 1-3 3l-3.8-3.8a1 1 0 1 1 3-3l.4.4 3.4-3.4a1 1 0 1 1 3 3z", "m2 22 .414-.414") }
    /** 官方 Lucide 图标：play */
    val Play: ImageVector by lazy { buildStrokeIcon("Play", "M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z") }
    /** 官方 Lucide 图标：plus */
    val Plus: ImageVector by lazy { buildStrokeIcon("Plus", "M5 12h14", "M12 5v14") }
    /** 官方 Lucide 图标：qr-code */
    val QrCode: ImageVector by lazy { buildStrokeIcon("QrCode", "M4 3H7A1 1 0 0 1 8 4V7A1 1 0 0 1 7 8H4A1 1 0 0 1 3 7V4A1 1 0 0 1 4 3Z", "M17 3H20A1 1 0 0 1 21 4V7A1 1 0 0 1 20 8H17A1 1 0 0 1 16 7V4A1 1 0 0 1 17 3Z", "M4 16H7A1 1 0 0 1 8 17V20A1 1 0 0 1 7 21H4A1 1 0 0 1 3 20V17A1 1 0 0 1 4 16Z", "M21 16h-3a2 2 0 0 0-2 2v3", "M21 21v.01", "M12 7v3a2 2 0 0 1-2 2H7", "M3 12h.01", "M12 3h.01", "M12 16v.01", "M16 12h1", "M21 12v.01", "M12 21v-1") }
    /** 官方 Lucide 图标：quote */
    val Quote: ImageVector by lazy { buildStrokeIcon("Quote", "M16 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z", "M5 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z") }
    /** 官方 Lucide 图标：refresh-cw */
    val RefreshCw: ImageVector by lazy { buildStrokeIcon("RefreshCw", "M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8", "M21 3v5h-5", "M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16", "M8 16H3v5") }
    /** 官方 Lucide 图标：rows-2 */
    val Rows2: ImageVector by lazy { buildStrokeIcon("Rows2", "M5 3H19A2 2 0 0 1 21 5V19A2 2 0 0 1 19 21H5A2 2 0 0 1 3 19V5A2 2 0 0 1 5 3Z", "M3 12h18") }
    /** 官方 Lucide 图标：scan-line */
    val ScanLine: ImageVector by lazy { buildStrokeIcon("ScanLine", "M3 7V5a2 2 0 0 1 2-2h2", "M17 3h2a2 2 0 0 1 2 2v2", "M21 17v2a2 2 0 0 1-2 2h-2", "M7 21H5a2 2 0 0 1-2-2v-2", "M7 12h10") }
    /** 官方 Lucide 图标：search */
    val Search: ImageVector by lazy { buildStrokeIcon("Search", "m21 21-4.34-4.34", "M3 11A8 8 0 1 0 19 11A8 8 0 1 0 3 11Z") }
    /** 官方 Lucide 图标：send */
    val Send: ImageVector by lazy { buildStrokeIcon("Send", "M10.03 15.76a3 3 0 0 0-1.8-1.8l-5.71-2.08a1 1 0 0 1 .1-1.8l17-7a1 1 0 0 1 1.3 1.3l-7 17a1 1 0 0 1-1.86-.04z", "M20.7 3.3 9.34 14.66") }
    /** 官方 Lucide 图标：server */
    val Server: ImageVector by lazy { buildStrokeIcon("Server", "M4 2H20A2 2 0 0 1 22 4V8A2 2 0 0 1 20 10H4A2 2 0 0 1 2 8V4A2 2 0 0 1 4 2Z", "M4 14H20A2 2 0 0 1 22 16V20A2 2 0 0 1 20 22H4A2 2 0 0 1 2 20V16A2 2 0 0 1 4 14Z", "M6 6L6.01 6", "M6 18L6.01 18") }
    /** 官方 Lucide 图标：settings */
    val Settings: ImageVector by lazy { buildStrokeIcon("Settings", "M9.671 4.136a2.34 2.34 0 0 1 4.659 0 2.34 2.34 0 0 0 3.319 1.915 2.34 2.34 0 0 1 2.33 4.033 2.34 2.34 0 0 0 0 3.831 2.34 2.34 0 0 1-2.33 4.033 2.34 2.34 0 0 0-3.319 1.915 2.34 2.34 0 0 1-4.659 0 2.34 2.34 0 0 0-3.32-1.915 2.34 2.34 0 0 1-2.33-4.033 2.34 2.34 0 0 0 0-3.831A2.34 2.34 0 0 1 6.35 6.051a2.34 2.34 0 0 0 3.319-1.915", "M9 12A3 3 0 1 0 15 12A3 3 0 1 0 9 12Z") }
    /** 官方 Lucide 图标：share */
    val Share: ImageVector by lazy { buildStrokeIcon("Share", "M12 2v13", "m16 6-4-4-4 4", "M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8") }
    /** 官方 Lucide 图标：sliders-horizontal */
    val SlidersHorizontal: ImageVector by lazy { buildStrokeIcon("SlidersHorizontal", "M10 5H3", "M12 19H3", "M14 3v4", "M16 17v4", "M21 12h-9", "M21 19h-5", "M21 5h-7", "M8 10v4", "M8 12H3") }
    /** 官方 Lucide 图标：smartphone */
    val Smartphone: ImageVector by lazy { buildStrokeIcon("Smartphone", "M8 2H16A2 2 0 0 1 18 4V20A2 2 0 0 1 16 22H8A2 2 0 0 1 6 20V4A2 2 0 0 1 8 2Z", "M12 18h.01") }
    /** 官方 Lucide 图标：sparkles */
    val Sparkles: ImageVector by lazy { buildStrokeIcon("Sparkles", "M11.017 2.814a1 1 0 0 1 1.966 0l1.051 5.558a2 2 0 0 0 1.594 1.594l5.558 1.051a1 1 0 0 1 0 1.966l-5.558 1.051a2 2 0 0 0-1.594 1.594l-1.051 5.558a1 1 0 0 1-1.966 0l-1.051-5.558a2 2 0 0 0-1.594-1.594l-5.558-1.051a1 1 0 0 1 0-1.966l5.558-1.051a2 2 0 0 0 1.594-1.594z", "M20 2v4", "M22 4h-4", "M2 20A2 2 0 1 0 6 20A2 2 0 1 0 2 20Z") }
    /** 官方 Lucide 图标：square-pen */
    val SquarePen: ImageVector by lazy { buildStrokeIcon("SquarePen", "M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7", "M18.375 2.625a1 1 0 0 1 3 3l-9.013 9.014a2 2 0 0 1-.853.505l-2.873.84a.5.5 0 0 1-.62-.62l.84-2.873a2 2 0 0 1 .506-.852z") }
    /** 官方 Lucide 图标：trash-2 */
    val Trash2: ImageVector by lazy { buildStrokeIcon("Trash2", "M10 11v6", "M14 11v6", "M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6", "M3 6h18", "M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2") }
    /** 官方 Lucide 图标：triangle-alert */
    val TriangleAlert: ImageVector by lazy { buildStrokeIcon("TriangleAlert", "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3", "M12 9v4", "M12 17h.01") }
    /** 官方 Lucide 图标：unlink */
    val Unlink: ImageVector by lazy { buildStrokeIcon("Unlink", "m11 6 1.5-1.5a5 5 0 0 1 8.415 3.51A5 5 0 0 1 19.5 11.5L18 13", "m13 18-1.5 1.5a5 5 0 0 1-8.415-3.51A5 5 0 0 1 4.5 12.5L6 11", "M17 20v2", "M2 7h2", "M20 17h2", "M7 2v2") }
    /** 官方 Lucide 图标：upload */
    val Upload: ImageVector by lazy { buildStrokeIcon("Upload", "M12 3v12", "m17 8-5-5-5 5", "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4") }
    /** 官方 Lucide 图标：video */
    val Video: ImageVector by lazy { buildStrokeIcon("Video", "m16 13 5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5", "M4 6H14A2 2 0 0 1 16 8V16A2 2 0 0 1 14 18H4A2 2 0 0 1 2 16V8A2 2 0 0 1 4 6Z") }
    /** 官方 Lucide 图标：wifi */
    val Wifi: ImageVector by lazy { buildStrokeIcon("Wifi", "M12 20h.01", "M2 8.82a15 15 0 0 1 20 0", "M5 12.859a10 10 0 0 1 14 0", "M8.5 16.429a5 5 0 0 1 7 0") }
    /** 官方 Lucide 图标：x */
    val X: ImageVector by lazy { buildStrokeIcon("X", "M18 6 6 18", "m6 6 12 12") }
    /** 官方 Lucide 图标：zap */
    val Zap: ImageVector by lazy { buildStrokeIcon("Zap", "M15.914 4a1.5 1.5 0 0 0-2.474-1.561l-9 9A1.5 1.5 0 0 0 5.5 14h4.002a.5.5 0 0 1 .471.666L8.086 20a1.5 1.5 0 0 0 2.475 1.56l9-9A1.5 1.5 0 0 0 18.5 10h-3.997a.5.5 0 0 1-.472-.667z") }
}
