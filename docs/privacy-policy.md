# Puar 隐私政策 / Privacy Policy

**生效日期 / Effective Date：2026-12-08**  
**开发者 / Developer：Jiangxi Tiwei Technology Co., Ltd.（唯体）**  
**适用产品 / Applicable Apps：Puar（macOS）与 Puar 快传 / Puar Drop（iOS / Android / Web H5）**

---

## 一、中文版隐私政策

### 1. 我们的隐私承诺
Puar 坚持**本地优先、零广告、零追踪**的设计原则。我们不运营任何收集用户个人数据的云端服务器，不要求注册账号，也不会向任何第三方出售、共享或传输你的个人资料。

### 2. 本地数据与权限使用说明
所有核心效率功能均在你的设备本地或同一局域网内完成：
- **屏幕截图、屏幕贴图与本地 OCR**：仅在你主动触发快捷键或按钮时获取所选屏幕区域内容，文字识别完全由系统 Apple Vision 框架在本机离线完成，图像不会上传至我们的服务器。
- **快捷剪贴板与常用片段**：剪贴板历史功能默认关闭。开启后，记录仅保存在你本机磁盘中，并自动过滤标记为敏感的内容及受支持的密码管理器来源（如 Apple 密码、1Password、Bitwarden、KeePassXC）。你可以随时清空历史或排除特定应用。
- **待办与 Markdown 笔记**：全部数据仅存储在本机应用支持目录，支持随时导出与删除。
- **录屏与录音**：仅在你主动点击开始录制时访问屏幕、系统音频或麦克风，录制文件直接写入你指定的本地目录。
- **局域网双向快传（App 与内嵌 H5 网页版）**：仅在你手动开启快传服务时使用局域网与摄像头（扫码配对）权限。文件与快捷文本仅在同一局域网的配对设备间点对点直传，不经过任何外部云端服务器。
- **窗口管理与显示器亮度**：仅在获得你的辅助功能授权后调整前台窗口布局，不读取或记录任何输入内容。

### 3. 用户自行配置的第三方 AI 翻译服务
- Puar **不内置**任何开发者托管的 AI 服务或预设 API 密钥。
- 仅当你主动在「设置 → AI 服务」中添加自己的 API 端点（如 OpenAI、Anthropic、DeepSeek 或本机模型服务）并主动触发翻译时，待翻译的文本片段才会被直接发送至你自行配置的服务提供商。
- 你填写的 API Key 仅加密保存在本机 macOS 系统钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），绝不会上传给开发者。

### 4. 数据收集与第三方追踪
- 我们**不收集**任何设备标识符、使用行为统计、崩溃遥测、位置信息、通讯录或广告 ID。
- 应用内不包含任何第三方广告 SDK 或分析 SDK。
- 开源版本中的“检查更新”功能仅向公开的 GitHub Releases 接口发起只读查询，不附带个人身份信息（App Store 发行版本由 App Store 统一管理更新）。

### 5. 联系我们
如对本隐私政策有任何疑问或建议，请通过以下方式联系我们：
- GitHub Issues：[https://github.com/ctop007/Puar/issues](https://github.com/ctop007/Puar/issues)

---

## 二、English Version

### 1. Our Privacy Commitment
Puar is built with a **local-first, zero-ad, zero-tracking** philosophy. We do not operate cloud servers that collect your personal data, we do not require account registration, and we never sell or share user data with third parties.

### 2. Local Processing & System Permissions
- **Screenshot, Pin & Local OCR**: Screen capture is triggered strictly by user action. Text recognition runs 100% locally via Apple Vision.
- **Clipboard & Snippets**: Clipboard history is disabled by default. When enabled, items are stored exclusively on your local Mac and automatically exclude sensitive entries and recognized password managers.
- **To-Do & Markdown Notes**: Stored strictly on your local device.
- **Screen & Audio Recording**: Accessed only when you explicitly start a recording, saving directly to your chosen local folder.
- **LAN File Transfer (App & Embedded Web H5)**: Operates strictly peer-to-peer within your local Wi-Fi network without any cloud relay. Camera permission is used solely for scanning pairing QR codes.

### 3. User-Configured AI Translation Services
Puar does not bundle developer-hosted AI endpoints or API keys. Only when you explicitly configure your own API endpoint and key in Settings and initiate a translation will the selected text be sent directly to your chosen provider. API keys are stored exclusively in the local macOS Keychain.

### 4. Data Collection & Analytics
We collect **no personal data**, **no analytics**, and include **no advertising or tracking SDKs**.

### 5. Contact
For privacy inquiries, please contact us via GitHub Issues: [https://github.com/ctop007/Puar/issues](https://github.com/ctop007/Puar/issues).
