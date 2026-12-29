# Puar 跨端互联与同步协议规范（v2 · 原生 Android / iOS / macOS）

本文档定义了 **Puar macOS 桌面端** 与 **Puar 原生 Android 独立客户端（`mobile-android/`）**、**Puar 原生 iOS 独立客户端（`mobile-ios/`）** 之间的统一局域网通信、自动重连、文件快传、待办与 Markdown 笔记本地图床双向同步、跨端剪贴板与常用片段同步协议。

协议完全向后兼容 Puar 快传 v1（内置 H5 网页版与旧版快传接口保持 100% 可用），所有新增跨端同步能力挂载于 `/api/sync/*` 命名空间下，复用同一套 `Bearer <token>` 受信任设备鉴权机制。

---

## 一、局域网自动发现与「一次授权、同网自动重连」

### 1. 局域网双通道发现
1. **UDP 广播与主动嗅探（端口 `52311`）**
   - 电脑端每 5 秒向局域网广播 `puar_drop_announce`，并在收到手机端发送的 `{"type":"puar_drop_probe","v":1}` 数据报时**立即单播回复**。
   - 广播载荷 JSON：
     ```json
     {
       "type": "puar_drop_announce",
       "v": 1,
       "syncVersion": 2,
       "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
       "deviceId": "4f8c2b10-...",
       "deviceName": "ctop 的 Mac mini",
       "host": "192.168.1.10",
       "hosts": ["192.168.1.10"],
       "port": 52310,
       "requiresPasscode": true
     }
     ```
2. **Bonjour / mDNS 服务发现（`_http._tcp`）**
   - 服务名：`Puar 快传 · <deviceName>`
   - TXT 记录：`type=puar_drop_announce`, `v=1`, `id=<deviceId>`, `name=<deviceName>`, `port=<port>`, `hosts=<ip1,ip2>`, `locked=1|0`（探测到服务后调用 `GET /api/info` 或 `GET /api/ping` 获取 `syncVersion: 2` 与能力集）。

### 2. 首次授权配对与永久信任绑定
- **配对接口**：`POST /api/pair`
  - 请求体：
    ```json
    {
      "mode": "qr | passcode | open",
      "qrCode": "扫码得到的 code 参数（mode=qr 时必填）",
      "passcode": "6位连接密码（mode=passcode 时必填）",
      "clientId": "手机端生成的持久化唯一 UUID",
      "clientName": "iPhone 16 Pro / Xiaomi 15"
    }
    ```
  - 成功响应（HTTP 200）：
    ```json
    {
      "ok": true,
      "token": "48位随机十六进制持久访问令牌",
      "deviceId": "电脑端唯一 deviceId",
      "deviceName": "电脑名称",
      "clientName": "规范化后的手机名称",
      "saveDirName": "Downloads",
      "syncVersion": 2
    }
    ```
- **同网自动无感重连规范**：
  1. 手机端首次配对成功后，在本地安全存储（Android `EncryptedSharedPreferences` / DataStore，iOS `Keychain` + App Group `UserDefaults`）持久化保存绑定的电脑记录：`{ deviceId, deviceName, token, lastHosts, port }`。
  2. 当手机切入 Wi-Fi、网络状态变化、App 启动或 Android 前台服务运行时，自动监听 UDP `52311` 广播并发送一次 `puar_drop_probe` 主动探测（同时启用 mDNS/NSD 浏览 `_http._tcp`），并对上次缓存的 `lastHosts:port` 并发快速探测。
  3. 一旦发现匹配的 `deviceId`，手机自动携带 `Authorization: Bearer <token>` 请求 `GET /api/ping`：
     - 返回 `200 OK` 即代表电脑在线且信任有效，**立即进入「已自动连接」状态**，并自动触发一次「待办与笔记双向增量同步」及「剪贴板与常用片段同步」，全程无需用户再次扫码或输入密码！
     - 仅当返回 `401 Unauthorized`（用户在电脑端手动移除了该信任设备）时，才提示用户重新授权绑定。

---

## 二、双向高速流式文件快传（照片 / 视频 / 任意文件）

所有接口均需请求头 `Authorization: Bearer <token>`（下载与预览接口亦支持 URL 查询参数 `?token=<token>`）：

1. **手机发文件/照片/视频到电脑**：
   - `GET /api/upload/receipt`（可选预检防重）：携带请求头 `X-Upload-Request-Id: <UUID>`, `X-File-Name: <URL编码文件名>`, `X-Expected-Bytes: <字节数>`。
   - `POST /api/upload`：
     - 请求头：`Content-Type: application/octet-stream`, `Content-Length: <精确字节数>`, `X-File-Name: <UTF-8 URL 编码文件名>`, `X-Upload-Request-Id: <UUID>`。
     - 请求体：原始文件二进制流（手机端与电脑端均须使用分块流式读写，严禁将整个视频读入内存）。
     - 响应：`{"ok": true, "id": "...", "fileName": "...", "size": 123456}`。
2. **电脑发文件/照片/视频到手机**：
   - `GET /api/outbox`：轮询或拉取当前设备待接收文件列表 `items: [{ id, fileName, size, status, sentBytes, createdAt, mimeType }]`。
   - `GET /api/outbox/thumb/<id>`：获取图片缩略图。
   - `GET /api/outbox/preview/<id>`：在线预览图片/音视频。
   - `GET /api/outbox/download/<id>`：流式下载单个文件。
   - `GET /api/outbox/archive?ids=<id1,id2>`：多文件流式无压缩 ZIP 归档下载。
   - `POST /api/outbox/ack`：下载落盘完成后提交 `{"id": "<itemId>"}` 确认签收。

---

## 三、待办（Todo）与 Markdown 笔记 + 本地目录图床双向同步

### 1. 本地目录图床与 Markdown 格式规范
双端（macOS 桌面端、Android 原生端、iOS 原生端）统一采用 **Markdown 文本 + 本地目录媒体图床** 存储架构：
- **本地目录结构（`NotesVault/`）**：
  - `notes/<id>.md`：单篇笔记或待办的 Markdown 文件（含 YAML Frontmatter 或独立元数据索引库 + 标准 Markdown 正文）。
  - `media/<sha256>.<ext>`：所有插入的图片（`jpg`, `png`, `heic`, `webp`, `gif`）与视频（`mp4`, `mov`, `m4v`）均以内容 `SHA-256` 哈希命名存放在本地 `media/` 目录下！
- **Markdown 正文内引用语法**：
  - 图片：`![图片说明](media/<sha256>.<ext>)`
  - 视频：`![video](media/<sha256>.<mp4|mov>)`（编辑器与阅读器识别后缀或 `video` 标识渲染原生内联视频播放器与封面帧，其他外部 Markdown 软件打开同一目录也能直接通过相对路径访问媒体文件）。

### 2. 同步数据模型 `SyncDeskRecord`
```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "kind": "note",
  "title": "产品构思笔记",
  "body": "今日灵感记录\n\n![示意图](media/a1b2c3d4....png)\n\n![video](media/e5f60718....mp4)",
  "created": 1735440000000,
  "updated": 1735443600000,
  "deletedAt": null,
  "completed": null,
  "pinned": true,
  "scheduled": null,
  "tags": ["产品", "灵感"],
  "noteIDs": [],
  "priority": 0,
  "sortOrder": null,
  "mediaRefs": [
    {
      "path": "media/a1b2c3d4....png",
      "sha256": "a1b2c3d4...",
      "size": 245120,
      "mimeType": "image/png"
    },
    {
      "path": "media/e5f60718....mp4",
      "sha256": "e5f60718...",
      "size": 15482910,
      "mimeType": "video/mp4"
    }
  ]
}
```
- `kind`: `"todo"` 或 `"note"`。
- `priority`: `0`（无）、`1`（1档·高优先级）、`2`（2档·中优先级）、`3`（3档·低优先级）。
- `deletedAt`: 软删除墓碑毫秒时间戳（非 `null` 表示已删除，同步给对端执行本地软删除，防止已删笔记被复活）。

### 3. 双向增量同步与图床媒体流式传输接口
1. **元数据双向增量同步**：`POST /api/sync/notes`
   - 请求体：
     ```json
     {
       "since": 1735400000000,
       "clientTime": 1735443605000,
       "changes": [ /* 手机端自上次同步以来新增/修改/删除的 SyncDeskRecord 列表 */ ]
     }
     ```
   - 合并算法（LWW + 冲突零丢失保护）：
     - 若某 `id` 对端不存在：若 `deletedAt == nil` 则直接插入；
     - 若某 `id` 双端均存在：比较 `max(updated, deletedAt ?? 0)`，时间戳较新的一方生效；若双端在同一同步周期内均修改了同一篇笔记的正文且内容不同（`local.updated > since && incoming.updated > since && local.body != incoming.body && incoming.deletedAt == nil`），保留较新版本为主记录，同时自动将另一版本另存为 `「<标题>（同步冲突副本）」` 新 UUID 记录，确保用户任何一字一句绝不丢失！
   - 响应体：
     ```json
     {
       "ok": true,
       "serverTime": 1735443606000,
       "changes": [ /* 电脑端自 since 以来的全量变更（含刚刚生成的冲突副本，供手机端落盘更新） */ ],
       "missingOnServerMedia": ["media/a1b2c3d4....png", "media/e5f60718....mp4"],
       "availableOnServerMedia": ["media/99887766....jpg"]
     }
     ```
2. **上传缺失的图床媒体到电脑**：`PUT /api/sync/media/<filename>`
   - `<filename>` 形如 `a1b2c3d4....mp4`（仅允许十六进制哈希或安全文件名，拒绝路径穿越）。
   - 请求头：`Content-Type: application/octet-stream`, `Content-Length: <bytes>`, `X-Content-SHA256: <sha256>`。
   - 请求体：原始文件二进制流。电脑端流式写入 `NotesVault/media/<filename>` 并校验哈希。
3. **从电脑下载手机缺失的图床媒体**：`GET /api/sync/media/<filename>`
   - 电脑端从 `NotesVault/media/<filename>`（或旧版 SQLite 内嵌图片自动桥接导出）以二进制流式返回，手机端流式写入本地 `NotesVault/media/<filename>`。

---

## 四、跨端剪贴板（电脑 <-> 手机）与常用片段同步

### 1. 电脑端主控配置模型 `ClipboardSyncConfig`
用户在电脑端「设置 → 剪贴板 → 手机剪贴板互通」统一配置，手机连接后自动拉取并遵循该配置：
```json
{
  "enabled": true,
  "maxHistoryCount": 50,
  "syncText": true,
  "syncImage": true,
  "syncVideo": false,
  "syncSnippets": true
}
```
- `maxHistoryCount`: 最大跨端剪贴板历史条数（可选 `20 / 50 / 100 / 200`，默认 `50`），双端超出上限自动按时间 FIFO 裁剪并清理对应孤立媒体缓存。
- `syncText` / `syncImage` / `syncVideo`: 分别控制文本、图片、视频三类剪贴板内容是否参与跨端同步。
- `syncSnippets`: 是否将电脑端维护的「常用片段（分组 + 片段条目）」同步到手机端供快捷输入面板使用（用户按需开关）。

### 2. 跨端剪贴板条目模型 `SyncClipEntry`
```json
{
  "id": "c1a2b3d4-...",
  "origin": "phone",
  "deviceName": "Xiaomi 15",
  "kind": "text",
  "text": "复制的文本或文件说明",
  "mediaId": null,
  "mediaFileName": null,
  "mediaSize": null,
  "mimeType": "text/plain",
  "thumbnailBase64": null,
  "createdAt": 1735444000000
}
```
- `origin`: `"phone"`（来自手机剪贴板）或 `"mac"`（来自电脑剪贴板）。
- `kind`: `"text"` | `"image"` | `"video"`。
- 当 `kind` 为 `"image"` 或 `"video"` 时，`mediaId` 为 `<sha256>.<ext>`，`thumbnailBase64` 为小尺寸 JPEG/PNG 预览缩略图（≤ 24 KB），原图/原视频通过流式媒体接口按需拉取。

### 3. 跨端剪贴板与片段接口
1. **拉取配置、双端剪贴板增量与常用片段**：`GET /api/sync/clipboard/state?since=<ms>`
   - 响应：
     ```json
     {
       "ok": true,
       "serverTime": 1735444005000,
       "config": {
         "enabled": true,
         "maxHistoryCount": 50,
         "syncText": true,
         "syncImage": true,
         "syncVideo": false,
         "syncSnippets": true
       },
       "macItems": [ /* 电脑端按同步类型过滤后的最新剪贴板条目（最多 maxHistoryCount 条） */ ],
       "phoneItems": [ /* 电脑端当前保存的手机剪贴板列表（最多 maxHistoryCount 条） */ ],
       "snippetGroups": [
         { "id": "...", "name": "常用回复", "position": 0 }
       ],
       "snippets": [
         { "id": "...", "groupId": "...", "groupName": "常用回复", "name": "收货地址", "text": "..." }
       ]
     }
     ```
     > 当 `config.syncSnippets == false` 时，`snippetGroups` 与 `snippets` 返回空数组 `[]`。
2. **手机推送新剪贴板内容到电脑**：`POST /api/sync/clipboard/push`
   - 若为图片或视频，手机先调用 `PUT /api/sync/clipboard/media/<mediaId>` 流式上传媒体二进制，再调用 `POST /api/sync/clipboard/push` 提交 `SyncClipEntry` JSON。
   - 电脑端校验 `config.enabled` 及对应类型开关（`syncText` / `syncImage` / `syncVideo`）后，写入电脑端独立的**「手机剪贴板」**存储区，按 `maxHistoryCount` 裁剪，并在电脑剪贴板浮窗（`ClipPopup`）与工作台剪贴板页的「手机」分区实时展示！
3. **剪贴板媒体流式上传与下载**：
   - `PUT /api/sync/clipboard/media/<mediaId>`（手机上传图片/视频原文件流）
   - `GET /api/sync/clipboard/media/<mediaId>`（手机下载电脑端复制的图片/视频原文件流）

---

## 五、双原生移动端工程架构与体验要求

1. **Android 原生独立工程（`mobile-android/`，Kotlin + Jetpack Compose + Material 3）**
   - **轻量后台常驻前台服务（`PuarSyncForegroundService`）**：采用 `foregroundServiceType="dataSync"` 极低功耗常驻，通知栏简洁展示连接状态与快捷操作（「发送当前剪贴板」「展开速贴面板」「暂停服务」），同一局域网下自动发现电脑并免密重连。
   - **手机端悬浮快捷剪贴板面板（Floating Quick-Paste Overlay）**：支持开启轻量边缘吸附悬浮球（`SYSTEM_ALERT_WINDOW`）及通知栏快捷磁贴（`TileService`）；点击悬浮球立即展开半透明卡片面板，支持切换「电脑剪贴板 / 手机剪贴板 / 常用片段（开启同步时）」与搜索；点击条目优先通过可选无障碍输入辅助（`AccessibilityService` `ACTION_SET_TEXT` / `ACTION_PASTE`）直接填入当前焦点输入框，未开启无障碍时自动写入系统剪贴板并弹出轻提示。
   - **原生文件快传 + 原生 Todo & Markdown 本地图床笔记**：完整支持拍照/相册图片视频插入 Markdown 笔记、本地 `NotesVault/media` 目录存储、离线编辑与连上电脑后自动双向增量同步。

2. **iOS 原生独立工程（`mobile-ios/`，Swift 6 + SwiftUI）**
   - **独立原生 SwiftUI 应用 + 共享 App Group 存储**：实现与 Android 端一致的局域网 UDP/Bonjour 自动发现、一次扫码/密码配对后永久同网自动连接、大文件/相册原图视频流式快传、Todo 优先级管理与 Markdown 本地目录图床（`NotesVault/notes` + `NotesVault/media` 图片/视频/文本）自动双向同步。
   - **iOS 快捷剪贴板与常用片段输入方案**：除了主 App 内的「跨端剪贴板速用面板」与系统「分享扩展 / 快捷指令」外，内置原生 **iOS 自定义快捷键盘扩展（`PuarKeyboardExtension`）**，通过 App Group 实时共享已同步的「电脑剪贴板」「手机历史」与「常用片段」，用户在微信、备忘录、浏览器等任意输入框轻点输入法切换即可展开面板一键点击直接上屏输入文本或复制图片！
