# Puar 移动端工程导航与旧版参考

> **重要说明（v2 原生双端架构升级）**：Puar 移动端现已全面升级为两个独立的纯原生客户端工程，统一对接 [Puar 跨端互联与同步协议规范（v2）](../docs/13-cross-device-sync-protocol.md)，完整支持 **双向高速流式文件快传 + 一次授权永久同网自动连接**、**Todo 与 Markdown 本地目录图床（`NotesVault/`）双向增量同步** 以及 **跨端剪贴板、常用片段与系统级快捷输入（Android 前台保活与边缘悬浮速贴球 / iOS 原生自定义快捷键盘扩展）**：
>
> - **Android 原生独立工程（Kotlin + Jetpack Compose + Material 3 + Room）**：[`../mobile-android/`](../mobile-android/README.md)
> - **iOS 原生独立工程（Swift 6 + SwiftUI + App Group + `PuarKeyboardExtension`）**：[`../mobile-ios/`](../mobile-ios/README.md)
>
> 当前 `mobile/` 目录仅作为早期 v1 快传协议的 Flutter 历史参考保留。

---

## 旧版 Flutter 快传伴侣参考（v1）

早期局域网双向快传的 Flutter 参考实现，仅覆盖 v1 基础文件收发能力：

- **局域网发现与配对**：支持 UDP 局域网嗅探、扫码配对（兼容 `puardrop://` 与 `http://` 网页二维码）及手动 IP 连接。
- **双向流式传输**：采用 `dart:io` 分块流式上传与下载。
- **内置 H5 网页版快传**：不想安装客户端的临时设备仍可直接用系统相机扫描 macOS 端 Puar 二维码，通过浏览器打开内嵌 H5 网页版完成文件互传（详见 [移动 H5 网页版快传设计文档](../docs/12-web-h5-transfer-design.md)）。
