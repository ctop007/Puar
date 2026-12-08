# 手作的待办与笔记

在待办里可以走完一次工作循环：安排时间、打开参考材料、勾选完成。笔记有独立的标题和正文，同一篇可以供多件待办使用。

## 调研与取舍

| 参考 | 观察到的做法 | 手作里的决定 |
| --- | --- | --- |
| Things | Today 和 Upcoming 按开始做事的日期组织任务，日期选择器提供快捷安排和清除操作。 | 用“计划时间”组织时间轴。一天内按时刻排序，未安排的待办单列。点详情里的日期就能改期。 |
| Todoist | 标签可以跨项目汇合同类任务，既可以创建，也可以复用已有标签。 | 待办和笔记共用标签词汇。在编辑器里输入或点选标签，在详情点标签即可筛选。 |
| Bear | ⌘F 搜索标题和正文，标签也能作为检索条件。 | 支持多词组合和 `#标签`。命中正文时，笔记列表显示关键词附近的原文。常用笔记可以右键置顶。 |
| Joplin | Markdown 用于和其他工具交换笔记，完整归档还保留标签、附件和元数据。源码将图片作为独立资源管理。 | 正文保留 Markdown。列表只读文字和元数据，打开笔记时才读取图片。JSON 全库备份同时保留完成历史、标签、计划时间和关联。 |
| QOwnNotes | 笔记是普通 Markdown 文件。移动笔记时，源码会收集引用的媒体文件，并复制到目标的媒体目录。 | 单篇导出生成标准 .md 和同目录的 shoubian-media 文件夹，正文使用相对路径。同一张图可以被重复导出而无需重复写入。 |

产品交互来源见 [Things 日期安排](https://culturedcode.com/things/support/articles/2803579/)、[Todoist 标签](https://www.todoist.com/help/articles/introduction-to-labels-dSo2eE) 和 [Bear 搜索](https://bear.app/faq/how-to-search-notes-in-bear/)。

开源实现来源见 [Joplin 导入导出](https://joplinapp.org/help/apps/import_export/)、[Joplin 的 Resource 模型](https://github.com/laurent22/joplin/blob/dev/packages/lib/models/Resource.ts)、[QOwnNotes 产品说明](https://www.qownnotes.org/getting-started/overview.html) 和 [QOwnNotes 笔记与媒体复制实现](https://github.com/pbek/QOwnNotes/blob/develop/src/entities/note.cpp)。

## 资料如何保存

- **关联。** 待办保存笔记的固定编号。笔记改名后依然可以展开。笔记详情会反查引用它的待办。删除笔记时，资料库在同一个事务里移除引用。
- **图文。** 编辑器可以在光标位置插图，阅读时按正文顺序排版。导入本地 Markdown 会复制文档所在目录及子目录内引用的图片。网址图片保留网址，可以在阅读时点加载。
- **迁移。** 旧记录从原数据库读取，原有待办进入“未安排”。旧 JSON 也能导入。同时打开两个编辑器时，旧草稿保存前仍会检查记录版本，冲突时可以保存副本。
- **交换与恢复。** 移动单篇导出的 .md 时，把旁边的 shoubian-media 一起带走。工具栏可以一次导入多篇 Markdown。换电脑恢复整套工作资料时使用 JSON，重名冲突可预览并选择保留、合并或复制。

## 核验

已用隔离的 SQLite 资料库跑通日期分组、标签组合搜索、旧记录解码、图文导出再导入，以及重名笔记复制或合并后的任务关联。窗口测试在实际渲染出的文字位置点击，展开关联笔记、进入图文正文，再从反向链接回到原任务。最小窗口另有长标题及明暗外观检查。
