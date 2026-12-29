# Puar 原生 Android 客户端（`mobile-android/`）

基于 **Kotlin + Jetpack Compose + Material 3 + Coroutines + Room SQLite** 构建的独立原生 Android 客户端，100% 遵循 [Puar 跨端互联与同步协议规范（v2）](../docs/13-cross-device-sync-protocol.md)，视觉审美对齐 Puar 的 **Handwork 松青手作品牌**温润原生清雅风格（支持深色与浅色模式）。

---

## 一、三大核心能力

### 1. 双向高速流式快传 + 一次授权永久同网自动连接
- **双通道局域网自动发现**：同时监听 UDP `52311` 端口广播、主动发送 `puar_drop_probe` 单播嗅探，并通过 Android `NsdManager` 浏览 Bonjour `_http._tcp` 服务及监听 Wi-Fi 接入事件。
- **一次授权、无感自动重连**：支持相机一码通扫二维码（兼容 `puardrop://pair?...` 与 `http://host:port/?...`）、6 位连接密码配对（`POST /api/pair`）与手动 IP 输入。首次绑定后通过 `EncryptedSharedPreferences` 加密保存 `(deviceId, deviceName, token, lastHosts, port)`；此后只要手机与电脑处于同一局域网，自动并发探测候选地址并携带 `Bearer <token>` 请求 `GET /api/ping` 静默重连，连上后自动触发笔记与剪贴板双向同步。
- **零内存膨胀分块流式互传**：
  - **手机发电脑**：支持系统相册多选原图与 4K 原画视频、系统文件选择器以及从其他应用「分享 → Puar」直达发送（`GET /api/upload/receipt` 防重预检 + `POST /api/upload` `FixedLengthStreamingMode` 分块流式上传）。
  - **电脑发手机**：支持拉取电脑待发队列 `GET /api/outbox`、图片缩略图 `/api/outbox/thumb/<id>`、在线图片灯箱与音视频预览 `/api/outbox/preview/<id>`、单文件流式下载 `/api/outbox/download/<id>`、多文件 ZIP 归档下载 `/api/outbox/archive` 及落盘自动签收 `POST /api/outbox/ack`。

### 2. Todo 与 Markdown 笔记（`NotesVault/` 本地图床 + 双向增量同步）
- **原生待办清单**：支持 1-3 档优先级颜色梯度（朱砂红 / 琥珀橙 / 霁青蓝）、上下排序权重调整、计划时间设定、勾选完成与关联 Markdown 笔记一键跳转。
- **Markdown 笔记与本地目录图床**：
  - 严格采用本地文件系统 `NotesVault/` 组织：`NotesVault/notes/<id>.md` 存储带 YAML Frontmatter 的标准 Markdown 文稿，`NotesVault/media/<sha256>.<ext>` 存放拍照、录像或相册导入的图片与视频。
  - 正文统一使用相对路径 `![图片说明](media/<sha256>.<ext>)` 与 `![video](media/<sha256>.<mp4|mov>)` 引用；阅读预览支持双指缩放原图查看与应用内原生内联视频播放。
- **零数据丢失双向增量同步**：离线可完整增删改查；连上电脑后自动调用 `POST /api/sync/notes`（支持 `deletedAt` 软删除墓碑与同周期双端并发修改正文自动另存 `「<标题>（同步冲突副本）」` 保护），并通过 `PUT/GET /api/sync/media/<filename>` 流式上传和下载缺失的图床媒体。

### 3. 轻量前台服务保活、跨端剪贴板、常用片段与边缘悬浮速贴球
- **极低功耗后台保活（`PuarSyncForegroundService`）**：采用 `foregroundServiceType="dataSync"` 常驻，通知栏简洁展示当前连接状态，并提供 **「同步当前剪贴板」「开启/隐藏速贴球」「断开/暂停」** 三个快捷按钮。
- **遵循电脑端主控剪贴板配置**：连接后自动拉取 `GET /api/sync/clipboard/state`，严格按电脑配置的 `maxHistoryCount` 容量上限自动 FIFO 裁剪缓存并回收孤立媒体文件，按 `syncText / syncImage / syncVideo` 类型过滤推送（图片/视频生成 ≤ 24 KB 缩略图并流式上传至 `PUT /api/sync/clipboard/media/<mediaId>`），按 `syncSnippets` 同步电脑端常用片段分组与条目。
- **任意应用快速上屏输入**：内置可开关的 **边缘吸附轻量悬浮速贴球（`SYSTEM_ALERT_WINDOW`）**、**下拉通知栏快捷磁贴（`PuarQuickTileService`）** 与 **可选无障碍快捷输入服务（`PuarQuickInputAccessibilityService`）**。点击悬浮球展开半透明速贴面板（支持「电脑剪贴板 / 本机历史 / 常用片段」切换与搜索），点击条目优先通过无障碍服务直接填入当前焦点输入框，未开启无障碍时自动写入系统剪贴板并弹出轻提示。

---

## 二、目录结构

```text
mobile-android/
├── app/
│   ├── build.gradle.kts
│   └── src/
│       ├── main/java/com/tiwei/puar/
│       │   ├── protocol/      # 跨端协议数据模型与流式 HTTP/1.1 客户端
│       │   ├── discovery/     # UDP 52311 + Bonjour NSD 双通道发现与自动重连状态机
│       │   ├── data/          # EncryptedSharedPreferences 安全凭证与 Room SQLite 数据库
│       │   ├── vault/         # NotesVault 本地目录图床、Markdown 解析与 LWW 冲突副本合并引擎
│       │   ├── clipboard/     # 电脑主控剪贴板容量裁剪、类型过滤与孤立媒体回收引擎
│       │   ├── repository/    # 跨模块业务协调与文件流式队列总控容器
│       │   ├── service/       # 前台保活服务、边缘吸附悬浮速贴面板、快捷磁贴与无障碍直填服务
│       │   └── ui/            # Handwork 主题与四大核心模块 Jetpack Compose 界面
│       └── test/java/com/tiwei/puar/
│           ├── AutoReconnectStateMachineTest.kt
│           ├── NotesVaultAndMergeEngineTest.kt
│           ├── ClipboardPolicyEngineTest.kt
│           └── StreamingTransferProtocolTest.kt
├── build.gradle.kts
├── settings.gradle.kts
└── gradlew
```

---

## 三、本地编译与测试

环境要求：JDK 17+、Android SDK（API 35）。

```bash
cd mobile-android

# 编译生成 Debug APK 并运行全部核心模块单元测试
./gradlew assembleDebug testDebugUnitTest
```

构建产物路径：`mobile-android/app/build/outputs/apk/debug/app-debug.apk`。
