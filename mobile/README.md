# Puar 快传（移动端伴侣应用）

Puar 局域网双向快传的 Flutter 移动端伴侣应用，与 macOS 端 **Puar** 无缝协同，提供高速局域网大文件收发、后台保活与应用内升级能力。

> **iOS 或不想安装 App 的设备**：无需安装本应用，直接开启 macOS 端 Puar 的「局域网快传」，用手机相机扫描屏幕上的二维码，即可在浏览器中打开内嵌的 **移动 H5 网页版快传** 完成同等双向传文件与发文字体验。

## 核心特性

- **极速局域网发现与配对**：支持 UDP 局域网自动嗅探、扫码一键配对（兼容 `puardrop://` 与统一 `http://` 网页二维码）及手动 IP 连接；首次验证后自动保存受信任凭证，后续免密直连。
- **双向高速流式传输**：采用 `dart:io` 分块流式上传与下载，支持 GB 级高清录屏与原图批量传输，零整文件内存占用。
- **Android 前台服务后台保活**：内置原生 `TransferForegroundService`（`foregroundServiceType="dataSync"`）及 Wi-Fi / CPU 轻量唤醒锁，下拉通知栏实时展示连接状态与传输进度条，切回桌面或其他 App 时依然稳定完成文件收发。
- **系统分享菜单直达**：支持从相册、录屏或文件管理器直接「分享 → Puar 快传」发送单个或多个文件到 Mac。
- **应用内检查更新与升级**：直接对接 GitHub Releases 检查新版本（可选接收预发布版本），支持流式下载 APK 并通过 Android `FileProvider` 一键调起系统安装器覆盖升级。

## 本地开发与构建

环境要求：Flutter 3.24+、Dart SDK、JDK 17、Android SDK。

```sh
# 安装依赖
flutter pub get

# 静态检查与单元测试
flutter analyze
flutter test

# 构建 Android Release APK
flutter build apk --release
```

输出文件：`build/app/outputs/flutter-apk/app-release.apk`。

## 相关文档

- [Puar 项目主介绍](../README.md)
- [移动 H5 网页版快传策划与设计文档](../docs/12-web-h5-transfer-design.md)
