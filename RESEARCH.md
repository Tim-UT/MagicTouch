# macOS 触控板底层验证

本机为 Apple Silicon Mac15,13，macOS 26.5.2（25F84）。IORegistry 报告内置触控板 `ForceSupported=Yes` 和 `ActuationSupported=Yes`。

## BetterTouchTool 与开源参考

- 常规应用目录、Spotlight 索引及运行进程中未找到 BetterTouchTool。取官方下载的 arm64 版 6.1211（构建 2026120205）在本机解包，未安装或启动。样本通过 `codesign --verify --deep --strict`，标识为 `com.hegenberg.BetterTouchTool`，Team ID 为 `DAFVSXZ82P`。[官方发布目录](https://folivora.ai/releases/)
- `otool -L` 显示样本链接 MultitouchSupport、AppKit、CoreGraphics、IOKit 和 CoreHaptics。`nm -um` 显示主程序导入 `MTDeviceCreateList`、`MTDeviceStart/Stop`、`MTRegister/UnregisterContactFrameCallback`、按钮回调、`MTDeviceSupportsForce`、系统 Force Response 和 Actuator 接口，以及 `CGEventTapCreate`、`CGEventPost`。`strings -a` 找到 `BTTForceForceClickPressure` 及其 2–5 指变体。arm64 反汇编还在一处分支显示，支持 Force 的设备注册了专门的接触帧回调。导入表和字符串不足以还原 BTT 单指手势的完整路径。`./scripts/inspect-btt.sh /path/to/BetterTouchTool.app` 可复查。
- EvenBetterTouchTool（`7ca209f`）动态加载 96 字节接触帧 ABI，并以全局鼠标事件配合实时接触数识别多指点击。其兼容说明保留了普通点击，并明确没有验证用尺寸或密度识别 Force Touch。[驱动源码](https://github.com/FiringBlanks/EvenBetterTouchTool/blob/7ca209f1c1281b10f77f90cc67a4447e714ad208/Sources/App/TrackpadDriver.swift) · [兼容说明](https://github.com/FiringBlanks/EvenBetterTouchTool/blob/7ca209f1c1281b10f77f90cc67a4447e714ad208/docs/COMPATIBILITY.md)
- manadj（`133cad4`）记录了通过私有框架捕获接触起止的 C 原型。其文档区分了本地视图触点、AppKit 全局监视范围和私有回调；其中 IPC 延迟是合成数据测量，文档自身仍列出真人帧交付待验证。[研究记录](https://github.com/murtaza64/manadj/blob/133cad407004583393e4b806bdfa9ce4121ae1ff/docs/research/trackpad-touch.md)

## 本机实际观测

这张表保留首轮探针的观察。后续使用 Hammerspoon 1 的事件转换方法，在全局 Session 事件流中确认了原生 C，见文末。

| 通路 | 观察 |
| --- | --- |
| `NSEvent` 本地监听 | 真实操作采到阶段 1 和释放时的阶段 0。探针也尝试了 `NSPressureBehaviorPrimaryDeepClick`，本次记录无阶段 2。 |
| `NSEvent` 全局监听 | 收到其他应用的鼠标点击，测试日志无全局压力事件。 |
| HID 和 Session `CGEventTap` | 两者建立成功，收到普通鼠标事件及类型 29。未收到压测中订阅的候选类型 33、34。鼠标压力在样本中按下为 1、抬起为 0。 |
| `MultitouchSupport` 接触帧 | 本机实际执行了 `dlopen`、`dlsym`、设备枚举、注册、启动、停止和注销路径，记录到 0、1、2 指及更多接触帧。 |
| `CGEvent` 输出 | 菜单栏进程通过 HID 事件流向独立探针进程发送快捷键。确认两次深按各产生一对 F18 down/up，保持深按期间无追加事件。 |

表中的公开 API 结果限于本机和所测视图。Apple 的 `NSEvent.pressure` 是相应阶段内的归一化值，`stage` 是 AppKit 的原生阶段。[Apple 压力文档](https://developer.apple.com/documentation/appkit/nsevent/pressure) · [Apple 阶段文档](https://developer.apple.com/documentation/appkit/nsevent/stage)

私有接触结构按 96 字节步长读取，偏移 20 是接触状态，偏移 48 是接触尺寸，偏移 52 是单指力读数。偏移 52 在 EvenBetterTouchTool 中未命名，类型与语义参考 OpenMultitouchSupport，再用本机实测核对。同一根手指从轻到重时，读数由约 130 升至 347，尺寸只从约 0.95 到 1.03。另有两个样本的尺寸同为 1.0625，读数分别为 324 和 254。工具用偏移 52 作为阈值输入，未做砝码标定，也未为私有帧推断系统 stage。[OpenMultitouchSupport ABI](https://github.com/Kyome22/OpenMultitouchSupport/blob/main/Framework/OpenMultitouchSupportXCF/OpenMTInternal.h) · [TrackWeight 的外部标定方法](https://github.com/KrishKrosh/TrackWeight#calibration-process)

初版参考值 260 取自上述一轮压力测量。关闭查词后的复测中，多次单指按压只达到 150–189。新版用 150 和约 60 ms 的持续条件识别较轻的深按，或在连续两帧至少达到 260 时快速触发。回放本机帧日志时，记录中约 16–41 ms 的普通点击峰值被过滤，持续加力片段触发一次。阈值仍可按设备和手感调整。自动校验覆盖了低于阈值、单帧尖峰、保持后的重复触发、短暂掉帧、防多指和抬手重置。短时 `top` 采样显示约 11 MB memory footprint，CPU 为 0.0–0.1%。生产路径靠接触回调唤醒，无轮询定时器。

用户在公开 API 验证时确认能感觉到原生第二段。后续经用户确认，把本机「查询与数据检测器」设为 Off，并通过系统设置核对「用力点按和触觉反馈」仍为 On。应用只读接触帧并投递键盘事件。


## A、B、C 校准

使用新版采样窗口的同一轮标记数据，轻触 A 共 113 条（峰值 0–70），轻按 B 共 73 条（峰值 77–167），重按 C 共 36 条（峰值 350–1090）。默认以原始力值 74 进入 B、240 进入 C；C 需要两个相邻达标帧，回到更低压力时再退出该阶段。用生产 C 检测函数逐条回放，模拟每条之前已经松手，A 和 B 共 186 条均未触发，36 条 C 均各触发一次。阈值来自这轮标记数据，回放成绩不是独立验证。实时阶段窗口与 AppKit 原生压力阶段使用不同定义。

首轮实时测试记录到 8 次进入 C、2 次触发。其余 6 次发生在同一接触内，手指多次松压回到 A。修正版连续两帧回到 A 即可重新准备，单帧下降或只回到 B 不重置。保持在 C 仍只触发一次，发生多指接触则需要全部抬手。原有 222 条标记样本回放结果保持一致。

触发条件随后按用户确认改为 B → C 边沿。C → B 即可再次准备，无需回到 A，也无需抬手。两帧确认 C 时保留上一个已确认阶段，因此直接跳过 B 的 C 不会计数。回放旧采样时，34 条 C 记录包含可辨认的 B → C，合计 35 次边沿。其中两条记录的首帧已高于 C 阈值，采样没有覆盖前序 B。轻触和轻按仍无触发。

## 原生压力阶段

Hammerspoon 1.1.1 的 `getTouchDetails()` 将 Quartz 的手势事件（外层类型 29）转成 `NSEvent`，由转换后的事件类型判断是否为 `NSEventTypePressure`，随后读取 `stage`、`pressure` 和 `stageTransition`。早期探针只用外层类型筛选压力，漏掉了这条通路。查阅时，Hammerspoon 2 的 `HSEventTapEvent` 文档未列出对应方法。[Hammerspoon 1.1.1 源码](https://github.com/Hammerspoon/hammerspoon/blob/1.1.1/extensions/eventtap/libeventtap_event.m) · [Hammerspoon 2 文档](https://www.hammerspoon.org/2/main/js/HSEventTapEvent.html)

本机通过相同的转换方法，在全局 Session 事件流中记录到 Finder 的 8 次 B → C → B。校准窗口中，有 8 次 C 的时间戳同时出现在校准窗口的 AppKit 日志和全局 Quartz 日志。ForceShortcut 的轮盘使用系统阶段进入和结束，接触帧用于判断手指数量和方向。旧算法只保留在触觉校准工具中。

阶段测试窗口优先从 Session 事件流读取压力。新版窗口的 10 次 C 均接到单指接触，事件到达用时为 0.3–5.1 毫秒。方向记录在系统回到 B 时产生，真人复测确认轮盘在按住 C 时已出现。
