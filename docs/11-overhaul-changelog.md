# 手作重设计记录 · Wave 1 至 Wave 6

同一个「复制」动作，会出现在截图工具条、贴图右键菜单和剪贴板浮窗里。这次重设计从这些交界处下手，让人能认出同一套控件，也能把一件事接着做完。六轮工作沿用同一个应用标识 `com.shoubian.toolbox`。本轮核查的版本为 **1.3.2，构建 12**。[版本清单](../Resources/Info.plist)

## 一套视觉规则怎样落到两个原生框架

| 层次 | 实现及其作用 |
| --- | --- |
| 明暗外观 | `HandworkStyle` 用动态 `NSColor` 根据 Aqua / Dark Aqua 解析颜色，再提供给 SwiftUI 的 `Color`。同一处强调色在浅色下是 `#0B8762`，在深色下是 `#22B588`。正文、底色、警告、错误分别成对，时间、百分比和键帽使用等宽数字。[样式定义](../Sources/Shoubian/App/HandworkStyle.swift) |
| 尺寸与控件 | 面板、卡片、输入框、按钮、小键帽各用 16、14、10、8、6 pt 圆角。细线取 `1 / displayScale`，在 Retina 屏上也只占一个物理像素。卡片、分段器、开关、键帽、徽章、空状态和横幅共享样式，分段选择支持方向键，开关保留系统辅助功能语义。[组件库](../Sources/Shoubian/App/HandworkComponents.swift) |
| 原生窗口 | 工作台和设置用 SwiftUI 组合内容。输入点定位、贴图层级、截图选区仍由 AppKit 控制，并采用相同的颜色与状态。剪贴板保留原输入焦点和中文输入法的候选处理，避免一轮外观更新改变打字习惯。[剪贴板浮窗](../Sources/Shoubian/Clipboard/ClipPopup.swift) · [截图工具条](../Sources/Shoubian/Capture/RegionToolbar.swift) |
| 页面与服务 | 工作台导航、菜单栏和命令面板接到同一组操作。首页和侧栏读取代理连接状态时，无须为画一个状态点就启动代理服务。录制控制器按需创建，剪贴板监控由历史开关、锁屏与暂停状态共同决定。[应用入口](../Sources/Shoubian/App/AppDelegate.swift) · [设计规范](10-design-system-overhaul.md) |

## 逐轮审片与功能演进

| 轮次 | 从画面上发现了什么 | 怎样改，用户能多做什么 |
| --- | --- | --- |
| **Wave 1 · 建立共同样式** | 截图浮层、快捷剪贴板和主窗各有分段器、边框与选中蓝。首批 17 组、34 张 2× 明暗图还露出了菜单「撤销」两端的细线，以及首页两张卡片的错位。 | 引入共享样式与组件，整理首页 Bento 卡片、分组侧栏和 `⌘K`。截图工具条采用双环色点，原位译文浮板直接提供复制，矮屏上的剪贴板预览为边缘卡片架让出空间。 |
| **Wave 2 · 把工具接回工作台** | 复核 34 张页面图和 8 张剪贴板宿主图，共 42 张。切换页面时能看见设置分组、禁用态和浮窗间距的差异。 | 窗口管理展示实际布局。亮度加入四档预设和多屏联动。待办可在列表连续速记，Markdown 阅读页可复制代码块。代理的订阅、队列和终端命令都有直接入口。Wave 1、2 同批落在 `77ec4be`。 |
| **Wave 3 · 修正一个像素也看得见的问题** | 23 组、46 张 2× 图覆盖代理队列、命令面板、时间轴和「关于」。菜单胶囊漏出 1 px 竖线，剪贴板选中行尾部向左跳，失焦的开关难辨开关状态。 | 修正胶囊裁切，让键帽与「…」共享 26 pt 列宽，首页待办和笔记的底部操作对齐。录制页直接选麦克风，贴图画廊可复制图像。拖窗测试覆盖屏幕最右边界、跨屏接缝和松手回移。提交 `b45584c`。 |
| **Wave 4 · 把键盘和数据管理补齐** | 再看 46 张明暗图。时间轴日期折行，命令结果底部露半行，翻译主按钮的键帽对比过重，未连接的代理页仍留有灰色刷新键。 | 时间轴收短日期，命令列表按整行布局并在可滚动端渐隐。`⌘1–⌘9` 可直达页面，`⌘K` 可搜 9 个设置子页与 18 个窗口布局。翻译支持「设为原文」，设置可单独复位一个快捷键、查看资料库占用。提交 `f652663`。 |
| **Wave 5 · 把数据带到下一步** | 25 组、50 张 2× 页面图，另核对剪贴板浮窗与卡片架。重点看透明色的棋盘底、历史记录的来源列，以及代理连接状态在首页、侧栏和菜单中的一致性。 | HEX / RGB / RGBA 变成色卡，多行文字可单行复制。选区直接 OCR，贴图也能取字并用 `⌘0` 还原。笔记编辑器达到 540 pt 可实时分屏，时间轴显示今日进度。拖动窗口有毛玻璃落点预览，代理按每批最多 6 个节点并发测速。提交 `1f27890`。 |
| **Wave 6 · 让最后一步留在手边** | 本轮又导出 25 组明暗图。翻译页将「历史」放在粘贴操作旁，测试连接与保存并排，录制页把文件夹选择放到「保存位置」同一行。像素放大镜与标注工具还有各自的操作态。 | 框选前用 11 × 11 像素放大镜按 `C` 取 HEX，选区内点击依次落下序号圆点。命令面板和菜单搜索可直达截图取字。翻译设置可测连接与耗时，回看最近 15 条成功翻译。录制可选默认保存文件夹，从最近保存项复制路径。剪贴板设置与片段编辑也采用共享控件。 |

116 个状态的离线设计图册覆盖设计意图。上表的 2× 图片来自原生视图与宿主夹具，两类资料可分别复查。[设计状态索引](08-state-coverage.md) · [原生截图导出用例](../Tests/ShoubianTests/DesignShowcaseSnapshotTests.swift) · [剪贴板宿主夹具](../script/verify_clipboard_host.sh)

### 三条贯穿模块的操作路径

- **从屏幕取一个颜色。** 在区域截图尚未框选时按 `C`，得到 `#RRGGBB`。已开启剪贴板历史时，可在浮窗、卡片架或工作台看到对应色卡，再按需要复制 HEX 或 RGB。[像素采样与取色](../Sources/Shoubian/Capture/RegionSelector.swift) · [色值识别与预览](../Sources/Shoubian/Clipboard/ClipPalette.swift)
- **从一段译文追溯原文。** 截图翻译先由本机 Vision 取字。文字工作台用 `⌘↩` 发送当前原文，「设为原文」可交换语言后再译。最近记录会回填两栏和语言，重复翻译排到最前，最多 15 条，保存在该翻译编辑器的内存中。[翻译编辑器](../Sources/Shoubian/Capture/LocalTranslation.swift) · [连接测试](../Sources/Shoubian/Capture/TranslationSettings.swift)
- **把录制交给下一个人。** 选录制范围、麦克风和系统音轨，选好默认目录后可直接保存。最近保存项能复制文件路径。目录不可用时可另选位置，已有录制片段仍可从草稿继续导出。[录制控制器](../Sources/Shoubian/Recording/RecordingController.swift) · [录制草稿](../Sources/Shoubian/Recording/RecordingMedia.swift)

## 六处稳定性与资源释放修复

下面六处修复来自 Wave 4。复测会让旧异步回调故意晚到、在窗口隐藏后重开，或从含重复记录的数据库读取。这样可以检查真正容易出错的退出路径。[15 项综合回归](../Tests/ShoubianTests/Wave4QualityAndIntegrationTests.swift)

| 场景 | 修复及回归断言 |
| --- | --- |
| 外接屏断开时，背光写入仍在排队 | 断开时取消写入，为每次操作分配标识。重新连接后，即使旧读数晚到也不会覆盖新屏的值。测试同时覆盖队列内取消和硬件已返回、主线程尚未消费的结果。[亮度控制器](../Sources/Shoubian/Brightness/DisplayBrightness.swift) |
| 关闭代理窗口时，订阅仍在下载 | 取消订阅任务并使 `URLSession` 失效，版本标记挡住过期响应。测试等到实际传输被取消，并检查关闭或退出后没有迟到的预览及日志。[代理控制器](../Sources/Shoubian/Proxy/ProxyController.swift) |
| 剪贴板设置与编辑窗口形成引用环 | 退出时结束附属面板、卸下内容视图、关闭窗口并清理观察者和延迟回调。测试确认两扇窗口的内容视图都已卸下，并用弱引用确认控制器能释放。[剪贴板控制器](../Sources/Shoubian/Clipboard/ClipboardController.swift) |
| 录屏窗口列表在退出后才返回 | 退出时取消窗口枚举任务，清除选区回调，等候列表的任务弱持有控制器。分别模拟迟到的选择和读取错误，确认旧任务无法重新显示界面或写入错误。[录制控制器](../Sources/Shoubian/Recording/RecordingController.swift) |
| 被外部隐藏的菜单面板仍持有监听器 | 重开前先完整关闭旧面板，移除事件监听和通知观察者。测试将面板隐藏再重开，检查旧内容视图已卸下，并能独立关闭新面板。[菜单面板](../Sources/Shoubian/App/MenuPanel.swift) |
| 待办资料库含重复 ID | 读取时先检测载荷内重复的 UUID，以可恢复的读取错误退出。测试确认原有记录未被覆盖。同批改用 64 位长度绑定二进制字段，避免大附件长度变窄。[资料库](../Sources/Shoubian/Organizer/OrganizerStore.swift) |

## 从测试走到可复建的交付包

| 核查项 | 如何复查 | 通过代表什么 |
| --- | --- | --- |
| 功能与故障回归 | `swift test` | 覆盖几何、存储、任务取消、窗口生命周期、颜色解析等。默认套件中的宿主权限、实机代理核心和长时录制等用例按环境启用，测试结束时应分别看执行数、跳过数与失败数。[专项验证方法](07-native-verification.md) |
| 中文注释与可读性 | `./script/verify_swift_comments.sh` | 用 SwiftParser / SwiftSyntax 识别 `Sources/Shoubian` 下的行、块、文档注释，发现纯英文注释即失败。综合回归另在明暗外观中实算三组前景/背景色的对比度，最低 4.5∶1。[注释检查](../script/verify_swift_comments.sh) |
| 明暗审片 | `SHOUBIAN_DESIGN_AUDIT_DIR=/path/to/output swift test --filter DesignShowcaseSnapshotTests/testExportDesignShowcase` | 在隔离的用户资料目录里渲染成对的 2× PNG，供检查基线、裁切与控件可读性。快捷剪贴板宿主另覆盖输入点、屏幕边缘和独立预览窗。[截图测试](../Tests/ShoubianTests/DesignShowcaseSnapshotTests.swift) |
| Swift 文件与资源 | `./script/build_and_run.sh --package` | SwiftPM 递归发现可执行目标中的 Swift 文件。共享组件随程序链接。应用包复制 `Info.plist`、`AppIcon.icns`、`Assets.car` 和 m1ddc 许可证。图标目录内的 `AppIcon` 为 1024 × 1024，与清单图标名一致。PNG 原图与资产目录随源码包交付。[包清单](../Package.swift) · [应用打包](../script/stage_release.py) |
| 源码可复建 | `python3 script/package_source.py`，再运行 `python3 script/verify_source.py` | 两种 ZIP 必须来自同一份源码。校验器在临时目录重编，严格验三份应用的签名，比较二进制与全部资源，再验证源码重新归档的 SHA-256。本地 Codex 配置存在时才收录，纯 Git 检出也可打包。[源码归档](../script/package_source.py) · [独立重建校验](../script/verify_source.py) |
| 安装生命周期 | `./script/verify_release.sh smoke` | 临时安装，冷启动、正常退出、覆盖更新，再将应用与备份移入临时废纸篓。宿主如发现已有手作实例，会保留正在进行的工作并终止冷启动检查。[发布冒烟脚本](../script/verify_release.sh) |

**2026 年 12 月 2 日发布核查**使用 Apple Silicon、Xcode 27.2 和 Swift 6.4.2。本机原有源码 ZIP 为 1.2.0（构建 8），应用 ZIP 为 1.3.2（构建 12），校验器正确报告程序或资源不一致。随后在临时目录以同一份 Wave 6 源码打包。SwiftPM 收录了全部 69 份业务源码及测试目标中的 41 份 Swift 源码。安装包中的程序为 arm64，最低系统版本为 macOS 15.0。源码包中的 2,491 个文件与输入逐一相符，三份应用均通过严格验签。独立重建的安装 ZIP、重新归档的源码 ZIP 也分别与交付副本逐字节一致。[从源码生成与校验的完整步骤](../README.md#从源码运行)

Wave 6 工作副本启用原生截图导出后，XCTest 共报告 159 项，131 项通过、28 项按环境跳过、0 项失败。50 张 2× PNG 来自同一次运行，69 份业务 Swift 源文件通过中文注释检查。安装冒烟已完成临时安装和权限诊断，因本机已有手作实例，冷启动、覆盖更新与卸载留待空闲会话复测。
