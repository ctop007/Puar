# 1.0.1 截图、标注、贴图与翻译复测

用 1.0.0 源码归档重建旧窗口，把相同的合成文字、鼠标位置和窗口尺寸交给 1.0.1。表中「宿主」表示操作了 XCTest 进程中的生产 AppKit/SwiftUI 控件。「逻辑」表示调用了对应的算法或写入器。「待验」表示本轮缺少条件。正式包菜单入口另见本轮交付总表。

## 修复对照

| 问题 | 1.0.0 复现 | 1.0.1 同输入复测 |
|---|---|---|
| 标注工具点「文字」，在图上落点后编辑框立即消失，无法输入 | 对合成原图点同一位置，原生输入框已被销毁，画布中也没有文字对象。[旧画面](../dist/verification/1.0.1/capture/before/text-entry.png) | 首次点击出现文字输入框，输入「潮水」后可撤销、重做并读回同一文字。[新画面](../dist/verification/1.0.1/capture/after/text-entry.png) |
| 窄选区中左右两栏的起始行错开，左栏长译文把右栏挤出首屏 | 270 × 155 pt 视口内，右栏首行出现在 y=339.30 pt。[旧画面](../dist/verification/1.0.1/capture/before/staggered-columns.png) | 右栏从原文的 y=51.15 pt 开始，保留 8 pt 栏距。[新画面](../dist/verification/1.0.1/capture/after/staggered-columns.png) |
| 从所选记录打开翻译并编辑，再打开语言管理，编辑窗立即关闭并执行返回剪贴板 | 语言管理打开时，草稿窗消失，返回回调已经执行一次。[旧窗口测量](../dist/verification/1.0.1/capture/before/language-window.json) | 草稿与语言管理各有窗口，再次打开语言管理会定位现有窗口。原草稿仍可编辑，点击关闭翻译时才返回。[新窗口测量](../dist/verification/1.0.1/capture/after/language-window.json) |
| 已选英语作为首选译文语言，下次打开语言管理时被换成简中 | 隔离测试偏好中存入 `en`，打开语言管理，目标和原文两个断言均失败。[旧版断言](../dist/verification/1.0.1/capture/before/regression.txt) | 语言管理显示简中→英语，打开不会改变已有目标。截图识别仍按实际源语言选择译文。[回归用例](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| Retina 上从半点坐标框选后，面板覆盖了选区外一像素宽的边线 | 2× 主屏的 242 × 133 pt 选区打开时，选区外有 749 个像素发生变化。[旧画面](../dist/verification/1.0.1/capture/before/fractional-ws/windowserver-overlay.png) · [旧系统画面测量](../dist/verification/1.0.1/capture/before/fractional-ws/fractional-display-0.json) | 主、副屏的半点选区在打开和滚动后，选区外变化均为 0，点击或 Esc 关闭后整张纸与原图逐像素一致。[新画面](../dist/verification/1.0.1/capture/after/fractional-ws/windowserver-overlay.png) · [两台屏的系统画面测量](../dist/verification/1.0.1/capture/after/fractional-ws/windowserver.json) |

在最小窗口中用同一张带矩形、马赛克和中文的裁片检查两种外观。截图只取标注编辑器的系统窗体。[亮色](../dist/verification/1.0.1/capture/after/annotation-min-light.png) · [暗色](../dist/verification/1.0.1/capture/after/annotation-min-dark.png) · [逐步操作记录](../dist/verification/1.0.1/capture/after/annotation-steps.json)

## 逐状态操作

下表统一使用 1.0.1 源码。D02–D03 的框选背景为 440 × 260 pt 自绘纸张。D05 的系统画面检查只允许截取测试进程自己的纸张和译文窗口。两台实物显示器均为 2×。翻译结果排版用同语种输入驱动生产显示视图。英→简中与简中→英的系统语言包都未安装。每个测试的版本、结果与耗时见[运行回执](../dist/verification/1.0.1/capture/tests.json)。

| 状态 | 操作及结果 | 证据 |
|---|---|---|
| D02-01 框选与尺寸 | 在原生选区拖动一张合成纸张，松手生成操作条。 | 宿主 · [框选及按钮链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D02-02 操作条 | 分三次框选，分别点标注、贴图、翻译。贴图/译文面板使用本次选区。 | 宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D02-03 取消 | 有选区时执行 Esc 清除选框，空选择器再 Esc 关闭。 | 宿主 · [键盘操作](../Tests/ShoubianTests/CaptureTests.swift) |
| D02-04 屏幕拒权 | 正式包本轮权限读数见发布记录。未替用户触发或同意系统授权。首次拒绝后从系统设置返回仍待本人验证。 | 待验 · [原生权限路径](../Sources/Shoubian/Capture/CaptureController.swift) |
| D02-05 多屏 | 在副屏的合成纸张中框选，分别校验贴图归属和译文全局矩形。 | 宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D02-06 像素刻度 | 同一反向选区在 1× 和 2× 坐标上换算原图像素。未接入实体 1× 屏。 | 逻辑 · [裁切断言](../Tests/ShoubianTests/CaptureTests.swift) |
| D02-07 小选区、反向拖动 | 从 18,20 拖到 19,21，无操作条；从右上向左下再拖，出现操作条。 | 宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D02-08 重选 | 点击「重选」，确认旧按钮清除，在同一面板重新拖动。 | 宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-01 空画布 | 点击框选后的「标注」打开编辑器，初始画布来自裁片。 | 宿主 · [编辑器操作](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-02 图形与手柄 | 用选择工具拖动整个矩形，再拖右上手柄；对比两端坐标和尺寸，撤销和重做各恢复对应坐标。 | 宿主 · [操作记录](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-03 文字与马赛克 | 用分段控件选马赛克并拖动，选文字并输入「海边的合成标注」。 | 宿主 · [编辑器操作](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-04 复制 | 把标注扁平化 PNG 写入单独命名剪贴板，并解码 PNG。公共剪贴板和整包「已复制」按钮反馈未实测。 | 逻辑 · [私有剪贴板操作](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D03-05 撤销重做 | 新画矩形，按工具条「撤销」「重做」，检查对象个数及导出。 | 宿主 · [编辑器操作](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-06 未保存关闭 | 在编辑器上执行关闭，保留三项标注并点「取消」，回到原画布。 | 宿主 · [编辑器操作](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-07 保存失败 | 向不存在的父目录写入，检查三项标注和未保存标志仍在。换有效路径调用生产写入器，PNG 可解码，画面抽样与原画布相符；继续编辑会清除「已保存」。 | 逻辑 · [写入与重试](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D03-08 选择保存位置 | 在编辑器上打开「存为 PNG…」，取消并重开。独立原生宿主在系统面板前往含唯一标记的临时目录，核对文件名后点保存。回读 640 × 320 的 PNG，隔行隔列取样得到 260 个红色标注像素，未保存标记清除，窗口正常关闭。 | 宿主 · [系统表单动作及读数](../dist/verification/1.0.1/capture/after/system-actions.json) · [实际 PNG](../dist/verification/1.0.1/capture/after/system-saved.png) · [取消与重开](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D04-01 单张贴图 | 最终安装包的独立偏好副本从菜单打开空贴图管理页并关闭。另在宿主的选区工具条点「贴图」，原生浮窗出现，关闭后不再可见。 | 副本实操 · [菜单画面](../dist/verification/1.0.1/shell/1.0.1/设置副本/空贴图.png)；宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D04-02 透明度 | 依次执行 100%、50%、25%、75%、100%，取合成窗体中心像素，关闭按钮保持可见可用。 | 宿主 · [透明度](../Tests/ShoubianTests/PinWindowTests.swift) |
| D04-03 折叠 | 从右键菜单折叠其中一张，点击副屏边缘条中心，原贴图恢复，另一张始终可见。 | 宿主 · [点击坐标和窗口数](../dist/verification/1.0.1/capture/after/pin-actions.json) |
| D04-04 上下文菜单 | 通过原生上下文菜单动作改变透明度、缩放和置顶，逐项检查属性。 | 宿主 · [菜单操作](../Tests/ShoubianTests/PinWindowTests.swift) |
| D04-05 多贴图 | 两块屏各一张，独立折叠和关闭，核对剩余窗口编号。 | 宿主 · [双贴图](../Tests/ShoubianTests/PinWindowTests.swift) |
| D04-06 副屏 | 在左侧实物副屏指定矩形生成贴图，窗口显示器编号对应副屏。 | 宿主 · [真实显示器](../Tests/ShoubianTests/PinWindowTests.swift) |
| D04-07 越界或断屏 | 将窗口移出可用屏幕并模拟失效显示器编号，触发屏幕变化，核对回收位置。实体拔线待验。 | 宿主 · [位置回收](../Tests/ShoubianTests/PinWindowTests.swift) |
| D04-08 大小与关闭 | 菜单放大并还原。另在独立原生进程打开「关闭全部贴图…」，用 Esc 取消，两张仍可见。重新打开后按「全部关闭」，窗口和清单均归零。 | 宿主 · [窗口数与确认动作](../dist/verification/1.0.1/capture/after/system-actions.json) · [菜单操作](../Tests/ShoubianTests/PinWindowTests.swift) |
| D05-01 快捷框选 | 从生产选择器在合成纸张上拖动，仅截取该裁片。正式包对第三方桌面的授权及实体快捷键待验。 | 宿主 · [选择器](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D05-02 本地识别 | 在两台屏实际捕获的测试纸张上运行 Vision，读回中英文字。启动 OCR 后可在面板点取消。 | 宿主 · [各屏识别结果](../dist/verification/1.0.1/capture/after/windowserver.json) |
| D05-03 原位结果 | 整点及半点框选各测两台屏，纸张叠加译文后的选区外变化均为零。 | 宿主 · [整点](../dist/verification/1.0.1/capture/after/windowserver.json) · [半点](../dist/verification/1.0.1/capture/after/fractional-ws/windowserver.json) |
| D05-04 无文字 | 给本机识别器纯白位图，观察模型进入「没有识别到文字」，随后取消。 | 逻辑 · [纯白图回归](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D05-05 双栏 | 左侧十次重复短句、右侧标题从较低位置起排，在 270 × 155 pt 窗口中查看首屏两栏。 | 宿主 · [修后截图](../dist/verification/1.0.1/capture/after/staggered-columns.png) |
| D05-06 长文 | 40 行中文从顶部显示，在原生滚动区滚动 150 pt，选区以外的像素变化均为零。 | 宿主 · [滚动后画面](../dist/verification/1.0.1/capture/after/fractional-ws/windowserver-scrolled.png) |
| D05-07 缺包 | 向 macOS 查询两个语对，均为支持但尚未安装，模型停在缺包提示，取消后回到空闲。 | 宿主 · [系统报告](../dist/verification/1.0.1/capture/after/languages.json) |
| D05-08 关闭恢复 | 两台屏幕各做点击关闭、重新打开、Esc 关闭。每次关闭后的整张合成纸张与原图逐像素相同。 | 宿主 · [系统测量](../dist/verification/1.0.1/capture/after/fractional-ws/windowserver.json) |
| D05-09 离线跨语翻译 | 待本机安装英简中模型后离线重走选区。 | 待验 · [本机依赖](../dist/verification/1.0.1/capture/after/languages.json) |
| D05-10 RTL | 用合成阿拉伯语短词渲染原生面板，测得所有浅色字形都位于视口右侧三分之一区域。真实阿语翻译仍待语言包。 | 宿主 · [RTL 画面](../dist/verification/1.0.1/capture/after/rtl.png) |
| D05-11 截图后翻译 | 通过「翻译」按钮从选择器进入译文窗口，核对全局矩形，取消后重新框选。 | 宿主 · [操作链](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) · [动作回执](../dist/verification/1.0.1/capture/after/annotation-steps.json) |
| D06-01 原文与译文 | 私有剪贴板启动翻译窗口，编辑原文，改为相同语种，核对结果。真实跨语翻译仍需系统语言包。 | 宿主 · [输入与模型](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D06-02 输入为空 | 在空私有剪贴板上打开文本翻译，检查输入提示及禁止提交。 | 宿主 · [最小窗口](../dist/verification/1.0.1/capture/after/text-empty-light.png) |
| D06-03 取消或换输入 | 启动后立即改原文、换目标语，旧任务不可覆盖新文本。 | 逻辑 · [取消断言](../Tests/ShoubianTests/CaptureTests.swift) |
| D06-04 首次使用目标 | 最终安装包的独立偏好副本从设置打开「管理翻译语言」，看到缺包再关闭。另在宿主用英语作为首选目标，打开管理仍保持英语。 | 副本实操 · [管理页](../dist/verification/1.0.1/shell/1.0.1/设置副本/语言包.png) · [动作](../dist/verification/1.0.1/shell/1.0.1/设置副本/actions.json)；宿主 · [语言状态](../dist/verification/1.0.1/capture/after/languages.json) |
| D06-05 非文本或受保护 | 分别给独立剪贴板写 PNG 类型、受保护标记的合成文本，窗口提示正确，受保护原文未进入编辑框。 | 宿主 · [输入过滤](../Tests/ShoubianTests/CaptureRoundTwoTests.swift) |
| D06-06 超限 | 在命名剪贴板放入 10,500 字，全文进入原生窗口且禁止提交，缩短后恢复可用。 | 宿主 · [亮色](../dist/verification/1.0.1/capture/after/text-long-light.png) · [暗色](../dist/verification/1.0.1/capture/after/text-long-dark.png) |
| D06-07 下载 | 检查缺包状态后取消。尚未触发系统下载、安装及断网恢复。 | 待验 · [语言状态](../dist/verification/1.0.1/capture/after/languages.json) |
| D06-08 翻译不可用 | 实测系统回报缺包，切换同语种可读回原文。实际模型运行失败后的重试未强制造错。 | 宿主 · [模型状态](../dist/verification/1.0.1/capture/after/languages.json) |
| D06-09 所选剪贴记录 | 打开所选文本、在原生输入框修改，再开语言设置。原文窗口与返回次数在关闭前后分别核对。 | 宿主 · [改前](../dist/verification/1.0.1/capture/before/language-window.json) · [改后](../dist/verification/1.0.1/capture/after/language-window.json) |

## 复测方法

在源码目录运行。第一条命令建立临时证据目录，后续操作只使用测试纸张、测试窗口和独立命名的剪贴板。双屏截图依赖测试宿主已有的屏幕录制权限。运行时给测试窗口保留桌面焦点。

```sh
capture_result="$(mktemp -d)"
SHOUBIAN_CAPTURE_LIVE=1 SHOUBIAN_CAPTURE_ROUND="$capture_result" swift test --filter 'CaptureRoundTwoTests|PinWindowTests'
SHOUBIAN_HALF_POINT=1 SHOUBIAN_D05_WINDOWSERVER="$capture_result" swift test --filter testOriginalRegionOnEveryDisplayUsingOnlyOwnedWindows
```

系统文件面板保存与多贴图确认可用 `bash script/verify_capture_app.sh "$capture_result"` 复测。脚本将当前捕捉模块和生成色块的测试入口编入独立 AppKit 进程，跨进程操作使用 XCTest 宿主已有的辅助功能及事件权限。

逐项断言及旧版复现结果见[本轮测试记录](../dist/verification/1.0.1/capture/tests.json)。
