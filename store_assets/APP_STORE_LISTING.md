# Puar · App Store Connect 上架全套文案与合规填表手册

> **目录说明**：
> - macOS 高清宣传截图（6 张，精确 `2880 × 1800px` RGB 无透明通道）：`store_assets/macos/01-*.png` ～ `06-*.png`
> - iOS 高清宣传截图（4 张，精确 `1290 × 2796px` RGB 无透明通道）：`store_assets/ios/01-*.png` ～ `04-*.png`
> - App Store 标准 1024×1024 无透明通道图标：`store_assets/icons/AppIcon-1024-RGB.png`
> - 隐私政策 URL（推送后直接生效）：`https://github.com/ctop007/Puar/blob/main/docs/privacy-policy.md`
> - 技术支持 URL（推送后直接生效）：`https://github.com/ctop007/Puar/blob/main/docs/support.md`

---

## 一、macOS App Store 填写文案（简体中文 · Chinese Simplified）

### 1. App Information（左侧 App Information 页面）
- **Name（名称，≤30 字符）**：`Puar`（或 `Puar - 原生效率工具箱`）
- **Subtitle（副标题，≤30 字符）**：`截图贴图、剪贴板与局域网快传`（14 字，精准覆盖核心搜索词）
- **Primary Category（主类别）**：`Productivity`（效率）
- **Secondary Category（次类别）**：`Utilities`（工具）
- **Age Rating（年龄分级）**：全部选 `None` → 评定为 **4+**
- **Privacy Policy URL**：`https://github.com/ctop007/Puar/blob/main/docs/privacy-policy.md`

### 2. Promotional Text（宣传文本，≤170 字符，当前页面最下方输入框）
> 当前字数：115 字符（安全低于 170 上限，无需重新提交审核随时可改）

```text
把常用 Mac 效率工具收进一个轻量菜单栏：纯 Swift 原生打造，集成精准截图与贴图、本地 OCR 与原位翻译、光标旁快捷剪贴板、Markdown 笔记待办、录屏录音，以及零安装扫码直连的局域网双向快传。无广告，本地优先。
```

### 3. Description（应用描述，≤4000 字符）
```text
Puar 是一款专为 macOS 打造的原生轻量全能效率工具箱。告别繁杂的多款驻留软件与臃肿框架，用纯 Swift、AppKit 与 SwiftUI 将日常高频的截图、标注、翻译、剪贴板、待办笔记、录屏录音与跨设备局域网快传优雅地收纳进菜单栏与统一工作台。

【核心功能一览】

■ 精准截图、矢量标注与桌面贴图
• 悬停自动识别窗口边界，单击选中或自由框选，配备像素级放大镜并支持按 C 一键吸色复制 HEX。
• 支持箭头、矩形、文字（可设背景色）、步骤序号圆点与马赛克打码，所有标注均可二次编辑。
• 内置 Apple Vision 本地离线 OCR 取字；一键将参考图钉在桌面任意角落，支持缩放、透明度调节与贴图库回溯。

■ 截图原位翻译 & 划词翻译
• 框选屏幕外文画面，译文直接原位覆盖在原文上方，阅读英文文档、UI 界面与技术手册无需来回切窗。
• 在任意应用选中文字按快捷键即可呼出划词浮窗，支持图钉固定、100 种目标语言互换与系统语音朗读。
• 支持接入你自行配置的 OpenAI、Anthropic、DeepSeek 或本机模型服务，密钥仅保存在本机 macOS 钥匙串。

■ 局域网双向快传（兼容 iOS 相机扫码 H5 网页版与移动 App）
• 同一 Wi-Fi 下高速点对点传输，不经任何云端服务器，不限速、不压缩画质。
• 一码通扫：iPhone 原生相机或浏览器扫一扫即可打开内嵌 H5 网页版，免安装实现相册原图、大视频与任意文档双向互传，并支持快捷发送文字直接写入 Mac 剪贴板。
• 配合访达右键「快传到手机」，一步把电脑文件送达手机端。

■ 快捷剪贴板与常用片段库
• 在输入光标旁就近弹出历史列表，或沿屏幕边缘展开横向卡片架，键盘上下选择极速取用。
• 自动识别 HEX / RGB / RGBA 色值并呈现色卡，支持多行文本压成单行复制。
• 支持常用片段分组管理、从 Clipy 导入以及 JSON 导入导出；剪贴板历史默认关闭，开启后自动跳过主流密码管理器与敏感内容。

■ 待办速记与双栏 Markdown 笔记
• 时间轴行内速记待办与今日完成进度，支持待办与关联笔记双向跳转。
• 宽屏编辑支持实时分屏预览 Markdown，代码块一键复制，全部资料本地离线保存并支持随时导出。

■ 录屏录音、窗口管理与外接屏亮度
• 自由录制选区、窗口或全屏，按需采集系统声音、麦克风与鼠标点击高亮，意外中断支持草稿恢复导出。
• 内置 18 组窗口分屏快捷键与拖动贴边毛玻璃吸附预览，支持按应用排除。
• 支持多显示器亮度同步调节与低段柔和压暗，护眼办公更舒适。

■ 访达右键助手
• 在访达右键一键拷贝路径、复制文件名、使用指定常用软件打开、新建常用文档，并支持将高频软件固定在第一层菜单。

【为什么选择 Puar？】
• 原生极速：纯 Swift 编写，按需懒加载各功能模块，低内存安静常驻。
• 双色手作美学：原生适配浅色、深色与跟随系统，支持自定义主题色。
• 隐私至上：无账号注册、无商业广告、无后台数据追踪，你的文件与剪贴板始终留在本地。
```

### 4. Keywords（关键词，≤100 字符，英文逗号分隔，不加空格）
> 当前长度：96 字符（精准覆盖高频搜索词）

```text
截图,贴图,OCR,截图翻译,划词翻译,剪贴板,片段,录屏,窗口管理,分屏,局域网快传,文件传输,Markdown笔记,待办,右键助手,显示器亮度,效率工具,菜单栏,Puar
```

### 5. What's New in This Version（新版本说明，1.0 首次上架）
```text
Puar 1.0 正式上线！
• 纯 Swift 原生 macOS 效率工具箱，集成截图贴图、原位翻译、快捷剪贴板、待办笔记、录屏录音与窗口管理。
• 内置零安装移动 H5 网页版局域网双向快传，手机扫码即可与 Mac 高速互传原图、视频、文档与文字。
• 适配浅色/深色外观与自定义主题色，坚持本地优先与隐私零追踪。
```

### 6. Support / Marketing / Copyright
- **Support URL**：`https://github.com/ctop007/Puar/blob/main/docs/support.md`
- **Marketing URL（选填）**：`https://github.com/ctop007/Puar`
- **Copyright（版权）**：`2026 Jiangxi Tiwei Technology Co., Ltd.`

---

## 二、英文版文案（English U.S.，如同步上架海外区）

- **Name**：`Puar - Native Mac Toolbox`
- **Subtitle**：`Capture, Clipboard & LAN Drop`（29 chars）
- **Promotional Text**（152 chars）：
  `All your daily Mac utilities in one lightweight menu bar app: screenshot & pin, local OCR translation, clipboard snippets, Markdown notes, and LAN file drop.`
- **Keywords**（97 chars）：
  `screenshot,snip,pin,ocr,translate,clipboard,snippets,screen recorder,window manager,file transfer`
- **Description**：
  ```text
  Puar is a fast, native macOS productivity toolbox crafted entirely with Swift, AppKit, and SwiftUI—zero Electron overhead, zero ads, and local-first by design.

  KEY FEATURES
  • Screenshot, Annotation & Pin: Window hover capture, pixel magnifier with HEX color picker, editable arrows/text/mosaic annotations, on-device Vision OCR, and floating desktop pins.
  • On-Image & Selection Translation: Select any region on screen to overlay translations in place, or translate highlighted text with your own OpenAI, Anthropic, DeepSeek, or local model API keys stored securely in macOS Keychain.
  • Peer-to-Peer LAN File Drop (App & Web H5): Send uncompressed photos, 4K videos, files, and clipboard text between your Mac and any phone over local Wi-Fi—just scan the QR code with iPhone Camera to launch the built-in mobile web interface without installing anything.
  • Quick Clipboard & Snippets: Pop up history right beside your text cursor, auto-preview HEX/RGB color swatches, organize reusable snippets, and automatically skip recognized password managers.
  • To-Do & Markdown Notes: Quick inline task capture linked with local Markdown notes and split live preview.
  • Screen Recording, Window Snapping & Display Brightness: Record screen with system audio/mic, arrange windows with 18 shortcuts or edge snapping, and sync brightness across displays.
  ```

---

## 三、iOS 伴侣版（Puar 快传 / Puar Drop）补充文案

如果你后续点击左侧 **Add Platform → iOS** 单独或合并上架 iOS 版：
- **Name**：`Puar 快传`（或 `Puar Drop - 局域网文件快传`）
- **Subtitle**：`Mac 与手机局域网高速双向互传`
- **Promotional Text**：
  `纯局域网点对点高速快传：免云端、不限速、不压缩画质。扫一扫连接电脑端 Puar，相册原图、4K 录屏与任意文档秒速双向送达，首次配对后永久免密直连。`
- **Keywords**（85 字符）：
  `局域网快传,文件传输,传文件,隔空投送,相册备份,跨设备传输,电脑传手机,无线传输,Puar,PuarDrop,AirDrop替代,大文件传输`

---

## 四、App Privacy（隐私营养标签）勾选指南

在左侧 **App Store → App Privacy** 中：
1. 点击 **Get Started**
2. 问题「Do you or your third-party partners collect data from this app?」→ 选择 **`No, we do not collect data from this app`**（不收集任何用户数据）。
3. 确认保存并点击 **Publish**，商店页将显示最受用户信赖的 **“Data Not Collected（不收集数据）”** 徽章。

---

## 五、App Review Notes（审核备注，直接复制到 App Review Information → Notes）

```text
Thank you for reviewing Puar!

1. No Account Required:
All core features work locally out of the box without sign-in.

2. Privacy & Permissions:
- Screen Recording permission is requested only when the user triggers Screenshot, OCR Translation, or Screen Recording.
- Microphone permission is requested only when microphone recording is enabled.
- Local Network permission is used strictly when the user turns on "LAN Transfer" to transfer files over local Wi-Fi with their own phone or browser.
- Accessibility permission is optional and used only for window snapping / direct paste if enabled by the user.

3. Bring-Your-Own AI Translation:
Puar does NOT include any built-in AI API keys or hosted AI backend. OCR runs 100% locally via Apple Vision. Online translation only works if the user voluntarily configures their own API endpoint and key in Settings -> AI Services.

4. Testing LAN Transfer:
Open the "局域网快传" (LAN Transfer) tab in Puar, toggle the switch ON, and visit the displayed local URL (e.g., http://<Mac-IP>:52310) in Safari on the same Mac or an iPhone on the same Wi-Fi to test bidirectional file & text transfer.
```

---

## 六、重要审核合规提醒（针对你截图中出现的两条提示 & Mac App Store 规则）

在正式点击 **Add for Review** 提交前，务必核对以下 4 项关键合规点：

1. **截图顶部提示 1 & 2（中国大陆区安全评估 & AIGC 声明）**：
   - 你截图里显示了 Apple 的两条蓝色通知：**Security Assessment** 与 **AIGC Services Declaration**（涉及中国大陆区上架）。
   - 如果你的 App 仅**工具调用用户自填 API（BYOK）且不自带生成式 AI 服务**，请在左侧 **App Compliance** 中如实勾选「不提供内置 AIGC 服务 / 不在中国大陆提供生成式 AI 服务」（或者首版可先在 **Pricing and Availability** 中先勾选海外区过审，待中国大陆区备案/合规材料齐备后再开启中国大陆区，这样审核最快！）。
2. **Mac App Store 沙盒（App Sandbox）与功能裁剪提醒**：
   - Mac App Store 强制要求应用启用 **App Sandbox**（`com.apple.security.app-sandbox = true`），且**禁止**在 App Store 包内附带以下能力：
     - 内置 Mihomo 代理核心、TUN 虚拟网卡与提权助手（`/Library/PrivilegedHelperTools`）—— **提交 Mac App Store 的构建包必须移除代理模块与特权助手**，否则会触发 Guideline 2.4.5 / 5.4 直接拒审（GitHub Releases 独立公证版可保留完整功能）。
     - 应用内自更新下载替换 `.app`（`AppUpdater`）—— Mac App Store 规定更新只能走 App Store（Guideline 2.4.5(iv)），提交商店版时需屏蔽应用内自动下载替换按钮。
   - **如果你希望我下一步帮你一键生成一个「Mac App Store 沙盒专版编译开关（`APP_STORE` 宏）」**，自动剥离代理内核、特权助手与自更新逻辑、补齐 Xcode 工程与沙盒 entitlements 以便直接 `xcodebuild archive` 上传 App Store Connect，随时告诉我！
3. **版本号同步**：
   - 你当前 App Store Connect 建的是 `Version 1.0`，上传构建时确保 `CFBundleShortVersionString` 与 App Store Connect 上设置的版本号一致（可把 App Store Connect 页面版本号改为 `1.8.0`，或打包时设为 `1.0.0`）。
4. **应用图标无透明通道**：
   - 上传图标请务必使用已为你转换好的 24-bit RGB 图标：`store_assets/icons/AppIcon-1024-RGB.png`（无 Alpha 通道）。
