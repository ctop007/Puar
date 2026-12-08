# 手作 1.0.0 本机验证

2026 年 11 月 29 日在 Apple M3 Pro、18 GB、macOS 27.2.1（26B131）上验证。目标为 Apple 芯片、macOS 15 起。使用 Swift 6.4.2、macOS 27.2 SDK。两块实物显示器均为 2×，主屏 2304 × 1296 pt，左侧副屏 1512 × 982 pt。本轮没有 macOS 15 设备或 1× 物理显示器。

## 最终安装包

Release 可执行文件的 SHA-256 为 `b99830ebce455aea23cd64941b9d593e3bc1a1b7b4727de67ade8c044e8bea63`，安装 ZIP 为 `c95bb844901ab3f02638a87a9b2efb78cfb7643e9b77e866f72e01993bb0a501`。解压源码到独立目录，用同一版工具链重建，得到相同的可执行文件与安装 ZIP。对工作目录、解压安装包及独立构建的三份 App，严格签名校验均通过。重建记录和三项校验值随交付文件放在 `dist/rebuild.json`、`dist/SHA256SUMS.txt`。[重现步骤](06-native-delivery.md)

将签名包复制到临时「应用程序」，在独立资料目录下启动。通过 Launch Services 再次打开同一应用唤出菜单，再用辅助功能按下「快捷剪贴板」。停用历史的空态出现，向手作进程发送 Esc 后，焦点回到外部编辑器的原文本框，原文与公共剪贴板的变更计数保持原值。安装、正常退出、覆盖更新、卸载均已实际执行。[正式包菜单与剪贴板](../dist/verification/release/menu-clipboard.json) · [启动记录](../dist/verification/release/smoke.json)

普通 SwiftPM 套件选用本机 Mihomo 和上述正式可执行文件，共发现 65 个测试，54 个通过，0 个失败。11 个桌面、计时、权限和长录用例在普通命令中跳过，须通过相应专项命令运行。各功能的专项证据列在下文。设计图册的 116 行状态索引与 232 张亮暗画板均核对过编号和主题。[逐个测试结果](../dist/verification/release/test-suite.json) · [图册和文档核对](../dist/verification/release/state-index.json)

## 剪贴板

在独立的 AppKit 测试应用里输入一行合成文本，让指针远离编辑器。已获辅助功能权限的 XCTest 进程调用手作的生产代码，从外部应用读取当前输入框，检查弹窗位置，再把同一个输入框的原生几何作为独立参照。测试发现 macOS 对零宽选区返回的位置可能偏移整整一行。修正后，独立编辑器报告的插入点与手作采用的位置一致，指针已移到另一块显示器。右下角的弹窗在输入行上方展开，和右侧可用边界相距 4 点。实测坐标、指针距离和最终窗口边界保存在下方 JSON。开启直接粘贴后，合成编辑器收到了完全相同的文字。测试用独立命名的剪贴板，粘贴事件只发给该编辑器的进程。[跨进程定位与粘贴实测](../dist/verification/clipboard/ax-result.json)

另一对无辅助功能权限的应用验证了触发时的指针定位。回车取回完整九行并归还焦点，草稿保持原状。空格预览、逐层 Esc、翻译后返回、待办草稿取消后恢复选中行均通过。清空历史后，主动收藏的九行片段仍可回读。测试用真实控件点击了「更多」按钮的边缘。行高 43 pt，按钮 26 × 22 pt。关闭预览后在另一块屏幕重新打开，原生面板清除了旧搜索和旧选择，列表重新获得焦点。空闲 60 秒后，夹具确认面板对象已经释放。[无授权流程](../dist/verification/clipboard/result.json) · [面板测量](../dist/verification/clipboard/panel-metrics.json) · [亮色](../dist/verification/clipboard/light.png) · [暗色](../dist/verification/clipboard/dark.png)

在独立剪贴板与资料库内保存满 200 条长中文记录，空闲轮询由约 450 ms 退到 1.2 秒。随后的 30.42 秒空闲期内，测试进程耗用 14.8 ms CPU，折合单核 0.049%，进程写盘计数增量为零。做 100 次内存筛选，每次从 200 条中找出 20 条，P95 为 3.74 ms。[满容量历史测量](../dist/verification/clipboard/history-load.json)

在同一搜索框中用 AppKit 标记尚未提交的拼音，再分别走方向键、空格、回车和 Esc。七个键都交回输入法。提交「发布」得到两项，继续输入「 周报」后只剩带空格的一项，并可用空格预览全文。历史为空时用回车进入片段；读取失败时回车重试会保住原剪贴板。这些用例使用合成输入与独立剪贴板。[中文组词回归](../Tests/ShoubianTests/ClipboardCompositionTests.swift) · [空态与错误回归](../Tests/ShoubianTests/ClipboardEmptyStateTests.swift)

## 截图、翻译与贴图

在两块实物屏上各打开一张合成纸张，将 40 行中文排进原来的 242 × 133 pt 选区。用 ScreenCaptureKit 只截取测试纸张和结果面板，逐像素比较 WindowServer 实际合成的画面。两块屏在打开和滚动时，选区外变化均为 0 个像素；点击或 Esc 关闭后，整张纸与原图完全一致。Vision 从两屏纸张截图中都读出了中文标题「海岸观察」和英文正文。[系统画面对比](../dist/verification/capture/windowserver.md) · [实际浮层](../dist/verification/capture/windowserver-overlay.png) · [滚动后](../dist/verification/capture/windowserver-scrolled.png)

在录制权限页的深色截图上复现过中文 OCR 漏识，英文优先时只读出了数字和零碎的拉丁字符。启用 Vision 自动语言检测后，同图可读出「系统声音」「麦克风」和完整的权限提示，同时保留英文。中英混排回归在修改前失败，修改后通过。[同图识别对照](../dist/verification/capture/ocr-languages.json)

另以离屏测试复核了布局、滚动和关闭时的窗口生命周期。系统报告英→简中、简中→英均受支持，但本机没有安装对应语言包。真实跨语译文、断网翻译和翻译全链路的时延仍待装包验证。[离屏像素报告](../dist/verification/capture/overlay.json) · [语言状态](../dist/verification/capture/languages.json)

在真实副屏创建贴图时，发现 AppKit 可能用主屏约束初始窗口，已按截图所属显示器初始化贴图。复测覆盖两个窗口独立关闭、透明度、折叠、恢复尺寸和屏外回收。异缩放裁切、反向拖动、撤销重做和导出像素用合成位图回归。[贴图宿主测试](../Tests/ShoubianTests/PinWindowTests.swift) · [截图与标注测试](../Tests/ShoubianTests/CaptureTests.swift)

## 菜单、待办和设置

非激活菜单弹出后，原应用仍在前台。单次菜单退出事件可关闭菜单。快速待办保存后能从独立 SQLite 库读回，中文组词时回车交给输入框。待办完成历史按日期分组，笔记在右侧原位编辑。设置覆盖系统保留组合键、被其他进程独占的组合键以及重启后原绑定的保留。[菜单亮色](../dist/verification/shell/menu-light.png) · [菜单暗色](../dist/verification/shell/menu-dark.png) · [笔记编辑](../dist/verification/shell/organizer-note-editor.png) · [快捷键设置](../dist/verification/shell/settings-shortcuts.png)

待办和笔记在两个资料库中同名时，导入预览列出两份内容并默认保留本机版。数据库存在坏记录时导出中止，原有备份文件逐字节保留。亮暗预览使用合成笔记。[冲突对照](../dist/verification/shell/import-conflict-comparison.png) · [临时库回归](../Tests/ShoubianTests/OrganizerTests.swift)

## 性能

### 仅菜单栏常驻

将最终签名包临时安装，关闭历史与自动订阅刷新。每轮启动一个新进程，先等 2 分钟，再连续约 10 分钟采样，最后正常退出。三轮共 351 次采样，均满足原定的内存中位数 ≤60 MiB、P95 ≤80 MiB、单核平均 CPU <0.5% 预算。[三轮原始结果](../dist/verification/release/idle.json) · [所测可执行文件摘要](../dist/verification/release/idle-binary.sha256)

| 轮次 | 采样数 | 首末样本间隔 | 主进程物理内存中位数 / P95 | 平均 CPU | 进程写盘 | 处理器封装空闲唤醒 / 中断唤醒 | WindowServer RSS 启动前 → 采样后 |
|---|---|---|---|---|---|---|---|
| 1 | 118 | 599.96 秒 | 16.66 / 16.78 MiB | 0.0285% | 0 B | 0 / 61 | 85.84 → 75.89 MiB |
| 2 | 117 | 600.07 秒 | 16.22 / 16.30 MiB | 0.0103% | 0 B | 0 / 40 | 85.25 → 91.64 MiB |
| 3 | 116 | 600.11 秒 | 16.41 / 16.47 MiB | 0.0042% | 0 B | 0 / 14 | 97.81 → 82.25 MiB |

首轮另在 55.81 秒内查询同一进程 12 次，每次均观察到 0 个子进程、0 个打开的互联网套接字。这些是间隔快照。WindowServer 服务于整台机器，其 RSS 也随其他应用变化。结束后三个进程均已正常退出，覆盖更新产生的备份与在位 App 都通过签名和 SHA 检查，卸载后两份均移入临时废纸篓。[进程与套接字采样](../dist/verification/release/idle-services.json) · [安装和卸载复测脚本](../script/verify_release.sh)

### 打开工具和处理图像

在授权的 XCTest 宿主中连续呼出剪贴板 30 次。每次从生产入口读取当时的前台应用、指针和 AX 插入点，计时直到面板获得键盘输入并提交显示。中位数 28.89 ms，P95 73.02 ms，最慢一次 276.19 ms。系统已注册 ⌃⌥V，向测试进程发送 Carbon 热键事件也确实打开了列表。实体键盘按下这组键的端到端操作留待人工验证。[剪贴板计时与范围](../dist/verification/clipboard/ax-result.json)

单独测了一次正式包的新进程启动。先让外部编辑器就绪，再启动手作，从发起启动到菜单命令可用共 901.93 ms，按下「快捷剪贴板」至空态出现为 165.37 ms。发起启动至首次空态共 1067.66 ms。随后向手作发 Esc，到弹窗关闭且原编辑器归焦为 204.96 ms。此次保留了系统缓存，时间包括 Launch Services、辅助功能查询和轮询。[首次打开实测](../dist/verification/release/menu-clipboard.json)

菜单打开 30 次，从生产菜单入口到下一次屏幕刷新，P95 为 48.2 ms。1920 × 1080 的合成快照就绪后打开实际框选面板 30 次，至取得输入焦点和下一次屏幕刷新的 P95 为 65.9 ms。此项从快照就绪开始，未计入读取真实桌面的耗时。[菜单计时](../dist/verification/shell/menu-performance.json) · [截图遮罩计时](../dist/verification/shell/capture-selector-performance.json)

同一 Release 优化测试宿主中，Vision 首次处理合成 1080p 双栏图耗时 585 ms，预热后 30 次 OCR 中位数 159.2 ms，P95 为 276.5 ms。每次都读回了中文与英文。做完一次预热后空闲 60 秒，进程 physical footprint 为 78.61 MiB。再做 30 次 OCR、建立和关闭结果浮层，最后一次关闭后空闲 60 秒为 83.08 MiB，比同口径基线高 4.47 MiB。[OCR 与内存采样](../dist/verification/shell/capture-performance.json)

## 录制

短片用 H.264 和 AAC 封装为 MP4。暂停的 4.7 秒从成片移除。解码后，画面在 0.8000 秒从蓝色变为红色，模拟系统音在 0.8025 秒从 440 Hz 变为 880 Hz，两者相差 2.5 ms，另一路 960 Hz 仍可检出。末尾加入一个损坏片段，之前的有效片段仍可导出。单独终止写入进程后，15.8 秒输入恢复出 14.2 秒可解码视频。仅录音的 M4A 能解码出 700 Hz。第一次保存到无效位置后可换路径重试。[MP4 样片](../dist/verification/recording/synthetic.mp4) · [M4A 样片](../dist/verification/recording/synthetic.m4a) · [音画切换](../dist/verification/recording/synthetic.mp4.json) · [进程退出恢复](../dist/verification/recording/process-interruption.json)

已获屏幕录制权限的 XCTest 宿主用 ScreenCaptureKit 捕获单独进程的合成动画窗口，系统音与麦克风均关闭。连续采集 1800.012 秒后关闭源窗口，导出 1800.892 秒、512 × 288 的 MP4，末帧可解码，坏片段数为零。全片有 51,258 个压缩样本，平均每秒 28.46 个。临时片段共 77.51 MiB，成片 76.32 MiB。[30 分钟窗口长录](../dist/verification/recording/soak-result.json) · [临时磁盘增长](../dist/verification/recording/soak-progress.json)

第二次实录在 676.87 秒时遇到系统采集连接中断，恢复出了 677.41 秒可播放视频。AVFoundation 给出 18,982 个可呈现画面，间隔中位数 33.33 ms，P95 为 40.00 ms，最长 371.67 ms。逐帧识别图案后发现，30 Hz 动画有 7.76% 的时间格未出现在解码画面中。这一比例包括测试图案绘制、采集和编码全过程，只对应这次中断复测。录制面板另用合成授权状态核对了亮暗外观下的准备、缺权限和草稿恢复。[逐帧测量](../dist/verification/recording/window-cadence/soak-cadence.json) · [中断后的视频](../dist/verification/recording/window-cadence/recovered-window.mp4) · [录制专项记录](../dist/verification/recording/README.md)

另一路 30 分钟测试给生产写入器同时送入合成画面、模拟系统音和模拟麦克风。解码 1800.000 秒 MP4，在第 2、900、1798 秒三个位置，两路变调都比画面变色晚约 1.67 ms。在 2.5 ms 检测步长下，首尾没有测出累计漂移。450 个临时片段均可读，提交 54,000 帧后 ffprobe 解出 53,992 帧。三路输入共用单调时钟；实体声卡、麦克风和屏幕采集各自时钟的同步仍需上机验证。[三个标记的时间戳](../dist/verification/recording/avsync/sync-markers.json) · [完整文件解码结果](../dist/verification/recording/avsync/playback.json) · [播放片尾标记](../dist/verification/recording/avsync/marker-1798s.mp4)

## 代理

从临时 YAML 打开订阅预览，生产界面显示了 HTTP 和 SOCKS5 两个合成节点。OCR 从实际视图渲染中读回两个节点名称，确认导入之前，节点库为空且代理未启动。[订阅预览画面](../dist/verification/shell/proxy-subscription-preview.png)

使用本机已有的 Mihomo 1.19.34。测试进程分别启动独立核心、两个 HTTP 节点和源站，所有请求仅经过本机回环地址。通过真实 mixed-port 的响应核对了队首 A、切至 B、全部失效时阻止新连接、A 连续两次恢复后接回新连接。已建立的 B 隧道仍可继续工作。规则放行的直连和全局直连也都抵达了合成源站。生产控制器的启动、正常关闭、临时配置回收与端口释放另有测试。[故障接替测试](../Tests/ShoubianTests/ProxyCoreIntegrationTests.swift) · [控制器测试](../Tests/ShoubianTests/ProxyLaunchTests.swift)

另从最终签名包的菜单进入「网络代理」，在「仅本地端口 / 直连」点击连接，经真实 mixed-port 收到本机源站的响应。断开后监听端口关闭，看护与核心都退出，连接前后的系统代理读数一致。单次会话 5 次采样的 physical footprint 中位数为手作 41.47 MiB、看护 2.63 MiB、Mihomo 15.58 MiB（合计约 59.7 MiB）。[正式包代理验收](../dist/verification/release/menu-proxy.json)

系统接入用私有偏好文件和真实的 SCNetworkProtocol 对象验证。测试写入器将暂存的变更落盘并重开，核对原值恢复和保留第三方更改。系统拒绝未授权的 SCPreferencesLock，拒权路径已覆盖。真实活动网卡上的管理员授权、提交与应用留待使用者选择系统接入时验证。[网络偏好测试](../Tests/ShoubianTests/ProxyPreferencesTests.swift)

## 复测入口

在源码根目录执行。下例将本机已有的 Mihomo 同时用于自动化套件和签名包菜单测试，请换成实际核心路径。缺少核心时，普通套件会跳过依赖它的用例。`--ax` 的定位和粘贴分别依赖测试宿主已有的辅助功能与发送事件权限。系统画面对比依赖测试宿主的屏幕录制权限。复测安装与静置前请先退出正在使用的手作。图册核对使用 Node.js 和装有 Pillow 的 Python 3。

```sh
./script/build_and_run.sh --package
export SHOUBIAN_TEST_MIHOMO='/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo'
SHOUBIAN_TEST_APP="$PWD/dist/手作.app/Contents/MacOS/Shoubian" swift test
./script/verify_clipboard_host.sh
./script/verify_clipboard_host.sh --panel-only
./script/verify_clipboard_host.sh --ax
./script/verify_clipboard_host.sh --history-load
./script/verify_translation_windows.sh
./script/verify_signed_menu.sh
./script/verify_signed_menu.sh --proxy
./script/verify_release.sh smoke
./script/verify_release.sh idle
./script/verify_state_index.py
```

下列专项使用合成窗口或生成的图像。长录按真实时间运行 30 分钟。性能测试使用 Release 优化的测试宿主。运行需要显示桌面的专项时，应依次执行，以免窗口相互争用焦点。

```sh
SHOUBIAN_SHELL_LIVE=1 SHOUBIAN_SHELL_EVIDENCE="$PWD/dist/verification/shell" swift test --filter ShellHostTests
SHOUBIAN_CAPTURE_EVIDENCE="$PWD/dist/verification/capture" swift test --filter CaptureHostTests
SHOUBIAN_PERFORMANCE=1 SHOUBIAN_PERFORMANCE_DIR="$PWD/dist/verification/shell" swift test -c release --filter ShellPerformanceTests
SHOUBIAN_RECORDING_EVIDENCE_DIR="$PWD/dist/verification/recording" swift test --filter RecordingTests
SHOUBIAN_RECORDING_HOST_SMOKE=1 SHOUBIAN_RECORDING_EVIDENCE_DIR="$PWD/dist/verification/recording" swift test --filter RecordingHostTests
SHOUBIAN_RECORDING_HOST_SOAK=1 SHOUBIAN_RECORDING_EVIDENCE_DIR="$PWD/dist/verification/recording" swift test --filter testThirtyMinuteWindowAndInterruption
python3 script/verify_recording_sync.py "$TMPDIR/shoubian-sync-$(date +%s)" --seconds 1800
```

## 需要在使用者环境中验的部分

正式包自己的只读检测显示，辅助功能、事件投递和屏幕录制均未授权，麦克风尚未请求。测试宿主和正式包分别受 macOS 授权。下表列出安装后的验收条件。[正式包权限](../dist/verification/release/permissions.json) · [测试宿主权限](../dist/verification/recording/host-permission.json) · [116 个状态](08-state-coverage.md)

| 条件 | 可以怎样验证 |
|---|---|
| 日常编辑器、实体键盘与中文输入法 | 在文本编辑里打半句，把指针移到副屏，实际按 ⌃⌥V。允许辅助功能后应贴着输入行。选词时空格应先交给输入法。默认回车复制；单独开启并授权直接粘贴后再试原输入框。 |
| 已下载英简中语言包 | 选混排样例，看到实际跨语译文，再断网复测。记录从框选到第一段译文出现所用的时间。 |
| 正式包录屏、系统声音与实体麦克风授权 | 录自己的测试窗口，分别选择两种音源和双音源；暂停后继续。保存后播放，核对声音与画面从头到尾同步。 |
| 可用于测试的网络配置 | 选择系统接入，检查授权提示和生效配置，断开后核对原值。另一工具改过设置时可保留其更改。 |
| macOS 15、实体 1×/2× 混接与显示器状态变化 | 在最低系统版本启动。两屏分别框选和呼出，再观察切换桌面空间、睡眠唤醒及物理拔插后浮窗与贴图的位置。 |
