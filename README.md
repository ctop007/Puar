<p align="center">
  <img src="Resources/AppIcon.png" alt="Puar 应用图标" width="96" height="96">
</p>
<h1 align="center">Puar · macOS 原生全能工具箱</h1>
<p align="center">把常用 Mac 效率工具与跨设备局域网快传，收进一个轻量菜单栏。</p>
<p align="center">
  <img src="https://img.shields.io/badge/macOS-15.0%2B-2E7D5B?style=flat-square" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Swift-6.0%20Native-F05138?style=flat-square" alt="Swift 6">
  <img src="https://img.shields.io/badge/Android-Flutter%20伴侣应用-02569B?style=flat-square" alt="Android Companion">
  <img src="https://img.shields.io/badge/Web%20H5-零安装扫码快传-4CAF82?style=flat-square" alt="Web H5 Drop">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License"></a>
</p>
<p align="center">
  <a href="#核心功能全景">核心功能</a> ·
  <a href="#局域网双向快传app--移动-h5-网页版">局域网快传与 H5</a> ·
  <a href="#下载与安装">下载安装</a> ·
  <a href="#从源码构建">源码构建</a> ·
  <a href="#快捷键速查">快捷键</a> ·
  <a href="#参考与致谢">参考与致谢</a>
</p>

---

写文档时遇到一张外文图，按 **⌃⌥⇧T** 框住它，译文直接覆盖在原图位置；要把原文留作资料，可以直接 OCR 取字，或将截图钉在桌面旁。回到编辑器按 **⌃⌥V**，常用片段就在光标处；需要把手机相册原图、大体积录屏传回 Mac，或把访达里的文件右键发给手机，用 **Puar 快传** App 或直接用 iPhone 相机扫一扫打开内嵌 **移动 H5 网页版** 即可零配置高速互传。

**零 Electron，零臃肿前端运行时。** Puar 桌面端由纯 Swift、AppKit 与 SwiftUI 原生构建，所有系统框架零第三方 Swift 包依赖；移动端快传伴侣采用 Flutter + Android 原生前台服务保活打造。

### 设计理念与亮点

- **低内存常驻架构**：录屏、代理内核、局域网快传等重量级控制器均按需懒加载，不开启不占端口与内存。
- **双色手作视觉体系**：内置浅色 / 深色 / 跟随系统外观，支持在「设置 → 通用」自选预设色或自定义主题色，macOS 端、Android App 与移动 H5 网页版保持统一松青手作美学。
- **隐私与本地优先**：OCR 识别、剪贴板历史、常用片段、待办笔记、局域网快传全部在本地或局域网内完成，无任何云端中转；AI 翻译由你自行配置服务端点与 API Key，密钥安全存入 macOS 系统钥匙串。
- **键盘优先体验**：工作台按 **⌘K** 呼出全域命令面板，**⌘1–⌘9** 极速切换模块；在任意应用中按 **⌃⌥空格** 呼出菜单栏快捷面板。
- **双端应用内自动更新**：macOS 端与 Android APK 均内置 GitHub Releases 检查更新与下载升级能力，后续迭代无需手动搬运安装包。

---

## 核心功能全景

| 模块 | 对标常见工具 | 在 Puar 中可以做什么 |
| --- | --- | --- |
| **局域网双向快传** | AirDrop、LocalSend | 支持 **Android 原生伴侣 App** 与 **移动 H5 网页版** 双形态。局域网 UDP 自动发现 + Bonjour `.local` 零配置 + 一码通扫配对；支持 GB 级大文件流式直传不爆内存、访达右键「快传到手机」、手机分享菜单直达、快捷文本写入 Mac 剪贴板。 |
| **截图与屏幕贴图** | CleanShot X、Snipaste | 悬停预览窗口、单击选中、自定义框选；像素放大镜按 `C` 吸色复制 HEX；支持箭头、文字（含背景色）、序号圆点、马赛克打码标注；一键 Apple Vision 本地 OCR 取字，支持多张贴图常驻桌面与贴图库回溯。 |
| **划词与截图翻译** | Bob | 任意应用选中文字按 `⌃⌥S` 就近弹出译文浮窗，支持图钉固定、语言互换、系统语音朗读；支持 `⌃⌥⇧T` 截图原位覆盖翻译、剪贴板翻译与 100 种目标语言；支持 OpenAI Chat / Responses、Anthropic、DeepSeek 及本机模型，可配置依次故障切换或同时多服务对照。 |
| **访达右键助手** | 右键助手专业版 | 内置 FinderSync 扩展：在访达右键一键拷贝路径、复制文件名、使用指定软件打开、新建常用文档，以及直接将选中文件 **「快传到手机」**；支持把常用软件固定到右键一级菜单。 |
| **快捷剪贴板与片段库** | Paste、Clipy | 支持输入光标旁弹出列表或屏幕边缘横向卡片架；自动识别 HEX / RGB / RGBA 展示色卡，多行文本可压成一行复制；内置常用片段分组管理、从 Clipy 导入及 JSON 导入导出；自动跳过 Apple 密码、1Password、Bitwarden、KeePassXC 等密码管理器。 |
| **待办与 Markdown 笔记** | Things 3、Bear | 时间轴行内速记待办、今日进度追踪、待办与笔记双向关联；宽屏支持 Markdown 实时分屏预览与代码块一键复制，支持本地导出备份。 |
| **录屏与录音** | QuickTime Player、iShot | 自由录制选区、窗口或全屏，按需采集系统内录声音、麦克风与鼠标点击高亮；可设默认直存目录，录制意外中断后支持草稿恢复导出。 |
| **窗口管理** | Magnet、Rectangle | 内置 18 组半屏、四分屏、三分屏、居中、最大化、还原与跨屏快捷键；拖动窗口贴边时显示松青毛玻璃预览并自动吸附，拖离还原原尺寸，支持按应用排除。 |
| **显示器亮度控制** | BetterDisplay、m1ddc | Apple Silicon 通过硬件 DDC/CI 调节兼容外接显示器背光，滑块低段平滑衔接软件调暗；非镜像无 DDC 屏支持 0%–100% 软件压暗，工作台支持多屏同步调节。 |
| **网络代理（Mihomo）** | Clash Verge 等 | 内置官方 Mihomo v1.19.34，以独立进程运行；支持多订阅导入、预览、刷新、正则节点编排、规则 / 全局 / 直连热切换、TUN 虚拟网卡（含特权助手免密授权与退出路由自动回收）、智能故障探活与一键复制终端代理环境变量。 |
| **工作台、菜单栏与更新** | Raycast 入口、Sparkle | Bento 卡片首页集中展示常用入口、待办与笔记；菜单栏支持实时展示代理上下行双行等宽网速；内置软件检查更新（支持接收预发布版本）、一键下载覆盖替换并重启。 |

---

## 局域网双向快传（App + 移动 H5 网页版）

为了覆盖 Android 深度高频用户与 iOS / 临时跨设备用户，Puar 提供了「原生伴侣 App + 内嵌移动 H5 网页版」双端一体的局域网快传方案：

### 1. 移动 H5 网页版（iOS 相机扫码即用 · 零安装）

- **一码通扫**：开启电脑端「局域网快传」后，无论是 **iPhone 原生相机 / 微信 / Safari**，还是 **Puar 快传 Android App**，扫描同一个二维码即可直接配对连接。
- **零配置直达**：内置 Bonjour（`_http._tcp`）局域网广播，除 IP 地址外还可直接通过 `http://<Mac主机名>.local:52310` 访问；配对凭证自动持久化在浏览器 `localStorage`，二次打开自动免密重连。
- **与原生 App 一致的交互体验**：
  - 完整复刻松青手作浅/深双色视觉，适配全面屏 Safe Area 与 iOS「添加到主屏幕」全屏模式。
  - 底部固定「相册 / 视频」与「文件」双按钮（平板/电脑浏览器支持拖拽上传），流式直传大视频不占浏览器内存，实时展示百分比与传输速率。
  - 实时轮询接收电脑端发来的文件，点击一键下载保存并自动回执「已送达」。
  - 顶部内置 **「发文字」** 按钮，一键将手机上的链接、验证码推送写入 Mac 剪贴板。
- 详细产品策划与交互规范请参阅：[移动 H5 网页版快传策划与设计文档](docs/12-web-h5-transfer-design.md)。

### 2. Android 伴侣 App（Puar 快传）

- **前台服务后台保活**：运行时自动启动 Android `dataSync` 前台服务并持有轻量 Wi-Fi / 唤醒锁，下拉通知栏实时显示连接状态与文件传输进度条；应用切入后台、回微信或锁屏时依然稳定完成大文件收发。
- **系统分享直达**：在手机相册、录屏或文件管理器中点击系统「分享 → Puar 快传」，一步发送到已信任电脑。
- **应用内检查更新与安装**：内置 GitHub Releases 版本检测与 APK 流式下载，通过 `FileProvider` 直接调起系统安装器完成原地升级。
- 移动端工程详情请参阅：[mobile/README.md](mobile/README.md)。

---

## 下载与安装

前往本仓库的 [**GitHub Releases**](https://github.com/ctop007/Puar/releases) 页面获取最新预发布或正式安装包：

1. **macOS 桌面端（Apple Silicon，macOS 15+）**
   - 下载 `Puar-macOS-*.zip`（或 `.dmg`），解压后将 `Puar.app` 拖入「应用程序」文件夹即可使用。
   - 后续可在应用内 **「设置 → 关于 → 软件更新」** 或菜单栏 **「Puar → 检查更新…」** 一键检查、下载并自动重启升级。
2. **Android 伴侣端（Puar 快传）**
   - 下载 `PuarDrop-Android-*.apk` 安装到手机。
   - 后续可在 App 首页右上角 **「设置与更新」** 中直接检查新版本并一键覆盖升级。
3. **iOS / 其他设备（无需安装）**
   - 在电脑端 Puar 打开 **「局域网快传」** 开关，用 iPhone 相机直接扫描屏幕上的二维码，在 Safari 打开即可双向快传文件与文字。

> **关于 macOS 首次打开提示**：开源预发布构建未经过 Apple 商业公证，如首次打开遇到系统拦截，可在终端执行 `xattr -dr com.apple.quarantine /Applications/Puar.app` 或在「系统设置 → 隐私与安全性」点击「仍要打开」。详细安装与权限指引见 [安装、更新与卸载](docs/06-native-delivery.md)。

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

## 快捷键速查

`⌘` 为 Command，`⌥` 为 Option，`⌃` 为 Control，`⇧` 为 Shift，`↩` 为回车。下表为默认绑定，均可在「设置 → 快捷键」自定义。

### 全局快捷键

| 按键 | 在任意应用中执行 |
| --- | --- |
| `⌃⌥空格` | 打开或收起菜单栏快捷面板 |
| `⌃⌥A` | 区域截图 |
| `⌃⌥⇧T` | 截图原位翻译 |
| `⌃⌥S` | 划词翻译 |
| `⌃⌥V` | 在输入点旁或屏幕边缘呼出快捷剪贴板 |

### 窗口管理

| 修饰键 | 按键 | 布局 / 操作 |
| --- | --- | --- |
| `⌃⌥` | `←` / `→` / `↑` / `↓` | 左 / 右 / 上 / 下半屏 |
| `⌃⌥` | `U` / `I` / `J` / `K` | 左上 / 右上 / 左下 / 右下四分屏 |
| `⌃⌥` | `D` / `E` / `F` / `T` / `G` | 左 ⅓ / 左 ⅔ / 中 ⅓ / 右 ⅔ / 右 ⅓ |
| `⌃⌥⌘` | `→` / `←` | 移到下一个 / 上一个显示器 |
| `⌃⌥` | `↩` / `C` / `⌫` | 最大化 / 居中 / 还原 |

### 工作台与常用编辑

| 位置 | 按键 | 操作 |
| --- | --- | --- |
| 工作台 | `⌘K` | 打开全域命令面板 |
| 工作台 | `⌘1–⌘9` | 快速切换工作台页面 |
| 窗口 | `⌘0` / `⌘,` / `⌘W` / `⌘Q` | 打开主界面 / 设置 / 关闭窗口 / 退出 |
| 剪贴板浮窗 | `↑` `↓` / `⌘1–⌘9` / `空格` / `⌃Tab` | 选择 / 速取前 9 条 / 预览 / 切换历史与片段 |
| 截图与贴图 | `C` / `⌘0` / `空格` / `H` | 吸色复制 HEX / 贴图 1:1 / 标注 / 开关阴影 |

---

## 隐私与权限说明

- **剪贴板安全**：剪贴板历史默认关闭，开启后自动过滤安全输入字段、标记为敏感的内容，以及 Apple 密码、1Password、Bitwarden、KeePassXC 等密码管理器来源，并支持自定义排除应用。
- **AI 密钥隔离**：仓库不包含任何内置或个人 API Key。使用在线翻译时需在「设置 → AI 服务」填入你自己的服务地址与密钥，API Key 仅保存在本机 macOS 钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）。
- **按需授权**：屏幕录制权限仅用于截图/录屏；麦克风权限仅用于录音；辅助功能权限仅用于窗口排列与剪贴板直贴；局域网权限仅用于开启快传时的设备发现与传输。

---

## 参考与致谢

Puar 在设计、交互与底层技术实现过程中，参考或使用了以下优秀项目与社区成果，在此致以诚挚感谢：

| 项目 / 技术 | 参考与用途说明 | 许可证 |
| --- | --- | --- |
| [**Mihomo (MetaCubeX)**](https://github.com/MetaCubeX/mihomo) | 内置网络代理核心（v1.19.34），以独立子进程方式运行；应用包内完整保留官方源码归档与许可证。 | GPL-3.0（见 [Resources/Mihomo/LICENSE](Resources/Mihomo/LICENSE)） |
| [**m1ddc**](https://github.com/waydabber/m1ddc) | Apple Silicon 外接显示器硬件 DDC/CI 亮度通信参考。 | MIT（见 [Resources/m1ddc-LICENSE.txt](Resources/m1ddc-LICENSE.txt)） |
| [**BetterDisplay**](https://github.com/waydabber/BetterDisplay) | 多显示器亮度调节与软硬协同压暗交互设计灵感。 | — |
| [**LocalSend**](https://github.com/localsend/localsend) | 局域网免云端跨设备高速快传交互与发现理念参考。 | MIT |
| [**Clash Verge Rev**](https://github.com/clash-verge-rev/clash-verge-rev) / [**Clash Nyanpasu**](https://github.com/libnyanpasu/clash-nyanpasu) | 代理订阅管理、规则与智能路由界面交互参考。 | GPL-3.0 |
| [**CleanShot X**](https://cleanshot.com/) / [**Snipaste**](https://www.snipaste.com/) | 窗口悬停截图、像素放大镜、标注与桌面贴图体验参考。 | — |
| [**Bob**](https://bobtranslate.com/) | 划词翻译浮窗、多服务对照与截图翻译交互参考。 | — |
| [**Clipy**](https://github.com/Clipy/Clipy) / [**Paste**](https://pasteapp.io/) | 快捷剪贴板浮窗、常用片段库与导入兼容格式参考。 | MIT（Clipy） |
| [**Rectangle**](https://github.com/rxhanson/Rectangle) / [**Magnet**](https://magnet.crowdcafe.com/) | 窗口贴边吸附预览与分屏快捷键体系参考。 | MIT（Rectangle） |
| [**Flutter**](https://flutter.dev/) 及开源插件生态 | 移动端伴侣应用基于 Flutter 与 `mobile_scanner`、`file_picker`、`image_picker`、`shared_preferences` 等优秀开源库构建。 | BSD / MIT |

---

## 开源协议

Puar 本体源码基于 [**MIT License**](LICENSE) 开源。

内置的第三方组件各自遵循其原始许可证：
- `m1ddc` 参考实现遵循 **MIT License**（见 [Resources/m1ddc-LICENSE.txt](Resources/m1ddc-LICENSE.txt)）。
- `Mihomo v1.19.34` 独立代理进程及其附带上游源码遵循 **GPL-3.0 License**（见 [Resources/Mihomo/LICENSE](Resources/Mihomo/LICENSE)）。
