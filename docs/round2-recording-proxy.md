# 录制与代理复测

版本 1.0.1，macOS 27.2.1（26B131）。本轮用临时用户目录、合成音画、合成订阅和回环节点测试。表中「签名包」表示从手作菜单操作了独立进程的窗口，「宿主」表示向生产代码提供受控输入或在 XCTest 中运行原生控件。每行标明了覆盖边界。

## 能复现的旧问题

| 输入和操作 | 1.0.0 | 1.0.1 |
|---|---|---|
| 先在 A 屏建立 512 × 288 的选区，再切到全屏模式更换为 B 屏，最后返回选区模式 | 仍使用 A 屏坐标，有录到 B 屏错误内容的风险 | 切换屏幕后要求重新框选，显示尺寸发生变化时也会在采集前检查区域。两个显示器编号和相同输入的回归均已运行。 |
| 建立两份中断草稿，一份仅含会话描述，一份已有媒体片段 | 两份都列入恢复清单，第一份永远存不出来 | 恢复清单只展示可能有内容的草稿。停止采集时只清理当前自己创建、且仅含会话描述的空目录。 |
| 已看到本地配置预览，在地址框输入无效地址，再按预览 | 原本尚可确认的配置消失 | 保留预览并指出地址错误。后台刷新会避开待确认的预览。 |
| 本机端口模式点连接，接着立即取消，350 ms 后再检查应用创建的临时目录 | 延后执行的启动仍写出会话目录，里面的配置可能包含订阅节点认证 | 尚未启动的旧任务先检查本次连接编号，在看护接手前取消或失败也会回收本次目录。回归也检查原端口可用、随后能重新连接。 |
| 已验证节点配置后，让测试看护在拉起核心以前退出 | 1.0.1 初版候选留下本次会话目录 | 看护退出时，手作也回收自己创建的目录。另已验证运行中的真实核心被终止后可再次连接。 |
| 明确选择的麦克风已断开 | 仅麦克风的采集代码会退回系统默认设备 | 显示重新选择输入设备的提示。用不存在的设备编号验证了拒绝分支。未采集真实麦克风。 |
| 排节点后遇到本地写入失败 | 视图会在发起保存时清掉待保存标记，重试按钮变灰 | 保存是否可用由编辑顺序与已落盘顺序决定。临时库模拟拒绝写入后，原清单字节一致，恢复可写后按原顺序重试成功。 |

前三项在从回退源码包解出的 1.0.0 中，用相同的回归输入测出三个失败。1.0.1 用同一输入复测通过。立即取消连接另在回退版本出现临时目录未清理的独立失败。[修前原始输出][baseline] · [取消竞态修前输出][race] · [看护提前退出修前输出][watcher] · [修后专项测试][suite]

## 签名包画面

从状态栏进入录屏与录音，恢复临时目录的合成录屏，打开系统保存面板，再点取消。草稿中的视频逐次保留。点「稍后处理」，切到「仅录音」并关闭两个音源，1.0.0 仍能点「开始录音」。1.0.1 立即提示缺少音源并禁用按钮。从状态栏再进入代理，空队列的上移、下移、加入和移出按当前选择启用，首次可直接去导入配置。截图只取本次手作进程的对应窗口。

浅色来自修完录制和代理后的 1.0.1 签名候选，可执行文件 SHA-256 为 `78745445c1f58397353e17df42359693e50afe9fe8b5a47dcf25584c8699c135`。设置排版收尾后，重新解包并核对严格签名，在签名候选可执行文件 `cd2419608464fef1d878520c5c35b60adc4dd29d7c208963cb4f8f77eaa4d6f1` 上以深色完整重复，核对了系统保存面板取消、稍后处理、音源全关、空队列、系统文件选择、节点预览取消和空日志。[浅色操作][light-actions] · [候选深色操作][after-actions] · [候选深色画面][dark-gallery]

最终安装 ZIP 的 SHA-256 为 `397daf11c36ed6e3bb538e103ebdb9b50d49e0adf3de05b9d55c71090d598183`，其可执行文件为 `9ab4159946562f2ac83e0a92f0024e52bb5d46324286994dea74386ac9e91e6e`。在该包上按当前外观重跑。通过 Launch Services 再次打开手作菜单，实际完成恢复草稿、无音源、空队列、预览取消和空日志，另开新会话验证有连接事件的日志页及正常断开。[录制与空态操作][final-actions] · [实时连接操作][live-proxy] · [有内容的日志页][live-log]

| 操作 | 1.0.0 | 1.0.1 |
|---|---|---|
| 关闭两路音源 | [原按钮][audio-before] | [禁用与提示][audio-after] |
| 初次打开空队列 | [原空列表][queue-before] | [导入入口和按钮状态][queue-after] |
| 重开未保存的录屏 | [恢复草稿][draft-before] | [恢复草稿][draft-after] |

## 录制性能

同一台机器各录约 5 秒 512 × 288 的 30 Hz 合成图案，关闭两路声音并在片尾关掉源窗口。1.0.0 留档为每秒 26.67 个编码样本，本轮 1.0.1 为每秒 24.78 个，少 1.89 个。两次均能解码末帧，损坏片段数均为零。每版各一次，运行时桌面负载不同，这组读数不能确定稳定帧率变化。另做了 12 秒实时合成双音源解码，3 个标记的音画偏差均约 1.67 ms。[旧包短录](../dist/verification/recording/window-result.json) · [本轮短录][window] · [本轮音画同步][sync]

另用 60 秒覆盖连续分片。生产写入器送入 1,800 帧和两路声音，产生 15 个媒体片段，全部可读。2、30、58 秒处均独立解码并对齐，两路声音相对画面的偏差最大约 1.67 ms。[分片数据][longcap] · [三次同步测量][longsync] · [完整解码][longplay]

以同一台机器、30 Hz 合成图案和真实单窗口采集连续录制 30 分钟。两版源码中的图案和逐帧统计工具相同。系统声音与麦克风都关闭，由已获录屏权限的 XCTest 宿主运行生产采集代码。1.0.1 的 `testThirtyMinuteWindowAndInterruption` 共耗时 1844.258 秒，包含收尾、导出及逐帧读回。[完整测试日志][soak-test]

| 同一统计口径 | 1.0.0 | 1.0.1 |
|---|---:|---:|
| 持续采集至主动关闭源窗口 | 1800.012 秒 | 1800.004 秒 |
| AVFoundation 成片时长 | 1800.892 秒 | 1800.630 秒 |
| 压缩视频样本数 | 51,258 | 50,567 |
| 压缩样本数 ÷ 成片时长 | 28.463 个/秒 | 28.083 个/秒 |
| 成片字节数 | 80,025,829 | 78,060,552 |
| 采样末次记录的临时片段 | 151 个 | 150 个 |
| 损坏而跳过的片段 | 0 | 0 |

新版平均每秒少 0.380 个压缩样本，约 1.33%。每版各完成一次 30 分钟采集。新版收到源窗口关闭的系统中断，生成 512 × 288 的 H.264 视频，零音轨。完整文件可播放且末帧可解码。每约 30 秒采样一次，共记录 60 次，末次临时媒体合计 79,270,660 字节。[旧版结果](../dist/verification/recording/soak-result.json) · [本轮结果][soak] · [本轮采样][soak-progress]

AVAssetReader 全片输出 50,515 个可呈现画面，平均 28.054 帧/秒。ffprobe 独立读回 50,567 帧，两种解码路径相差 52 帧。可呈现帧的时间间隔中位数 35.00 ms，P95 为 41.67 ms，最大为 251.67 ms。逐帧识别移动图案，7.20% 的 30 Hz 图案时间格未出现，这个比例覆盖图案绘制、系统采集与编码全过程。本轮收录量化结果，完整成片在临时目录解码后清理。[双解码器与逐帧统计][soak-cadence]

## D09 录屏与录音

| 状态 | 触发步骤 | 所测版本、结果与证据 |
|---|---|---|
| D09-01 开始录制的工具条 | 打开录屏与录音，进入仅录音，切换音源 | 1.0.0、1.0.1 签名包实操通过，从菜单检查了准备区、模式切换、两路音源的关闭值和主操作。1.0.1 无音源时主操作禁用。正式包有音源或录屏权限时的开始流程未测。[原画面][audio-before] · [修后][audio-after] |
| D09-02 录制计时 | 向生产写入器实时送入 12 秒画面和双音轨，解码三个时间点 | 1.0.1 宿主用真实窗口采集验证计时、暂停及继续。[控制器记录][disk] 另在合成音画的 2、6、10 秒处两路变调相对画面均约 +1.67 ms。[成片][sync] |
| D09-03 暂停与继续 | 同一草稿先写 0.8 秒、暂停 4.7 秒，再写 0.8 秒 | 1.0.1 宿主通过。另在真实窗口采集期间暂停，计时保持 0.725 秒，继续后仍能导出。[控制器记录][disk] 合成双音源成片 1.6 秒，前段蓝色、后段红色，暂停未进入时间线。[解码记录][video] |
| D09-04 录制完成和保存 | 以 H.264 画面及两路合成音频生成 MP4，再检查画面和声音 | 1.0.1 宿主通过。能读回画面及混音。另用真实单窗口连续采集 1800.004 秒，关闭源窗口后导出 1800.630 秒静音 MP4，完整读取并解码末帧。[播放样片][mp4] · [30 分钟成片量化][soak] |
| D09-05 仅录音输入电平 | 向仅录音采集器指定已断开的麦克风编号 | 1.0.1 宿主验证已断开设备会要求重选。实体麦克风采音、实时电平变化和输入电平表的可见反馈未测。[专项测试][suite] |
| D09-06 麦克风权限缺失 | 在仅测宿主中设置拒权并展示准备窗口 | 1.0.1 宿主通过，亮、暗两种外观均读到恢复操作。正式包麦克风授权由使用者决定。[布局][layout] |
| D09-07 磁盘空间不足 | 录制前或进行中磁盘剩余空间降到 64 MiB 以下 | 1.0.1 宿主注入 67,108,863 字节时拒绝开始，恢复清单没有空草稿。刚好 64 MiB 时可启动。对单个合成窗口实录中再次降至阈值以下，自动收尾留下草稿，导出 6.17 秒 MP4 并解码首帧。[容量和草稿][disk] · [成片][lowmovie] |
| D09-08 异常中断和不可写路径 | 终止正在写入的合成媒体进程。另将音频存到不存在的父目录，再换有效位置 | 1.0.1 宿主关闭正在采集的合成窗口后收到了系统中断，短片与完整 30 分钟复测都可导出并解码末帧。[短片中断][window] · [30 分钟后关闭窗口][soak] 另在写入进程中 15.8 秒输入救回 14.2 秒文件，能解码后段。保存失败后原草稿可重试。[中断结果][interrupt] · [音频导出][audio] |
| D09-09 选择录制保存位置 | 打开恢复草稿，点选择保存位置，在系统面板点取消 | 1.0.0 和 1.0.1 签名包实操通过。关闭文件面板回到原草稿，媒体文件仍在，然后可以稍后处理并回到准备界面。深色候选和最终包都对合成 MOV 检查三次，取消前、取消后和稍后处理后的 SHA-256 完全一致。[旧包操作][before-actions] · [候选操作][after-actions] · [最终包操作与三次哈希][final-actions] |
| D09-10 正在收尾 | 停止写入后等待片段关闭，再封装和打开文件 | 1.0.1 宿主通过。媒体写入器在尾部损坏时跳过该段，保住前两段。收尾时画面上的进度或按钮状态未实测。[解码记录][video] |
| D09-11 录音中 | 实时输入两路合成音源，解码不同音调的切换点 | 1.0.1 宿主通过。真实声卡与麦克风的独立时钟未测。[同步结果][sync] |
| D09-12 屏幕权限缺失 | 在原生准备窗口注入屏幕拒权，检查替代入口 | 1.0.1 宿主亮暗均读到「改为仅麦克风录音」。正式包实际弹系统授权框未测。[布局][layout] |
| D09-13 录音已保存 | 仅麦克风模式写入 700 Hz 合成声，导出 M4A 后回读采样 | 1.0.1 宿主通过。0.6 秒音频没有视频轨，可检出 700 Hz。[播放音频][m4a] |

## D10 代理与网络状态

D10-16 至 D10-18 跑了两套。第一套由宿主推动探测、选路并调用真实核心。第二套启动生产控制器、手作看护和本机 Mihomo，只改变两个回环节点的可用状态，让生产控制器按原本的 10 秒节奏自行选择。宿主注入本机 HTTP 健康端点，因此无需安装测试 CA。数据从实际混合端口收发。两套都使用本机端口模式。先用签名候选 cd241960 的看护实测，后用交付包 9ab41599 的看护完整重跑。两次运行均未接管系统网卡。[主动探测][suite] · [候选定时记录][timer-old] · [交付包定时记录][timer]

| 状态 | 触发步骤 | 所测版本、结果与证据 |
|---|---|---|
| D10-01 未连接 | 临时资料启动，打开网络代理，查看连接与队列 | 1.0.0 和 1.0.1 签名包都从状态栏打开窗口后进入队列，验证空清单。新版上移禁用，点导入入口后能进订阅页。[原画面][queue-before] · [修后][queue-after] |
| D10-02 已连接 | 在仅本地端口模式启动核心，用真实 mixed-port 请求本机源站 | 1.0.1 最终签名包从菜单进入代理，点连接后从控制的回环源站读回指定响应，已核对看护和核心归属。[签名包实操][live-proxy] · [专项测试][suite] |
| D10-03 节点与模式 | 保存队列，分别使用规则、全局、直连测试受控目标 | 1.0.1 宿主与真实核心通过。[专项测试][suite] |
| D10-04 核心不可用 | 把临时脚本传给核心验证器 | 1.0.1 宿主通过，脚本被拒绝。[专项测试][suite] |
| D10-05 主动断开 | 启动临时核心，断开，检查会话目录及原端口 | 1.0.1 最终签名包从日志返回连接页，点断开后验证看护和核心已退出、会话已回收、原端口拒绝连接。打开和断开前后系统代理快照一致。宿主另证该端口可重新绑定。[签名包实操][live-proxy] · [专项测试][suite] |
| D10-06 正在连接 | 点击连接，在验证尚未结束时点取消，再次连接 | 1.0.1 宿主在同一轮主线程调用连接、立即取消，350 ms 后检查临时目录为空及端口已释放，再连接成功。[修前][race] · [修后][suite] |
| D10-07 端口已占用 | 已启动回环监听，再尝试绑定同一端口，断开后再绑定 | 1.0.1 宿主确认占用期间失败、关闭后成功。[专项测试][suite] |
| D10-08 异常退出与恢复 | 核对看护和核心的父子关系、准确可执行路径及唯一会话目录，再终止这个正在运行的测试核心 | 1.0.1 宿主通过。控制器收到退出事件，释放端口，回收目录，再次连接成功。私有系统快照另有落盘恢复测试。[真实核心中断][core] · [专项测试][suite] |
| D10-09 配置文件校验 | 从本地临时 YAML 或节点链接导入，加入坏内容后再次解析 | 1.0.1 宿主通过。错误指出对应节点。测试同时调用已安装的 Mihomo 校验生成配置。[专项测试][suite] |
| D10-10 连接日志 | 从菜单进代理，分别在未连接和本机直连工作时进入日志页，再返回连接页并断开 | 1.0.0 和 1.0.1 均实测空日志。1.0.1 最终签名包从活动日志页读到带时间的「正在验证核心与端口」和「本机端口已连接」，复制按钮启用。返回连接页后成功断开，未点击复制。[空日志][final-actions] · [原生操作][live-proxy] · [窗口画面][live-log] |
| D10-11 从休眠唤醒 | 让本机模式保持连接，由测试进程向 NSWorkspace 通知中心投递系统唤醒通知 | 1.0.1 在测试进程内投递系统唤醒通知，看护仍工作并产生日志。整机睡眠和网络重连未测。[专项测试][suite] |
| D10-12 系统代理被其他软件更改 | 在私有偏好文件中修改已记录的端口，再尝试恢复 | 1.0.1 宿主通过。保留第三方值。实际活动网卡的系统写入与管理员授权未执行。[专项测试][suite] |
| D10-13 导入自己的订阅 | 读取本地合成三节点配置，预览、取消、重新预览并确认 | 1.0.1 签名候选和最终包均在系统文件面板选中合成订阅，显示两个指定节点，取消后未创建订阅库。[最终包操作][final-actions] · [两节点预览][preview]。独立原生宿主确认三节点导入，前后检查临时库。另在存储失败时保留预览，修复后可重试。[确认记录][confirmed] · [专项测试][suite] |
| D10-14 订阅同步与节点清单 | 将三个节点倒排序，再从受控文件刷新，删除一项并新增一项 | 1.0.1 独立原生宿主在最小窗口以鼠标点第二行，再点上移、保存，临时库重读顺序一致。[操作记录][sorted] · [上移后画面][sorted-screen]。控制器宿主另验证同步后保留现有节点的顺序，新节点仅进入清单。[专项测试][suite] |
| D10-15 同步失败保留旧版 | 成功刷新后再次读入坏订阅 | 1.0.1 宿主检验已保存清单字节不变，仍可读取旧节点。HTTPS 服务商在线刷新未使用真实账户。[专项测试][suite] |
| D10-16 首选失效，备用接替 | 真实核心经队首 A 访问回环源站，使 A 不可用再访问 | 1.0.1 真实定时宿主通过。0.51 秒新连接经 A，关闭 A 后在 10.40 秒观察到新连接经 B。[真实定时与可用性][timer] · [主动探测][suite] |
| D10-17 队列全部不可用 | 两节点都故障，通过同一混合端口发起代理请求和规则直连请求 | 1.0.1 真实定时宿主在 20.77 秒观察到队列全失效并验证拒绝新的代理请求。规则允许直连的路径由主动探测专项另行验证。[真实定时][timer] · [规则直连][suite] |
| D10-18 首选节点恢复 | 保持 B 的已有隧道，恢复 A 并连续探测两次 | 1.0.1 真实定时宿主通过。40.99 秒新连接回到 A，整个等待过程中通过原 B 连接持续读回 B 的身份。另以主动探测核实第一次恢复尚不足以切回。[真实定时与连接结果][timer] · [逐轮探测][suite] |

[soak]: ../dist/verification/1.0.1/recording-proxy/soak-30m/soak-result.json
[soak-progress]: ../dist/verification/1.0.1/recording-proxy/soak-30m/soak-progress.json
[soak-cadence]: ../dist/verification/1.0.1/recording-proxy/soak-30m/soak-cadence.json
[soak-test]: ../dist/verification/1.0.1/recording-proxy/soak-30m/xctest.log
[baseline]: ../dist/verification/1.0.1/recording-proxy/baseline-tests.log
[suite]: ../dist/verification/1.0.1/recording-proxy/fixed-tests.log
[layout]: ../dist/verification/1.0.1/recording-proxy/layout
[video]: ../dist/verification/1.0.1/recording-proxy/media/synthetic.mp4.json
[audio]: ../dist/verification/1.0.1/recording-proxy/media/synthetic.m4a.json
[mp4]: ../dist/verification/1.0.1/recording-proxy/media/synthetic.mp4
[m4a]: ../dist/verification/1.0.1/recording-proxy/media/synthetic.m4a
[interrupt]: ../dist/verification/1.0.1/recording-proxy/media/process-interruption.json
[sync]: ../dist/verification/1.0.1/recording-proxy/avsync/sync-markers.json

[race]: ../dist/verification/1.0.1/recording-proxy/baseline-cancel.log

[timer-old]: ../dist/verification/1.0.1/recording-proxy/realtime-controller.log
[timer]: ../dist/verification/1.0.1/recording-proxy/交付包/realtime-controller.log
[core]: ../dist/verification/1.0.1/recording-proxy/core-exit.log
[watcher]: ../dist/verification/1.0.1/recording-proxy/watcher-before.log

[disk]: ../dist/verification/1.0.1/recording-proxy/media/low-space.json
[lowmovie]: ../dist/verification/1.0.1/recording-proxy/media/low-space.mp4
[window]: ../dist/verification/1.0.1/recording-proxy/media/window-result.json

[audio-before]: ../dist/verification/1.0.1/recording-proxy/1.0.0/empty-audio.png
[audio-after]: ../dist/verification/1.0.1/recording-proxy/1.0.1/empty-audio.png
[queue-before]: ../dist/verification/1.0.1/recording-proxy/1.0.0/empty-queue.png
[queue-after]: ../dist/verification/1.0.1/recording-proxy/1.0.1/empty-queue.png
[draft-before]: ../dist/verification/1.0.1/recording-proxy/1.0.0/recovered.png
[draft-after]: ../dist/verification/1.0.1/recording-proxy/1.0.1/recovered.png
[light-actions]: ../dist/verification/1.0.1/recording-proxy/1.0.1/actions.json
[after-actions]: ../dist/verification/1.0.1/recording-proxy/1.0.1-dark/actions.json
[dark-gallery]: ../dist/verification/1.0.1/recording-proxy/1.0.1-dark
[preview]: ../dist/verification/1.0.1/recording-proxy/交付包/subscription-preview.png
[final-actions]: ../dist/verification/1.0.1/recording-proxy/交付包/actions.json
[live-proxy]: ../dist/verification/1.0.1/recording-proxy/交付包/menu-proxy.json
[live-log]: ../dist/verification/1.0.1/recording-proxy/交付包/connected-log.png
[confirmed]: ../dist/verification/1.0.1/recording-proxy/subscription-host/subscription-confirmed.json
[sorted]: ../dist/verification/1.0.1/recording-proxy/subscription-host/subscription-actions.json
[sorted-screen]: ../dist/verification/1.0.1/recording-proxy/subscription-host/subscription-reordered.png
[before-actions]: ../dist/verification/1.0.1/recording-proxy/1.0.0/actions.json

## 复测入口

从源码根目录运行。常规测试会用合成媒体和临时库。回环代理集成需提供本机已安装的兼容核心。下面的录制短测只捕获测试进程生成的图案，关闭系统声和麦克风，需要 XCTest 宿主原有的屏幕录制权限。

```sh
export SHOUBIAN_TEST_MIHOMO='/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo'
export SHOUBIAN_TEST_APP="$PWD/dist/手作.app/Contents/MacOS/Shoubian"
export SHOUBIAN_TEST_REALTIME_RELAY=1
swift test --filter 'ProxyLaunchTests|ProxyCoreIntegrationTests|ProxySubscriptionTests|RecordingRecoveryRoundTwoTests|RecordingTests'
export SHOUBIAN_RECORDING_HOST_SMOKE=1
export SHOUBIAN_RECORDING_EVIDENCE_DIR="$(mktemp -d)"
swift test --filter 'testShortWindowAndInterruption|testRecoveryAfterWriterProcessTerminates'
SHOUBIAN_RECORDING_HOST_SOAK=1 swift test --filter testThirtyMinuteWindowAndInterruption
```

签名包跨进程检查使用 `SignedMenuHostTests.testSignedRecordingRecoveryAndEmptyQueue`，环境变量 `SHOUBIAN_RP_APP` 指向从安装 ZIP 解出的应用，`SHOUBIAN_RP_EVIDENCE` 指向临时证据目录，`SHOUBIAN_RP_SEED_MOV` 指向仅含合成视频轨的 MOV。可用下列命令从交付样片提取该轨道。测试为每次启动创建新的资料目录。

```sh
work="$(mktemp -d)"
ditto -x -k dist/手作-macOS.zip "$work"
ffmpeg -v error -i dist/verification/1.0.1/recording-proxy/media/synthetic.mp4 -map 0:v:0 -c copy "$work/seed.mov"
SHOUBIAN_RP_APP="$work/手作.app" SHOUBIAN_RP_EVIDENCE="$work/results" SHOUBIAN_RP_SEED_MOV="$work/seed.mov" swift test --filter testSignedRecordingRecoveryAndEmptyQueue
```

[longcap]: ../dist/verification/1.0.1/recording-proxy/avsync-60s/capture.json
[longsync]: ../dist/verification/1.0.1/recording-proxy/avsync-60s/sync-markers.json
[longplay]: ../dist/verification/1.0.1/recording-proxy/avsync-60s/playback.json
