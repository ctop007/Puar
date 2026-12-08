# 手作 (Shoubian) 拿奖级设计总线规范 —「玉石松青 · 极简匠作」

> 本文档为全仓库所有页面与组件共同遵守的唯一设计宪章。所有并发开发与审查必须严格对齐本规范，彻底消除界面割裂感，打造可冲榜 GitHub Trending / Apple Design Award 审美的原生 macOS 15 精品工具箱。

---

## 1. 视觉哲学与核心原则

1. **统一呼吸感**：所有窗口、工作台页面、菜单栏浮窗、快捷剪贴板浮窗、录屏控制条、截图工具条、设置页必须共享同一套色彩语言、圆角曲率、间距阶梯与控件风格。
2. **彻底消灭违和默认控件**：
   - 严禁在主页面、子页面或浮窗中使用突兀的系统默认蓝（`.systemBlue` / 蓝底分段器）与品牌松青色打架。
   - 严禁使用粗糙无修饰的原生 `.pickerStyle(.segmented)` 或毛坯 `.formStyle(.grouped)` 堆砌页面，统一使用 `HandworkSegmentedPicker` 与 `PreferenceCard` / `HandworkCard`。
   - 严禁裸露的默认灰按钮散落页面，统一区分「主操作 / 次操作 / 幽灵图标 / 危险操作 / 胶囊标签」。
3. **克制的层次，不做花哨廉价渐变**：
   - 浅色模式追求「宣纸暖白 + 霜白卡片 + 1px 细腻玉石描边 + 极轻环境投影」。
   - 深色模式追求「黑曜松墨画布 + 柔和深岩卡片 + 1px 微亮内描边 + 清透翡翠强调色」，绝不用刺眼纯白或脏灰。
4. **原生中文排版与高信息密度平衡**：
   - 数字、时间、快捷键、百分比、延迟统一使用 `.monospacedDigit()`。
   - 中英文/数字间留出自然视觉呼吸，不拥挤、不截断。
   - 所有代码注释一律使用中文，禁止英文注释。

---

## 2. 统一 Design Tokens（`HandworkStyle`）

### 2.1 色彩表（浅色 Light / 深色 Dark）

| Token | 浅色 Hex | 深色 Hex | 用途 |
|---|---|---|---|
| `accent` | `#0B8762` | `#22B588` | 品牌主色、主按钮底色、激活态边框 |
| `accentHover` | `#087454` | `#2BC495` | 品牌主色悬停态 |
| `inkAccent` | `#087050` | `#6FE3BA` | 品牌色文字与图标（高对比可读） |
| `softAccent` | `#E6F5EE` | `#1C362D` | 品牌浅底纹、选中行底色、激活胶囊底色 |
| `canvas` | `#F4F5F3` | `#161918` | 窗口大画布背景 |
| `surface` | `#FFFFFF` | `#1F2422` | 一级卡片、侧边栏、表单容器背景 |
| `surfaceElevated` | `#FAFBFA` | `#262C29` | 次级内嵌区块、输入槽、悬停态微抬升底色 |
| `stroke` | `#E1E6E2` | `#333B37` | 卡片外描边、细分割线 |
| `strokeStrong` | `#CDD5CF` | `#45504A` | 悬停边框、输入框聚焦描边、键帽边框 |
| `textPrimary` | `#181C1A` | `#EEF2F0` | 主标题、正文 |
| `textSecondary` | `#5E6862` | `#9CA8A2` | 副标题、元信息、辅助说明 |
| `textTertiary` | `#8C9690` | `#6E7A74` | 占位文字、禁用态提示 |
| `danger` | `#D93D45` | `#F0646A` | 录制红点、删除、错误状态 |
| `dangerSoft` | `#FDECEC` | `#3A2123` | 错误提示条底色 |
| `warning` | `#C97A18` | `#EBA447` | 警告、暂停、软件调暗徽章 |
| `warningSoft` | `#FDF3E3` | `#382B19` | 警告浅底纹 |
| `info` | `#4663D9` | `#7C96FF` | 链接/音频/辅助信息语义色 |
| `infoSoft` | `#ECEFFE` | `#222940` | 信息浅底纹 |

### 2.2 圆角曲率（全部 `style: .continuous`）

- 侧边栏 / 独立浮窗外壳：`16pt`
- 一级功能卡片 / Bento 卡片：`14pt`
- 内嵌子卡片 / 输入框 / 列表选中行：`10pt`
- 常规按钮 / 导航行：`8pt`
- 徽章 / 键帽 / 微标签：`6pt` 或 `Capsule()`

### 2.3 字号与字重阶梯

- 页面大标题：`26pt Bold`（主工作台/设置页头）
- 区块主标题 / Bento 标题：`17pt Semibold`
- 卡片标题 / 列表主文：`14pt Semibold` / `13.5pt Medium`
- 正文：`13pt Regular`
- 辅助信息 / 列表副文：`11.5pt Regular`
- 微标签 / 键帽 / 统计数字：`10.5pt~11pt Medium` + `.monospacedDigit()`

---

## 3. 统一共享组件契约（`HandworkComponents.swift`）

Wave 1 必须落地并供全仓所有模块复用：

1. `HandworkCard(padding:elevated:content:)`：统一连续圆角卡片、描边与微投影。
2. `HandworkSegmentedPicker(options:selection:title:)`：统一滑动感松青分段切换器（替换全仓所有丑陋原生 `.segmented`）。
3. `HandworkKeycap(text:)`：macOS 质感立体快捷键键帽（等宽微底纹 + 细腻底边阴影感）。
4. `HandworkBadge(text:icon:tone:)`：语义状态胶囊（`.accent` / `.neutral` / `.warning` / `.danger` / `.info`）。
5. `HandworkSectionHeader(title:count:subtitle:trailing:)`：统一分区标题栏。
6. `HandworkEmptyState(symbol:title:detail:actionTitle:action:)`：统一高雅空状态视图。
7. `HandworkStatusBanner(tone:icon:message:actionTitle:action:)`：统一提示/警告/错误横幅。
8. 按钮样式：`HandworkPrimaryButtonStyle`、`HandworkSecondaryButtonStyle`、`HandworkGhostIconButtonStyle`。

---

## 4. 铁律与验收红线

1. **零破坏现有测试与无障碍契约**：所有既有 `accessibilityLabel`、`accessibilityIdentifier`、`accessibilityAddTraits` 及核心快捷键、窗口生命周期行为必须保持兼容。
2. **编译零错误、零新增警告、测试 100% 全绿**：每次交付前必须运行 `swift test` 验证相关测试全部通过。
3. **明暗双模式强制达标**：每个改动的页面必须在浅色和深色模式下都具备清晰对比度与细腻层次。
4. **所有代码注释必须使用中文**，绝不留存英文注释。
