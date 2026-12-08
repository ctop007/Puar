# 快捷剪贴板、待办与笔记复测

2026-11-29，使用临时 SQLite、独立的 AppKit 文本编辑器和命名剪贴板。文中「正式包」表示从菜单进入签名应用、向其原生控件发送操作，再检查界面与临时库。「宿主」表示装载手作生产代码的独立原生窗口或 XCTest。「存储」表示直接检查临时数据库。操作输入均为合成中文。最终包可执行文件 SHA-256 为 `9ab4159946562f2ac83e0a92f0024e52bb5d46324286994dea74386ac9e91e6e`。

## 确认并修复的问题

| 现象 | 相同输入的复测 |
|---|---|
| 1.0.0 的笔记窗口保存时覆盖了别处已保存的正文，也能把已经删除的记录写回来 | 新版在同一 SQLite 写事务中核对打开时的版本。冲突时草稿仍在，点「保存为副本」会留下两个版本。删除也要核对记录版本。[1.0.0 正式包](../dist/verification/1.0.1/clipboard-organizer/1.0.0/steps.json) · [1.0.1 正式包](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) · [旧版失败](../dist/verification/1.0.1/clipboard-organizer/before/xctest.log) |
| 600 pt 宽度的笔记详情里，一个长标题占了五行 | 标题最多两行，悬停可看全文。同尺寸、同内容的原生视图宿主中，正文第一行从内容区顶部约 46% 移到约 33%。[原生旧窗口](../dist/verification/1.0.1/clipboard-organizer/1.0.0/笔记详情.png) · [原生新窗口](../dist/verification/1.0.1/clipboard-organizer/1.0.1/笔记详情.png) · [暗色修前](../dist/verification/1.0.1/clipboard-organizer/before/dark.png) · [暗色修后](../dist/verification/1.0.1/clipboard-organizer/after/dark.png) |
| 新版的内嵌笔记编辑器仍按独立窗口宽度排版，冲突提示和「保存为副本」在小窗两侧被裁掉 | 内嵌编辑器随详情栏宽度布局，600 pt 窗口中，提示与按钮的文字均完整，按钮距窗口右边 32 pt。[发现时](../dist/verification/1.0.1/clipboard-organizer/before/候选版-冲突按钮裁切.png) · [复测时](../dist/verification/1.0.1/clipboard-organizer/1.0.1/笔记冲突.png) |
| 早期候选已成功导出 62 条记录，原窗口仍显示「导出失败」 | 最终包在保存成功后清除旧提示。用同一条损坏记录触发失败并修复后，重试导出的每条记录都与临时库一致。[候选重试后](../dist/verification/1.0.1/clipboard-organizer/before/候选版-导出重试仍报错.png) · [最终包重试后](../dist/verification/1.0.1/clipboard-organizer/1.0.1/导出重试.png) |
| Tab 聚焦剪贴板的选项按钮后，列表仍吞掉空格 | 按键交给聚焦的原生按钮或分段控件。列表焦点仍能用空格预览，中文组词时空格留给输入法。[修前](../dist/verification/1.0.1/clipboard-organizer/before/xctest.log) · [修后](../dist/verification/1.0.1/clipboard-organizer/after/tests.log) |
| 关闭「翻译所选文本」时，剪贴板偶尔无法重新取得焦点 | 同一条九行记录在前两次操作中连续失焦。改为等待子窗口完成关闭后再显示剪贴板，同查询、同一行和原位置得到恢复。[修前](../dist/verification/1.0.1/clipboard-organizer/before/翻译返回焦点.json) · [修后](../dist/verification/1.0.1/clipboard-organizer/after/翻译返回焦点.json) |

## D07 快捷剪贴板

表中版本为 1.0.1。跨进程定向键盘事件与人工按实体键盘分别记录。AX 代表 macOS 辅助功能接口。

| 状态 | 触发与观察 | 本轮结果与证据 |
|---|---|---|
| D07-01 快捷呼出与选择 | 在独立文本编辑器输入合成文字，指针留在另一块屏，呼出快捷剪贴板 | 宿主读取到的插入点和编辑器报告位置一致。独占注册的 ⌃⌥V 收到系统模拟组合键，经 Carbon 回调一次，原生面板出现且接收键盘。人工按实体键盘未测。[AX 实测](../dist/verification/1.0.1/clipboard-organizer/ax-result.json) |
| D07-02 编辑收藏片段 | 收藏九行记录，从行操作打开「编辑片段」，修改名称，保存并重读 | 原生宿主通过 Tab 进入名称，键入「发布签名」，回车保存后返回片段，重读库内九行正文完整。[面板操作](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) |
| D07-03 搜索没有结果 | 在搜索框标记拼音，测试 7 个组词按键，提交「发布 周报」 | 源码控件宿主通过标记文本组词、带空格筛选、无结果时回车清除并回到四行结果，剪贴板变更计数相同。系统拼音候选窗未测。[控件回归](../dist/verification/1.0.1/clipboard-organizer/after/no-matches.log) |
| D07-04 首次启用历史 | 用新偏好打开剪贴板，首次启用前写入合成旧内容，再输入新内容 | 原生宿主从新偏好连续触发取消、确认，已核对启用开关与空态动作。[本次面板](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) · [跳过旧快照的既有证据](../dist/verification/clipboard/result.json) |
| D07-05 暂停记录与直接粘贴 | 从新偏好开启直接粘贴，核对目标进程、输入框和草稿，再测试只读及失效目标 | 无权宿主退回复制，已有草稿完整。有权宿主的合成编辑器实际收到一次 Cmd+V 与一次粘贴动作，精确写入原输入框的合成草稿。目标失效退回复制，原应用只读选区仅提供复制。暂停时跳过新内容的跨应用操作沿用[旧版宿主证据](../dist/verification/clipboard/result.json)。[AX 报告](../dist/verification/1.0.1/clipboard-organizer/ax-result.json) |
| D07-06 长文本快速预览 | 用空格展开九行，Esc 返回列表，再按一次 Esc | 最终签名包关闭笔记后重开手作菜单，进入快捷剪贴板，空格显示原文九行，第一次 Esc 收起预览，第二次关闭面板。早期签名候选还从状态栏图标走通同一操作。独立宿主核对了输入框焦点与命名剪贴板变更计数。[最终包](../dist/verification/1.0.1/clipboard-organizer/1.0.1/菜单预览.json) · [状态栏入口](../dist/verification/1.0.1/clipboard-organizer/before/设置精修版-菜单与长预览.json) · [键盘记录](../dist/verification/1.0.1/clipboard-organizer/after/翻译返回焦点.json) |
| D07-07 记录范围与回车动作 | 启用自定义来源排除，尝试受保护类型，重置交互偏好 | 合成策略通过，始终排除已识别的密码管理器。保留期限及手动排除项均保留。[本轮套件](../dist/verification/1.0.1/clipboard-organizer/after/tests.log) |
| D07-08 确认清空历史 | 保留一条九行收藏，在设置清空记录，重新读取片段 | 原生宿主在设置打开确认，默认按钮为取消。点「清空历史」后记录归零，收藏重读仍有九行。存储回归另查后到记录。[面板操作](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) · [本轮套件](../dist/verification/1.0.1/clipboard-organizer/after/tests.log) |
| D07-09 历史尚为空 | 开启空历史，按回车进入片段，再按回车取用。读库失败时按回车 | 原生宿主从首次确认到空历史，然后回车打开片段。控件宿主另查读库失败重试。[面板操作](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) · [空态检查](../Tests/ShoubianTests/ClipboardEmptyStateTests.swift) |
| D07-10 删除所选片段 | 从片段行菜单选择删除，分别取消及确认 | 原生宿主点取消后重读仍有一条，再开确认点删除，面板与临时库均归零。[操作结果](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) |
| D07-11 使用所选文本 | 列表中选中第二行，点「更多」按钮的边缘，选择翻译、建待办、收藏 | 宿主真实行操作收到完整九行，第二行的更多按钮点击范围为 26 × 22 pt。[跨模块操作](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) · [亮色](../dist/verification/1.0.1/clipboard-organizer/panel-light.png) · [暗色](../dist/verification/1.0.1/clipboard-organizer/panel-dark.png) |
| D07-12 返回所选记录 | 关闭翻译窗，取消新建待办，在同一剪贴板核对查询、选中行、稳定编号和位置 | 源码宿主的两条窗口返回路径通过。[修后操作](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) |
| D07-13 已收藏为片段 | 在同一选中行点击收藏，进入「常用」 | 宿主从片段取回同一份九行原文。[收藏结果](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) |
| D07-14 屏幕边缘向上展开 | 合成编辑器置于左侧实物副屏右下角，指针留在主屏 | AX 宿主实际面板向上翻，距右边界 4 pt。[坐标](../dist/verification/1.0.1/clipboard-organizer/ax-result.json) |
| D07-15 在鼠标指针旁展开 | 用没有辅助功能权限的独立应用触发，在另一块屏上保留编辑器 | 宿主落在触发时的指针旁，回车复制九行。编辑器仍为原草稿。[实际坐标与取用](../dist/verification/1.0.1/clipboard-organizer/after/翻译返回焦点.json) |

## D08 待办与笔记

| 状态 | 版本与触发 | 本轮结果与证据 |
|---|---|---|
| D08-01 今日待办 | 1.0.0 菜单「快速记待办」输入合成标题、回车，升级后打开菜单 | 原签名旧版写入，原签名新版从菜单读到「青桥验收稿」。[旧版写入](../dist/verification/1.0.1/shell/1.0.0/actions.json) · [安装版读取](../dist/verification/1.0.1/shell/1.0.1/正式安装/actions.json) |
| D08-02 完成历史 | 1.0.0、1.0.1 在 60 条中找到第 42 项，完成，转到完成历史并恢复 | 两版正式包均恢复同一编号。[旧版](../dist/verification/1.0.1/clipboard-organizer/1.0.0/steps.json) · [新版](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) |
| D08-03 独立笔记 | 1.0.0、1.0.1 从菜单打开笔记，在 600 × 380 pt 窗口看长标题、30 行正文，进入原位编辑 | 源码宿主的亮暗同输入正文均从上方三分之一处开始。正式包按「保存为副本」后两个版本各有独立记录。[原生画面](../dist/verification/1.0.1/clipboard-organizer/1.0.1/笔记详情.png) |
| D08-04 空待办与撤销完成 | 1.0.1 对唯一匹配项执行完成，观察过滤后的空态，然后恢复 | 最终包还从唯一匹配项完成后的空态点「撤销完成」，检查原记录恢复，再点删除并取消。[操作记录](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) |
| D08-05 大量列表与检索 | 1.0.0、1.0.1 在真实搜索框输入「第42项」 | 60 条中操作了指定条目，从临时数据库核对状态。[查询与结果](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) |
| D08-06 未保存与删除确认 | 1.0.0、1.0.1 令第二个连接修改同一笔记，再从尚在编辑的窗口点保存。另测外部删除后旧窗保存 | 旧包覆盖了另一位编辑者的已保存正文，1.0.1 正式包保住两份。源码宿主还确认旧编辑器不能复活被删笔记。正式包三选项离开确认未逐一重走。[签名包冲突](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) · [临时库](../dist/verification/1.0.1/clipboard-organizer/after/tests.log) |
| D08-07 导入重复项 | 1.0.1 对相同编号、跨库同名、歧义同名分别预览导入。预览之后再编辑本机项 | 正式包从「导入与导出」和系统文件选择器打开合成 JSON，看到「已有记录」「导入文件」两侧，采用默认保留本机后提示导入 0 条，原正文完整。存储回归补查重复导入及过期预览。[正式包操作](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) · [本轮套件](../dist/verification/1.0.1/clipboard-organizer/after/tests.log) |
| D08-08 导出失败 | 1.0.1 从「导入与导出 → 导出 JSON」选择临时目录。分别取消、正常保存，再在文件面板打开后注入一条损坏记录，修复临时库并从同一窗口重试 | 最终包通过。取消无新文件，普通导出逐项核对 62 条。失败显示可重试提示，目标没有半份文件，先前备份字节不变。修复后重试得到全部 62 条，错误提示已消失。[正常与取消](../dist/verification/1.0.1/clipboard-organizer/1.0.1/steps.json) · [失败与重试](../dist/verification/1.0.1/clipboard-organizer/1.0.1/导出重试.json) · [失败窗口](../dist/verification/1.0.1/clipboard-organizer/1.0.1/导出失败.png) |
| D08-09 从剪贴记录新建待办 | 1.0.1 从原生剪贴板选九行进入「新建待办」，关闭草稿 | 宿主返回同一选中行与查询，取消后没有新条目。九行拆为一行标题、八行备注另有存储回归。[窗口往返](../dist/verification/1.0.1/clipboard-organizer/panel-flow.json) |

本轮检查了原生控件的辅助功能名称，包括「完成」与「恢复」按钮所带的待办标题。人工打开 VoiceOver 后的朗读顺序和真实系统拼音候选窗均未实测。

## 满容量历史的性能

无窗口宿主装入 200 条合成历史，再做 100 次筛选，每次均匹配 20 条。1.0.0 的中位数 / P95 为 2.63 / 3.74 ms，本次为 2.72 / 4.72 ms。两版约 30 秒空闲期的进程写盘增量都为 0，平均单核 CPU 分别约 0.049% 和 0.043%。这是各一次本机采样。[1.0.0 原始样本](../dist/verification/clipboard/history-load.json) · [1.0.1 原始样本](../dist/verification/1.0.1/clipboard-organizer/history-load.json)

插入点呼出用时另在两块实物屏上采样 30 次，从真实前台合成编辑器获取 AX 到弹窗接收键盘并完成 AppKit 绘制，同轮两种测试宿主设置下，P50 分别为 19.1 / 13.2 ms，P95 为 30.3 / 20.5 ms。[首次满样本](../dist/verification/1.0.1/clipboard-organizer/before/AX逐次投递诊断.json) · [系统发键、定向取用均通过时](../dist/verification/1.0.1/clipboard-organizer/ax-result.json)

## 复测入口

先退出正在运行的手作。示例把新证据放进临时目录，每个桌面命令依次运行。独立应用测试使用命名剪贴板。签名应用的笔记测试只加载临时资料库。

```sh
results="$(mktemp -d)"
SHOUBIAN_ORGANIZER_SIGNED_APP="$PWD/dist/手作.app" SHOUBIAN_ORGANIZER_OUTPUT="$results/笔记" SHOUBIAN_ORGANIZER_DIALOGS=1 SHOUBIAN_ORGANIZER_EXPORT=normal SHOUBIAN_CLIPBOARD_MENU_PREVIEW=1 swift test --filter SignedMenuHostTests.testSignedConcurrentNoteAndCompletedHistory
SHOUBIAN_ORGANIZER_SIGNED_APP="$PWD/dist/手作.app" SHOUBIAN_ORGANIZER_OUTPUT="$results/导出重试" SHOUBIAN_ORGANIZER_EXPORT=failure swift test --filter SignedMenuHostTests.testSignedConcurrentNoteAndCompletedHistory
SHOUBIAN_CLIPBOARD_EVIDENCE_DIR="$results/剪贴板" ./script/verify_clipboard_host.sh --flow-only
SHOUBIAN_CLIPBOARD_EVIDENCE_DIR="$results/跨进程" ./script/verify_clipboard_host.sh
SHOUBIAN_CLIPBOARD_EVIDENCE_DIR="$results/插入点" SHOUBIAN_CLIPBOARD_TEST_REGISTERED_CHORD=1 ./script/verify_clipboard_host.sh --ax
```
