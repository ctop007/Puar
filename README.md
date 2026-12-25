<p align="center">
  <img src="Resources/AppIcon.png" alt="Puar 应用图标" width="96" height="96">
</p>
<h1 align="center">Puar · 轻量的 macOS 原生效率工具箱</h1>
<p align="center">纯 Swift 原生打造，极省内存，一个轻量常驻应用集成日常高频工具。</p>
<p align="center">
  <img src="https://img.shields.io/badge/macOS-15.0%2B-2E7D5B?style=flat-square" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Chip-Apple%20Silicon%20%7C%20Intel-1F6F54?style=flat-square" alt="Apple Silicon & Intel">
  <img src="https://img.shields.io/badge/Swift-6.0%20Native-F05138?style=flat-square" alt="Swift 6">
  <img src="https://img.shields.io/badge/Android%20%26%20H5-局域网快传-02569B?style=flat-square" alt="LAN Drop">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License"></a>
</p>
<p align="center">
  <a href="#核心特点">核心特点</a> ·
  <a href="#功能与用法">功能与用法</a> ·
  <a href="#下载与安装">下载安装</a> ·
  <a href="#快捷键">快捷键</a> ·
  <a href="#从源码构建">源码构建</a> ·
  <a href="#参考与协议">参考与协议</a>
</p>

<p align="center">
  欢迎微信扫码加入 <strong>Puar 项目讨论群</strong>，反馈问题与交流想法。<br>
  <img src="docs/images/puar-wechat-group.png" alt="Puar 项目讨论群微信二维码" width="240">
</p>

---

## 核心特点

- **原生超轻量**：纯 `Swift + AppKit + SwiftUI` 开发，零 Electron 依赖；录屏、代理、快传等模块按需启动，关闭即释放内存。
- **极简快捷键**：默认仅启用 `⌃⌥A`（截图入口）与 `⌃⌥S`（划词翻译）两个全局热键，不抢占系统与 IDE 快捷键，其余功能可按需自由绑定。
- **本地与隐私优先**：OCR、剪贴板（自动排除密码管理器）、待办笔记与快传均在本地/局域网运行；在线翻译填入自有 API Key 即用，密钥仅存于系统钥匙串。
- **双芯片支持与自动更新**：分别提供 Apple Silicon（`arm64`）与 Intel（`x86_64`）独立单架构安装包，支持应用内一键检查更新。

---

## 功能与用法

| 功能模块 | 功能说明与上手用法 |
| --- | --- |
| **截图、长截图与贴图** | 按 `⌃⌥A` 框选（支持窗口自动识别、按 `C` 吸色复制 HEX）。在选区工具栏一键完成 **图形/文字/序号/马赛克标注、滚动长截图（自动或手动双向拼接）、原位截屏翻译、本地 OCR 取字、选区录屏与桌面贴图**。 |
| **划词与多引擎翻译** | 选中文字按 `⌃⌥S` 弹出译文（也可在「设置 → 翻译」开启**选中文字后显示快捷翻译图标**，点击即译不抢焦点）。支持编辑原文回车重译、语音朗读及 OpenAI / Claude / Gemini / DeepSeek / 通义 / 本机模型等多服务切换或对照。 |
| **剪贴板与常用片段** | 在菜单栏或快捷键呼出剪贴板历史（支持列表与边缘卡片架），自动识别颜色色卡；支持多分组管理常用片段，可将历史记录直接归入指定分组，兼容导入 Clipy 片段。 |
| **局域网双向快传** | 开启电脑端快传后一码通扫：**iPhone 直接用相机扫码打开内置 H5 网页（免安装）**，**Android 可安装伴侣 App（支持系统分享直达与后台保活）**，局域网流式互传大文件与剪贴板文字，支持访达右键「快传到手机」。 |
| **访达右键助手** | 在访达右键直接拷贝文件路径、复制文件名、用指定软件打开、新建常用文档或将文件快传至手机。 |
| **窗口分屏与输入增强** | 拖动窗口贴向屏幕边缘即可预览并自动分屏吸附（拖离自动还原尺寸），支持 18 种分屏/跨屏布局；「设置 → 通用」支持**外接鼠标滚轮方向独立反转**（不影响触控板自然滚动）与**最小化/关闭窗口后隐藏程序坞图标**。 |
| **录屏与录音** | 在工作台、菜单栏或截图工具栏发起选区/窗口/全屏录屏与独立录音，按需录制系统内录声音、麦克风及鼠标点击高亮。 |
| **外接显示器亮度** | 支持外接显示器 DDC/CI 硬件背光 + 显卡 LUT 联合平滑调光（可压暗至 0% 全黑，全屏全黑时按 `Esc` 恢复）与多屏同步调节。 |
| **待办与 Markdown 笔记** | 时间轴快捷记录待办事项并支持关联 Markdown 笔记，宽屏实时分屏预览，支持本地 JSON / Markdown 备份导出。 |
| **智能网络代理** | 内置 Mihomo 核心，支持 Clash YAML 与 `VLESS / Hysteria2 / Trojan / VMess / SS / TUIC / AnyTLS` 订阅导入、地区正则分组、并发测速自动排序、国内直连规则预设，以及本地端口 / 系统代理 / 免密 TUN 虚拟网卡一键切换。 |

---

## 下载与安装

前往 [**GitHub Releases**](https://github.com/ctop007/Puar/releases) 下载对应平台安装包：

1. **macOS 桌面端（macOS 15.0+）**
   - **Apple Silicon（M 系列芯片）**：下载 `Puar-macOS-*-arm64.dmg` 或 `Puar-macOS-*-arm64.zip`。
   - **Intel 芯片**：下载 `Puar-macOS-*-x86_64.dmg` 或 `Puar-macOS-*-x86_64.zip`。
   - 打开 `.dmg` 将 `Puar.app` 拖入「应用程序」即可；后续可通过菜单栏 **「Puar → 检查更新…」** 一键升级。
2. **手机端快传**
   - **Android**：下载 `PuarDrop-Android-*.apk` 安装（工程说明见 [mobile/README.md](mobile/README.md)）。
   - **iOS / 其他设备**：无需安装，开启 Mac 端「局域网快传」后扫码即用（设计说明见 [移动 H5 快传文档](docs/12-web-h5-transfer-design.md)）。

> **首次打开安全提示**：应用未进行 Apple 公证，如首次打开提示无法验证，可在「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端运行 `xattr -dr com.apple.quarantine /Applications/Puar.app`。详见 [安装与卸载说明](docs/06-native-delivery.md)。

---

## 快捷键

### 默认全局快捷键

| 快捷键 | 功能 | 用法说明 |
| --- | --- | --- |
| `⌃⌥A` | **区域截图** | 框选后在悬浮工具栏执行标注、长截图、截屏翻译、OCR 取字、贴图、录屏或保存 |
| `⌃⌥S` | **划词翻译** | 任意应用选中文本就近弹出翻译浮窗 |

> 快捷剪贴板、菜单面板、直接截图取字/翻译、录屏启停及 18 种窗口分屏热键默认留空不占键位，可在 **「设置 → 快捷键」** 中按需绑定。

### 界面内常用快捷键

| 场景 | 按键 | 作用 |
| --- | --- | --- |
| 主工作台 | `⌘K` / `⌘1–⌘9` / `⌘,` | 命令搜索面板 / 切换功能页 / 打开设置 |
| 截图与贴图 | `C` / `空格` / `↩` / `Esc` | 吸取颜色 HEX / 标注（长截图下为自动滚动）/ 完成复制 / 取消 |
| 剪贴板浮窗 | `↑` `↓` / `⌘1–⌘9` / `空格` / `⌃Tab` | 上下选择 / 速选前 9 条 / 预览全文 / 切换历史与常用片段 |
| 划词翻译浮窗 | `↩`（或 `⌘↩`）/ `⇧↩` | 编辑原文后重新翻译 / 原文换行 |

---

## 从源码构建

### macOS 桌面端（Xcode + Swift 6 + Python 3）

```sh
swift build                          # 编译
swift test                           # 运行单元测试
./script/build_and_run.sh            # 打包当前芯片架构应用并启动 dist/Puar.app
./script/build_and_run.sh --package  # 分别构建 arm64 与 x86_64 独立单架构包
```

也可使用 `--package-arm64` 或 `--package-x86` 单独打包指定架构。

### Android 伴侣端（Flutter 3.24+ / JDK 17）

```sh
cd mobile && flutter pub get && flutter build apk --release
```

---

## 参考与协议

感谢以下开源项目与优秀软件在核心能力与交互设计上的支持与启发：

- **内置组件**：[**Mihomo (MetaCubeX)**](https://github.com/MetaCubeX/mihomo)（独立代理核心，GPL-3.0，见 [Resources/Mihomo/LICENSE](Resources/Mihomo/LICENSE)）、[**m1ddc**](https://github.com/waydabber/m1ddc)（DDC/CI 硬件调光参考，MIT，见 [Resources/m1ddc-LICENSE.txt](Resources/m1ddc-LICENSE.txt)）、[**Flutter**](https://flutter.dev/) 及相关开源插件（Android 伴侣端，BSD/MIT）。
- **设计参考**：CleanShot X / Snipaste（截图与贴图）、Bob / Easydict（划词与截图翻译）、Clipy / Paste（剪贴板与片段）、LocalSend（局域网快传）、Rectangle / Magnet（窗口分屏）、BetterDisplay / MonitorControl（联合调光）、Clash Verge Rev（代理解析与路由体验）。

**开源许可证**：Puar 本体源码遵循 [**MIT License**](LICENSE) 开源；附带第三方独立组件各自遵循其原始开源协议。
