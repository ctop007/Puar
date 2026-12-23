<p align="center">
  <img src="Resources/AppIcon.png" alt="Puar 应用图标" width="96" height="96">
</p>
<h1 align="center">Puar · 极轻量的 macOS 原生全能工具箱</h1>
<p align="center">极省内存、原生顺滑：只需 1~2 个快捷键，轻松搞定 80% 的日常效率场景。</p>
<p align="center">
  <img src="https://img.shields.io/badge/macOS-15.0%2B-2E7D5B?style=flat-square" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Swift-6.0%20Native-F05138?style=flat-square" alt="Swift 6">
  <img src="https://img.shields.io/badge/Zero%20Electron-超低内存常驻-2E7D5B?style=flat-square" alt="Zero Electron">
  <img src="https://img.shields.io/badge/Android-Flutter%20伴侣应用-02569B?style=flat-square" alt="Android Companion">
  <img src="https://img.shields.io/badge/Web%20H5-零安装扫码快传-4CAF82?style=flat-square" alt="Web H5 Drop">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License"></a>
</p>
<p align="center">
  <a href="#为什么选择-puar">为什么选择 Puar</a> ·
  <a href="#核心功能全景">核心功能</a> ·
  <a href="#局域网双向快传app--移动-h5-网页版">局域网快传与 H5</a> ·
  <a href="#下载与安装">下载安装</a> ·
  <a href="#快捷键设计极简默认按需扩展">快捷键</a> ·
  <a href="#从源码构建">源码构建</a> ·
  <a href="#参考与致谢">参考与致谢</a>
</p>

<p align="center">
  欢迎用微信扫码加入 <strong>Puar 项目讨论群</strong>，分享用法、反馈问题、聊聊新想法。<br>
  <img src="docs/images/puar-wechat-group.png" alt="Puar 项目讨论群微信二维码，12 月 29 日前有效" width="280">
</p>

---

## 为什么选择 Puar

很多 Mac 用户的菜单栏常年挂着七八个独立工具：一个截图、一个贴图、一个翻译、一个剪贴板、一个分屏、一个调亮度、一个录屏、一个传文件……不仅吃掉大量内存和后台电量，还要死记硬背十几套互相冲突的快捷键。

**Puar 想把这件事彻底做轻：**

- **🚀 极省内存，零 Electron 臃肿运行时**：桌面端由纯 **Swift + AppKit + SwiftUI** 原生打造，零第三方 Swift 包依赖；一个轻量常驻应用替代 7+ 款独立工具。录屏、代理内核、局域网快传等模块均**按需懒加载**，关闭即完全释放，不占后台内存与端口，8GB / 16GB 内存 Mac 也能轻松常驻。
- **⌨️ 只需 1~2 个快捷键，覆盖 80% 高频场景**：**告别背诵十几个组合键的心理负担，也不再与系统或 IDE 快捷键冲突。** 开箱默认仅保留两个最顺手的快捷键：
  - 按 **`⌃⌥A`（区域截图）**：一个动作直达几乎所有视觉操作——框选后在紧凑悬浮工具栏中一步完成 **标注、原位截屏翻译、本地 OCR 取字、桌面贴图、选区录屏、保存与分享**（鼠标悬停实时显示中文功能提示，零上手门槛）。
  - 按 **`⌃⌥S`（划词翻译）**：任意应用中选中外文即刻就近弹出译文浮窗，支持**直接点击原文编辑并回车重译**、图钉固定与系统语音朗读。
  - 其余功能（剪贴板、窗口分屏、录屏/录音、待办笔记、快传、亮度、网络代理）均可在菜单栏面板一键点用，也可在「设置 → 快捷键」中**按需自由绑定**。
- **🎨 统一松青手作视觉与隐私优先**：支持浅色 / 深色 / 跟随系统外观与自定义主题色；OCR、剪贴板历史、常用片段、待办笔记与局域网快传全部本地/局域网运行，无云端中转；AI 服务内置主流官方厂商目录，填入你自己的 API Key 即可使用，密钥安全存入 macOS 系统钥匙串。
- **🔄 双端应用内自动更新**：macOS 端与 Android 伴侣端均内置 GitHub Releases 检查更新与下载升级能力，新版本一键覆盖重启，无需手动搬运安装包。

---

## 核心功能全景

| 模块 | 替代常见工具 | 在 Puar 中可以做什么 |
| --- | --- | --- |
| **截图与屏幕贴图** | CleanShot X、Snipaste | `⌃⌥A` 一键呼出：悬停自动识别窗口、自由框选、像素放大镜按 `C` 吸色复制 HEX；紧凑悬浮工具栏（带实时功能提示）一站式支持矩形/椭圆/箭头/画笔/荧光笔/文字（含背景色）/序号/表情/马赛克打码、**原位截屏翻译**、**Apple Vision 本地 OCR 取字**、**选区录屏**与**桌面贴图**。 |
| **划词与多引擎翻译** | Bob | 任意应用选中文字按 `⌃⌥S` 就近弹出译文浮窗，支持**原文直接编辑并回车重新翻译**、图钉固定、语言互换、系统语音朗读；支持可选**选中文字后显示快捷翻译小图标（全应用兼容，点击即译不抢焦点）**；内置主流官方 AI 服务预设目录（填 API Key 即用，支持 OpenAI / Anthropic / Gemini / DeepSeek / 通义 / 智谱及本机模型），支持依次故障切换或多服务同时对照。 |
| **快捷剪贴板与片段库** | Clipy、Paste | 参考 Clipy 的高密度跟随式列表（默认展示 15 条，可在设置或面板中自由配置 8~30 条高度）与屏幕边缘卡片架双形态；支持**使用后自动移至最前**（可配置开关）、自动识别 HEX/RGB/RGBA 色卡、多行压单行复制、常用片段分组与 Clipy 导入；自动排除密码管理器。 |
| **局域网双向快传** | AirDrop、LocalSend | 支持 **Android 原生伴侣 App** 与 **移动 H5 网页版** 双形态。局域网自动发现 + Bonjour `.local` 零配置 + 一码通扫配对；支持 GB 级大文件流式直传不爆内存、访达右键「快传到手机」、手机分享菜单直达与快捷发文字写入 Mac 剪贴板；系统休眠自动暂停广播省电。 |
| **访达右键助手** | 超级右键 / 右键助手 | 内置 FinderSync 扩展：在访达右键一键拷贝路径、复制文件名、使用指定软件打开、新建常用文档，以及直接将选中文件 **「快传到手机」**；完美适配深浅色菜单图标。 |
| **窗口管理** | Magnet、Rectangle | 拖动窗口贴边即现松青毛玻璃预览并自动吸附，拖离还原原尺寸；支持 18 种半屏、四分屏、三分屏、居中、最大化与跨屏布局，快捷键全部按需绑定、不抢占系统组合键。 |
| **录屏与录音** | QuickTime、iShot | 自由录制选区、窗口或全屏，独立紧凑录音面板，按需采集系统内录声音、麦克风与鼠标点击高亮；可设默认直存目录，快捷键二次触发自动保存，异常中断支持草稿恢复。 |
| **显示器亮度控制** | BetterDisplay、m1ddc | Apple Silicon 外接屏默认启用硬件 DDC/CI 背光（VCP 0x10）+ 显卡硬件色彩查找表（LUT）联合调光，上半段调物理背光、下半段缩放显卡硬件 LUT 平滑压至 0% 全黑（所有屏幕同时全黑时按 Esc 恢复至 25%）；无硬件 LUT 的屏幕支持透点半透明压暗，支持多屏同步调节。 |
| **待办与 Markdown 笔记** | Things 3、Bear | 时间轴行内速记待办、今日进度追踪、待办与笔记双向关联；宽屏支持 Markdown 实时分屏预览与代码块一键复制，本地导出备份。 |
| **智能网络代理（Mihomo）** | Clash Verge 等 | 内置官方 Mihomo v1.19.34 独立进程；支持多订阅导入（兼容主流 Clash YAML 与 `VLESS` / `Hysteria2`（含端口跳跃）/ `Trojan` / `VMess` / `Shadowsocks` / `TUIC` / `AnyTLS` 分享链接）与正则分组、内置国内通用直连规则预设、高并发滑动窗口测速、节点热切换、TUN 虚拟网卡（特权助手免密授权与退出路由自动回收）以及无界面时自动降频低功耗采样。 |
| **开箱引导与工作台** | Raycast 入口、Sparkle | 首次启动提供独立权限分步引导；支持原生 `SMAppService` + `LaunchAgent` 可靠开机自启；支持可选**最小化或关闭窗口后自动隐藏程序坞图标**；Bento 工作台按 `⌘K` 呼出全域命令面板，菜单栏实时显示双行等宽网速，内置软件一键检查更新与重启升级。 |

---

## 局域网双向快传（App + 移动 H5 网页版）

为了覆盖 Android 高频用户与 iOS / 临时跨设备用户，Puar 提供了「原生伴侣 App + 内嵌移动 H5 网页版」双端一体的局域网快传方案：

从访达或工作台发送文件时，每台当前已连接的手机都会收到一份。工作台、快传页和菜单栏可查看已连接设备。只有历史配对记录的手机不会自动收到文件。

### 1. 移动 H5 网页版（iPhone 相机扫码即用 · 零安装）

- **一码通扫**：开启电脑端「局域网快传」后，无论是 **iPhone 原生相机 / 微信 / Safari**，还是 **Puar 快传 Android App**，扫描同一个二维码即可直接配对连接。
- **零配置直达**：内置 Bonjour（`_http._tcp`）局域网广播，支持通过 `http://<Mac主机名>.local:52310` 访问；配对凭证自动保存，二次打开免密重连。
- **流畅体验**：流式直传大体积相册视频不爆浏览器内存，实时展示进度与速率；电脑端发来的文件一键保存并回执送达；顶部内置「发文字」一键推送至 Mac 剪贴板。
- 详细设计请参阅：[移动 H5 网页版快传策划与设计文档](docs/12-web-h5-transfer-design.md)。

### 2. Android 伴侣 App（Puar 快传）

- **前台服务后台保活**：运行时启动 Android `dataSync` 前台服务并持有轻量 Wi-Fi / 唤醒锁，切后台或锁屏依然稳定收发大文件。
- **系统分享直达**：在手机相册或文件管理器中点击系统「分享 → Puar 快传」，一步发送到已信任电脑。
- **应用内检查更新与安装**：内置 GitHub Releases 版本检测与 APK 下载，直接调起系统安装器完成升级。
- 移动端工程详情请参阅：[mobile/README.md](mobile/README.md)。

---

## 下载与安装

前往本仓库的 [**GitHub Releases**](https://github.com/ctop007/Puar/releases) 页面获取最新版本：

1. **macOS 桌面端（Apple Silicon，macOS 15+）**
   - 下载 `Puar-macOS-*.dmg`（双击拖入「应用程序」）或 `Puar-macOS-*.zip`（解压得到 `Puar.app`）。
   - 后续可在应用内 **「设置 → 关于 → 软件更新」** 或菜单栏 **「Puar → 检查更新…」** 一键检查、下载并自动重启升级。
2. **Android 伴侣端（Puar 快传）**
   - 下载 `PuarDrop-Android-*.apk` 安装到手机，后续在 App 内「设置与更新」直接升级。
3. **iOS / 其他设备（无需安装）**
   - 打开电脑端「局域网快传」，用 iPhone 相机扫码在 Safari 打开即可双向互传文件与文字。

> **关于 macOS 首次打开提示**：如首次打开遇到系统未公证拦截提示，可在终端执行 `xattr -dr com.apple.quarantine /Applications/Puar.app` 或在「系统设置 → 隐私与安全性」点击「仍要打开」。详细安装与权限指引见 [安装、更新与卸载](docs/06-native-delivery.md)。

---

## 快捷键设计：极简默认，按需扩展

`⌘` 为 Command，`⌥` 为 Option，`⌃` 为 Control，`⇧` 为 Shift，`↩` 为回车。

为了**避免记忆负担和快捷键冲突**，Puar 默认仅启用以下 **2 个全局快捷键**，就能串联起截图、标注、截屏翻译、OCR 取字、贴图、局部录屏与划词翻译等 80% 的日常高频工作：

### 默认全局快捷键（开箱即用）

| 按键 | 功能 | 一键能做什么 |
| --- | --- | --- |
| `⌃⌥A` | **区域截图** | 框选后通过紧凑工具栏直达：**标注 / 截屏翻译 / OCR 取字 / 桌面贴图 / 选区录屏 / 保存与分享** |
| `⌃⌥S` | **划词翻译** | 任意应用选中文本弹出翻译浮窗，支持**直接编辑原文回车重译**与语音朗读 |

### 按需自定义（默认不占用组合键）

以下功能均可通过菜单栏快捷面板随时点击使用；如果你习惯纯键盘操作，可在 **「设置 → 快捷键」** 中自由为任意命令绑定专属组合键：
- 打开/收起菜单栏快捷面板、呼出快捷剪贴板、直接截图翻译、直接截图取字、剪贴板翻译、录屏/录音快捷启停、18 组窗口分屏与跨屏命令等。

### 应用内常用按键

| 位置 | 按键 | 操作 |
| --- | --- | --- |
| 工作台 | `⌘K` / `⌘1–⌘9` | 全域命令面板 / 快速切换模块 |
| 窗口 | `⌘0` / `⌘,` / `⌘W` / `⌘Q` | 打开主界面 / 设置 / 关闭窗口 / 退出 |
| 划词翻译浮窗 | `↩` 或 `⌘↩` / `⇧↩` | 编辑原文后重新翻译 / 换行 |
| 剪贴板浮窗 | `↑` `↓` / `⌘1–⌘9` / `空格` / `⌃Tab` | 选择 / 速取前 9 条 / 预览 / 切换历史与片段 |
| 截图与贴图 | `C` / `⌘0` / `空格` / `H` | 吸色复制 HEX / 贴图 1:1 / 标注 / 开关阴影 |

---

## 从源码构建

### macOS 桌面端

环境要求：**Apple Silicon Mac、macOS 15 或更高版本、Xcode（含 Swift 6 工具链与 macOS SDK）、Python 3**。在项目根目录执行：

```sh
# 编译
swift build

# 运行全套单元测试
swift test

# 打包、签名并启动 dist/Puar.app
./script/build_and_run.sh

# 仅打包应用与分发包（dist/Puar.app 与 dist/Puar-macOS.zip）
./script/build_and_run.sh --package
```

### Android 移动端（Puar 快传）

环境要求：**Flutter 3.24+ / Dart SDK、JDK 17、Android SDK**。在 `mobile/` 目录执行：

```sh
cd mobile
flutter pub get
flutter test
flutter build apk --release
```

构建产物位于 `mobile/build/app/outputs/flutter-apk/app-release.apk`。

---

## 隐私与权限说明

- **剪贴板安全**：剪贴板历史默认关闭，开启后自动过滤安全输入字段、标记为敏感的内容，以及 Apple 密码、1Password、Bitwarden、KeePassXC 等密码管理器来源，并支持自定义排除应用。
- **AI 密钥隔离**：仓库不包含任何内置或个人 API Key。使用在线翻译时需在「设置 → AI 服务」填入你自己的密钥，所有密钥仅保存在本机 macOS 钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）。
- **按需授权**：应用提供独立权限引导向导，屏幕录制仅用于截图/录屏；麦克风仅用于录音；辅助功能仅用于窗口吸附、划词读取与剪贴板直贴；局域网权限仅在开启快传时使用。

---

## 参考与致谢

Puar 在设计、交互与底层技术实现过程中，参考或使用了以下优秀项目与社区成果，在此致以诚挚感谢：

| 项目 / 技术 | 参考与用途说明 | 许可证 |
| --- | --- | --- |
| [**Mihomo (MetaCubeX)**](https://github.com/MetaCubeX/mihomo) | 内置网络代理核心（v1.19.34），以独立子进程方式运行；应用包内完整保留官方源码归档与许可证。 | GPL-3.0（见 [Resources/Mihomo/LICENSE](Resources/Mihomo/LICENSE)） |
| [**m1ddc**](https://github.com/waydabber/m1ddc) | Apple Silicon 外接显示器硬件 DDC/CI 亮度通信参考。 | MIT（见 [Resources/m1ddc-LICENSE.txt](Resources/m1ddc-LICENSE.txt)） |
| [**BetterDisplay**](https://github.com/waydabber/BetterDisplay) / [**MonitorControl**](https://github.com/MonitorControl/MonitorControl) | 多显示器亮度调节与软硬协同压暗交互设计灵感。 | — |
| [**LocalSend**](https://github.com/localsend/localsend) | 局域网免云端跨设备高速快传交互与发现理念参考。 | MIT |
| [**Clash Verge Rev**](https://github.com/clash-verge-rev/clash-verge-rev) / [**Clash Nyanpasu**](https://github.com/libnyanpasu/clash-nyanpasu) | 代理订阅管理、规则与智能路由界面交互参考。 | GPL-3.0 |
| [**CleanShot X**](https://cleanshot.com/) / [**Snipaste**](https://www.snipaste.com/) | 窗口悬停截图、像素放大镜、标注与桌面贴图体验参考。 | — |
| [**Bob**](https://bobtranslate.com/) / [**Easydict**](https://github.com/tisfeng/Easydict) / [**SelectedTextKit**](https://github.com/tisfeng/SelectedTextKit) | 划词翻译浮窗、多服务对照与截图翻译交互参考。 | — |
| [**Clipy**](https://github.com/Clipy/Clipy) / [**Paste**](https://pasteapp.io/) | 快捷剪贴板浮窗、常用片段库与导入兼容格式参考。 | MIT（Clipy） |
| [**Rectangle**](https://github.com/rxhanson/Rectangle) / [**Magnet**](https://magnet.crowdcafe.com/) | 窗口贴边吸附预览与分屏快捷键体系参考。 | MIT（Rectangle） |
| [**Flutter**](https://flutter.dev/) 及开源插件生态 | 移动端伴侣应用基于 Flutter 与 `mobile_scanner`、`file_picker`、`image_picker`、`shared_preferences` 等优秀开源库构建。 | BSD / MIT |

---

## 开源协议

Puar 本体源码基于 [**MIT License**](LICENSE) 开源。

内置的第三方组件各自遵循其原始许可证：
- `m1ddc` 参考实现遵循 **MIT License**（见 [Resources/m1ddc-LICENSE.txt](Resources/m1ddc-LICENSE.txt)）。
- `Mihomo v1.19.34` 独立代理进程及其附带上游源码遵循 **GPL-3.0 License**（见 [Resources/Mihomo/LICENSE](Resources/Mihomo/LICENSE)）。
