# Puar 原生 iOS 客户端（`mobile-ios/`）

基于 **Swift 6 + SwiftUI + App Group + 原生自定义快捷键盘扩展（`PuarKeyboardExtension`）** 构建的独立原生 iOS 客户端，100% 遵循 [Puar 跨端互联与同步协议规范（v2）](../docs/13-cross-device-sync-protocol.md)，视觉审美对齐 Puar 的 **Handwork 松青手作品牌**温润原生清雅风格（自适应深色与浅色外观）。

---

## 一、三大核心能力

### 1. 双向高速流式快传 + 一次授权永久同网自动连接
- **双通道局域网自动发现**：通过 POSIX BSD UDP 套接字监听 `52311` 端口广播并主动发送 `puar_drop_probe` 嗅探包，同时使用 Apple `Network.framework` 的 `NWBrowser` 浏览 Bonjour `_http._tcp` 服务，并通过 `NWPathMonitor` 感知 Wi-Fi 状态变化。
- **一次授权、无感自动重连**：支持原生 `AVCaptureSession` 相机一码通扫二维码（兼容 `puardrop://pair?...` 与 `http://host:port/?...`）、6 位连接密码配对（`POST /api/pair`）与手动 IP 输入。首次授权后在 iOS `Keychain` 与 App Group 安全持久化 `(deviceId, deviceName, token, lastHosts, port)`；此后同一局域网下由 Swift 6 `AutoReconnectActor` 并发核验 `deviceId` 并携带 `Bearer <token>` 调用 `GET /api/ping` 自动免密重连，连上后自动触发笔记与剪贴板双向同步。
- **流式大文件互传**：
  - **iPhone 发 Mac**：支持 `PhotosPicker` 多选系统相册照片与 4K 原画视频（基于 `FileTransferable` 流式拷贝零内存峰值）、系统「文件」多选器以及从其他应用「分享 → 用 Puar 打开」直达发送，通过 `URLSession.uploadTask(with:fromFile:)` 分块流式上传并支持 `GET /api/upload/receipt` 防重预检。
  - **Mac 发 iPhone**：支持 `GET /api/outbox` 待收列表、图片缩略图 `/api/outbox/thumb/<id>`、在线灯箱与 `AVPlayer` 音视频预览 `/api/outbox/preview/<id>`、`URLSession.downloadTask` 单文件流式下载与多文件 ZIP 归档下载，完成后自动 `POST /api/outbox/ack` 签收并支持 `ShareLink` 一键导出保存。

### 2. Todo 与 Markdown 笔记（`NotesVault/` 本地图床 + 双向增量同步）
- **原生待办清单**：支持 1-3 档优先级配色梯度（朱砂红 / 琥珀橙 / 霁青蓝）、排序权重调整、计划提醒日期时间、触感勾选完成与关联 Markdown 笔记一键跳转。
- **Markdown 笔记与本地目录图床**：
  - 严格采用 `NotesVault/notes/<id>.md` 与 `NotesVault/media/<sha256>.<ext>` 本地目录结构（同时开启 `UIFileSharingEnabled` 方便在 iOS「文件」应用中查看）。
  - 支持相机拍照、录制视频与系统相册选图/选视频，通过 `CryptoKit.SHA256` 流式计算哈希存入 `media/` 目录，并以 `![说明](media/<sha256>.<ext>)` 和 `![video](media/<sha256>.<mp4|mov>)` 标准相对路径写入正文；支持全屏双指缩放原图查看与原生 `AVKit.VideoPlayer` 内联播放。
- **双向自动增量同步**：支持完全离线增删改查；连上电脑后自动调用 `POST /api/sync/notes`（含 `deletedAt` 软删除墓碑与并发修改正文自动派生 `「<标题>（同步冲突副本）」` 零丢失保护）以及 `PUT/GET /api/sync/media/<filename>` 流式媒体同步。

### 3. 跨端剪贴板、常用片段与原生自定义快捷键盘扩展（`PuarKeyboardExtension`）
- **遵循电脑端主控策略**：连接电脑后自动拉取 `GET /api/sync/clipboard/state`，按 `maxHistoryCount` 容量上限自动 FIFO 裁剪缓存与清理孤立媒体文件，按 `syncText / syncImage / syncVideo` 类型过滤推送（图片生成 ≤ 24 KB JPEG 缩略图并流式上传至 `PUT /api/sync/clipboard/media/<mediaId>`），按 `syncSnippets` 同步电脑端常用片段分组与条目。
- **任意输入框一键上屏（`PuarKeyboardExtension`）**：主应用与键盘扩展通过 App Group（`group.com.tiwei.puar.shared`）实时共享已同步数据库与媒体文件。用户在微信、备忘录、浏览器等任意 App 输入框轻按地球键切换到 **「Puar 跨端速贴」** 键盘，即可直接浏览「电脑剪贴板 / 手机历史 / 常用片段」，轻点条目直接调用 `textDocumentProxy.insertText(...)` 上屏输入文本或一键复制原图（开启完全访问后还可在键盘内直接刷新拉取电脑端最新剪贴板）。

---

## 二、模块化工程结构

```text
mobile-ios/
├── PuarMobile.xcodeproj/          # Xcode 多 Target 工程（主应用 + 键盘扩展 + 单元测试）
├── Packages/
│   └── PuarShared/                # Swift 6 跨进程共享核心包（主应用与键盘扩展共用）
│       ├── Package.swift
│       ├── Sources/PuarShared/
│       │   ├── PuarProtocolModels.swift
│       │   ├── PuarApiClient.swift
│       │   ├── AutoReconnectAndDiscovery.swift
│       │   ├── SecureAppGroupStore.swift
│       │   ├── NotesVaultAndMergeEngine.swift
│       │   └── ClipboardPolicyEngine.swift
│       └── Tests/PuarSharedTests/
│           └── PuarSharedTests.swift
├── PuarMobile/                    # iOS 原生 SwiftUI 主应用 Target
│   ├── PuarMobileApp.swift
│   ├── Theme/HandworkTheme.swift
│   ├── Workspace/PuarMobileViewModel.swift
│   ├── Views/                     # 快传、待办、Markdown 笔记、剪贴板与扫码配对视图
│   ├── Info.plist
│   └── PuarMobile.entitlements
├── PuarKeyboardExtension/         # iOS 原生自定义快捷输入键盘扩展 Target
│   ├── KeyboardViewController.swift
│   ├── Info.plist
│   └── PuarKeyboardExtension.entitlements
└── PuarMobileTests/               # iOS Simulator 宿主应用集成单元测试
    └── PuarMobileAppTests.swift
```

---

## 三、本地编译与单元测试

环境要求：macOS + Xcode 16+（Swift 6 工具链）+ iOS Simulator。

```bash
# 1. 快速运行共享核心引擎 SwiftPM 全链路单元测试
cd mobile-ios/Packages/PuarShared
swift test

# 2. 使用 xcodebuild 构建 iOS Simulator 主应用、自定义键盘扩展并运行模拟器单元测试
cd ../..
xcodebuild -project PuarMobile.xcodeproj \
  -scheme PuarMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGNING_ALLOWED=NO \
  test
```
