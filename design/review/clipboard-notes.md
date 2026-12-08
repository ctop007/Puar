# 快捷剪贴板

在邮件里写到「会议链接」时，按 ⌃⌥V，最近复制的文字就在插入点旁展开。直接打字找记录，按 ↑↓ 移动，空格看全文。每次呼出都使用当时的输入位置。[当前亮色画板](clipboard-at-caret.png)

原生弹窗已可单独检视。以下两图来自 AppKit 对实际视图的离屏绘制，使用五条合成记录。搜索栏的调节按钮提供剪贴板选项，每条记录的「…」只操作当前记录。[原生亮色](clipboard-native-light.png) · [原生暗色](clipboard-native-dark.png)

## Clipy 源码对照

本次核对了 Clipy 正式版 1.4.2 的固定提交 `16a7b4a5`。其主菜单、历史、片段各有可配置快捷键，默认分别为 ⇧⌘V、⌃⌘V、⇧⌘B。快捷键回调把菜单类型交给同一个菜单管理器。[正式版](https://github.com/Clipy/Clipy/releases/tag/1.4.2) · [默认键位](https://github.com/Clipy/Clipy/blob/16a7b4a5fe05ac881a7e12e3d8b9aea96a2c537f/Clipy/Sources/AppStorage/AppStorageValues.swift#L188-L210) · [注册与回调](https://github.com/Clipy/Clipy/blob/16a7b4a5fe05ac881a7e12e3d8b9aea96a2c537f/Clipy/Sources/Services/HotKeyService.swift#L48-L82)

收到命令后，Clipy 选出相应的 AppKit 菜单，再把 `NSEvent.mouseLocation` 传给弹出方法。这个坐标代表鼠标指针，即使键盘正在另一个位置输入。开发分支 `e4c67d4c` 的搜索菜单也默认取同一坐标，并在弹出后让搜索框接收输入。手作借鉴就地展开、键盘取用的方式，并为文字输入场景加入插入点优先定位。[正式版菜单与坐标](https://github.com/Clipy/Clipy/blob/16a7b4a5fe05ac881a7e12e3d8b9aea96a2c537f/Clipy/Sources/Managers/MenuManager.swift#L105-L144) · [开发分支搜索菜单](https://github.com/Clipy/Clipy/blob/e4c67d4c34d180b236aad19f9083dc370427b2d7/Clipy/Sources/Menus/AlternaiveSearchMenu.swift#L43-L60) · [Apple 对鼠标位置的定义](https://developer.apple.com/documentation/appkit/nsevent/mouselocation)

Clipy 选中普通历史项后先写入系统剪贴板。它另行检查自动粘贴开关和辅助功能权限，在条件满足时模拟粘贴快捷键。手作保留这两个动作的区别，默认回车复制并回到原应用。用户可以在设置中启用直接粘贴。[历史项与剪贴板](https://github.com/Clipy/Clipy/blob/16a7b4a5fe05ac881a7e12e3d8b9aea96a2c537f/Clipy/Sources/Services/PasteService.swift#L69-L103) · [自动粘贴条件](https://github.com/Clipy/Clipy/blob/16a7b4a5fe05ac881a7e12e3d8b9aea96a2c537f/Clipy/Sources/Services/PasteService.swift#L129-L153)

## 弹窗贴在哪里

| 触发时的情况 | 手作画板与行为 |
|---|---|
| 正在文字框里输入 | D07-01。先记录原应用、原输入目标和当时的鼠标位置，再聚焦弹窗。若目标能提供插入点矩形，从当前行下缘展开，留出能看到插入光标的间隔。弹窗内的搜索输入不会重设锚点。 |
| 插入点靠近屏幕右下角 | D07-14。下方放不下时翻到当前输入行上方，右侧空间不够就向左收进同一显示器。上下都较挤时缩短可见列表，用纵向滚动查看其余记录。所选行的操作菜单优先向右展开，右侧空间不足时向左展开，并收进屏幕上下边界。 |
| 无文本插入点、未获辅助功能授权，或应用未提供可信坐标 | D07-15。取按键瞬间的鼠标坐标，在指针所在显示器就近展开。查看记录、搜索、复制都可继续。 |
| 用户切换应用或原输入框被关闭 | 仍可复制所选记录。直接粘贴需重新确认原输入目标仍有效。无法确认时将文字留在剪贴板，由用户在所需位置按 ⌘V。 |

原生弹窗先查询 `kAXFocusedUIElementAttribute`，再向可编辑元素索取 `kAXSelectedTextRangeAttribute` 和 `kAXBoundsForRangeParameterizedAttribute`。零长度范围可能对应插入点，竖线矩形的宽度可以为零；仍须有可信的行高与屏幕位置。多行选区整块的外接矩形不能直接充当插入点。遇到不支持、无返回值或无可靠活动端时采用指针位置。定位只需要范围与几何。[聚焦元素](https://developer.apple.com/documentation/applicationservices/kaxfocuseduielementattribute) · [选择范围](https://developer.apple.com/documentation/applicationservices/kaxselectedtextrangeattribute) · [范围矩形](https://developer.apple.com/documentation/applicationservices/kaxboundsforrangeparameterizedattribute) · [参数化属性不受支持](https://developer.apple.com/documentation/applicationservices/axerror/parameterizedattributeunsupported)

窗口计算先把来源坐标换算到 AppKit 全局屏幕坐标，保留每台显示器的原点，再按锚点选择对应 `NSScreen`，用其 `visibleFrame` 约束弹窗。在外接屏位于主屏左侧或上方、两屏缩放不同、有 Dock 和菜单栏时分别验收。D07-07 提供单独的定位授权入口：希望在其他应用中贴紧插入点时，可在系统设置中允许辅助功能，保留回车默认复制。直接粘贴另有独立开关。未授权时可在指针旁取用记录。[屏幕坐标范围](https://developer.apple.com/documentation/appkit/nsscreen/frame) · [可用区域](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe)

## 弹窗里的操作

- 搜索栏右端的调节滑杆打开「剪贴板选项」，可以新建片段、暂停或继续记录、进入剪贴板设置。所选行的省略号打开「所选记录的更多操作」，快捷键是 ⌃↩。
- 历史和片段各自保留搜索范围。选中行使用清晰的高亮，上下键选记录，输入文字立即筛选。长文本按空格展开；Esc 先收起预览或操作菜单，再按一次关闭弹窗。直接关闭保留原剪贴板内容。
- 中文输入法正在组词时，↑↓、空格、回车和 Esc 先交给候选框；确认候选只更新搜索。搜索词中可以输入空格。按 ↓ 将焦点移到结果后，空格打开所选记录，回车执行页尾所示动作。
- 平时回车复制并返回。直接粘贴仅适用于已经开启该选项、具有权限且能恢复原输入目标的情况。复制或粘贴历史项时合并自己的重复记录。
- 历史默认关闭，只记录符合条件的纯文本。暂停后仍可取用原有条目。片段由用户主动收藏并长期保存。设置可调整排除项、保留期限和回车动作。清空历史、删除单个片段分别确认，初始焦点放在「取消」。
- D07-11 的「翻译所选文本」「新建待办」「收藏为片段」都作用于当前选中行的完整文本。翻译沿用九行原文；待办用首行作标题，余下八行作备注，确认后创建。D07-12 展示返回时恢复原输入锚点、原查询和选中行。D07-13 展示刚保存到「常用」的同一条记录。历史到期或被清空后，收藏片段仍然可用。

在独立的 macOS 文本编辑窗口中，已把插入点与鼠标分开。测试宿主取得辅助功能权限后，手作计算的坐标与编辑器报告的实际插入点相符。原输入框收到选中的完整文字，关闭原窗口后再取用只执行复制。另一次使用未授权宿主验证了指针回退及 Esc 归还焦点。正式安装的手作需要自己的辅助功能授权。[插入点与粘贴实测](../../dist/verification/clipboard/ax-result.json) · [指针回退实测](../../dist/verification/clipboard/result.json)

下列九行是评审用的虚构记录，用于核对长文预览与跨工具取用。

```text
桌面端发布说明
这次更新改进了导出与恢复。
发布前请逐项核对。
核对安装包、签名与版本号。
保留上一次可用配置，确认恢复步骤。
归档本次联调记录，并附上验收结果。
签名通过后，准备内部测试包。
若发布中断，从已核验的包重新开始。
回到发布清单，补齐本次交付记录。
```
