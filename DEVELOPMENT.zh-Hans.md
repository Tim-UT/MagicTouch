# MagicTouch 开发手册

适用源码版本为 **0.10.14，构建 24**。本文面向需要构建、调试和扩展 MagicTouch 的开发者。日常配置见 [中文 README](README.zh-Hans.md)，触控板接口的逆向调查和早期实验见 [研究记录](RESEARCH.md)。

## 1. 开发环境与首次运行

项目使用 Objective-C、C、Swift 和 macOS 系统框架，通过 Bash 脚本构建。新版轮盘使用 SwiftUI Liquid Glass，需要 macOS 26 和 macOS 26 SDK。主程序是原生 AppKit 菜单栏应用，另有一个独立的触觉校准进程。仓库没有 Xcode 工程、SwiftPM 包或第三方运行时依赖。已有实机基线是 Apple Silicon Mac15,13 与 macOS 26.5.2（25F84）。本次文档核对使用 macOS 26.2 SDK。系统版本和 SDK 版本可以不同。

在仓库根目录执行：

```sh
xcode-select -p
xcrun --show-sdk-version
plutil -lint Sources/Info.plist Resources/*/*.strings
./scripts/build.sh
codesign --verify --strict --deep Release/MagicTouch.app
open Release/MagicTouch.app --args --panel
```

如缺少开发工具，使用 `xcode-select --install` 安装命令行工具。测试分层图标时，使用带 `actool` 的完整 Xcode 工具链。验证手势需要支持 Force Touch 的实体触控板。请先在 macOS 触控板设置里确认用力点按已启用。

### 构建产物与运行方式

| 项目 | 位置或用法 |
| --- | --- |
| 默认应用包 | `Release/MagicTouch.app` |
| 中间目标文件 | `.build/contacts.o` |
| 主可执行文件 | `Contents/MacOS/MagicTouch` |
| 触觉校准工具 | `Contents/Helpers/haptic-calibration` |
| 更换输出目录 | `MAGIC_TOUCH_BUILD_DIR="$PWD/.build/dev" ./scripts/build.sh` |
| 选择签名身份 | 用 `MAGIC_TOUCH_SIGN_IDENTITY` 指定本机可用的代码签名身份。默认值 `-` 表示 ad hoc 签名 |
| 打开控制面板 | `open Release/MagicTouch.app --args --panel` |
| 直接进入阶段测试 | `open Release/MagicTouch.app --args --stage-test` |
| 事件跟踪 | 在新进程启动时加 `--trace-stages`，详见调试章节 |

脚本重新编译接触帧模块、校准工具和主程序，拷贝资源，然后先签名校准工具，最后签名并校验整个应用包。默认目录和自定义目录共享同一个 `contacts.o`，同一工作树中的构建请串行执行。新增实现文件时，更新脚本中的编译源文件列表。

更换构建前从菜单栏退出正在运行的 MagicTouch。两个位置的应用包有相同的 bundle ID，运行多个实例会让事件拦截和权限状态难以判读。对某个已经运行的实例调用 `open` 可能只会激活旧进程，启动参数需要传给新进程。

## 2. 源码导航与职责

| 文件 | 职责 |
| --- | --- |
| [MagicTouch.m](Sources/MagicTouch.m) | 应用入口、生命周期、权限状态、接触与压力的合并、轮盘与原生菜单、动作提交、阶段测试 |
| [TrackpadContacts.c](Sources/TrackpadContacts.c) · [头文件](Sources/TrackpadContacts.h) | 动态加载 MultitouchSupport，枚举设备并回调接触帧 |
| [DragFilter.m](Sources/DragFilter.m) | Quartz Session 事件拦截、压力解包、鼠标移动转发、Esc 拦截和原生右键菜单事件 |
| [Gestures.h](Sources/Gestures.h) | 手势枚举、确认时机、纯 C 提交状态机、按坐标判定方向 |
| [GestureWheel.m](Sources/GestureWheel.m) · [GlassAnnulus.swift](Sources/GlassAnnulus.swift) | 非激活轮盘窗口、Liquid Glass 圆环、屏幕边缘约束和选区判定 |
| [Scenes.m](Sources/Scenes.m) | 场景标识、绑定合并、前台程序和选区上下文、Finder 文件快照、窗口摆放 |
| [ControlPanel.m](Sources/ControlPanel.m) | 绑定编辑、按键录制、场景和外观偏好、权限入口 |
| [ActionLibrary.m](Sources/ActionLibrary.m) | 静态动作与快捷键目录、搜索、运行中应用菜单和 Finder 菜单的发现 |
| [Actions.m](Sources/Actions.m) | 动作标题、快捷键队列、动作分发、翻译和 AirDrop |
| [SystemActions.m](Sources/SystemActions.m) | 系统预设、鼠标与媒体事件、资源打开、Apple 快捷指令 |
| [MenuActions.m](Sources/MenuActions.m) | Accessibility 菜单遍历、Finder 菜单路径匹配与执行、应用菜单快捷键、听写 |
| [PressureMap.m](Sources/PressureMap.m) · [PressureRecording.m](Sources/PressureRecording.m) | 实时压力点云、多视角预览、显示设置和原始记录导出 |
| [HapticCalibration.m](Sources/HapticCalibration.m) · [PressGate.h](Sources/PressGate.h) | 触觉采样、标记 CSV、用于研究比较的历史估算算法 |
| [Localization.m](Sources/Localization.m) · [Resources](Resources) | 语言选择、保存标题的兼容、内置快捷键、图标和本地化字符串 |
| [Info.plist](Sources/Info.plist) · [build.sh](scripts/build.sh) · [CI 配置](.github/workflows/build.yml) | bundle ID 和版本、运行权限用途说明、编译、签名与自动检查 |

## 3. 输入事件和线程模型

生产路径有三个输入来源：

1. **MultitouchSupport 接触帧**提供接触数、设备时间、归一化触点坐标和原始力值。驱动模块用 `dlopen` 加载系统私有框架，并用 `dlsym` 获取设备枚举、回调注册与注销、设备启动与停止接口。回调在锁下验证设备身份后交给上层。
2. **Quartz 压力事件**通过 Session event tap 进入 `DragFilter`。外层事件类型是 `NSEventTypeGesture`，转成 `NSEvent` 后再检查其类型是否为 `NSEventTypePressure`。生产手势以 `event.stage` 为准。归一化压力和阶段过渡值供阶段测试展示。
3. **Quartz 指针和键盘事件**提供轮盘开着时的光标位置、实体鼠标按钮释放和 Esc 取消。普通点击、滚动和未被轮盘接管的拖动继续经过应用原有的事件路径。

`receiveFrame` 在私有框架回调线程上更新由 `os_unfair_lock` 保护的最新接触帧。默认仅把接触数变化送到主队列，阶段测试和待确认手势期间会继续送帧。压力图打开时以 30 Hz 读取最近的采样，进入记录模式后另存触控板回调收到的原始帧。队列任务携带监听代数 `_generation`，防止暂停、重新读取设置或切换测试模式后处理旧事件。Event tap 的 run-loop source 安装在主 run loop 的 common modes 上。窗口、手势状态和动作提交在主线程协调。Finder 菜单查询和动作路径解析使用 `MenuWork()` 串行队列，结果回到主队列。

### 硬件接口边界

- 当前 C 模块只在多点触控框架枚举到 **恰好一个设备** 时启动。压力事件与接触帧之间没有已验证的跨设备身份映射。接入更多触控设备后应重新核对实际枚举。
- 接触结构大小为 96 字节，状态偏移为 20，归一化坐标起始偏移为 32，力值偏移为 52。编译期断言检查本地 C 结构布局。新系统上的真实 ABI 需要用设备重新验证。
- 接触帧接受 0–16 个条目。状态 3 和 4 计为接触。无效指针、超出范围的帧和未知状态会得到 `fingers = -1`，上层按无效接触处理。
- 接触帧的原始力值和 `PressGate` 阈值用于校准。生产路径的 C 来源是系统压力阶段。早期研究记录里写到的阈值和触点方向属于对应时期的实现。

## 4. 手势状态机

### 阶段定义和开启动作

| 显示阶段 | 条件 |
| --- | --- |
| 空闲 | 接触数为 0 |
| A | 单指接触，当前系统压力阶段为 0 |
| B | 单指接触，当前系统压力阶段为 1 |
| C | 单指接触，当前系统压力阶段为 2 |
| 无效或多指 | 接触数无效、多于一指，或单指尚在等待抬手复位 |

`nativeStageChanged:` 只在系统 **1 → 2** 边沿上尝试开启手势。此时需要恰好一指、当前允许接管、未等待抬手，而且没有已经待确认的手势。生产轮盘还需要成功接管事件；阶段测试可用局部回退路径。开始时 `gesture_step` 保存接触时间并将 `pending` 设为真。保持 C 不会重复开启。

### 三种确认时机

| 设置 | 按压从 C 回落时 | 抬手时 |
| --- | --- | --- |
| 回到 B | 到 B 或继续回落至 A 时确认 | 若尚未确认，允许以抬手结束 |
| 回到 A | 回到 B 时仍可选方向，回到 A 时确认 | 若尚未确认，允许以抬手结束 |
| 手指离开 | C、B、A 都保持轮盘并允许重新选方向 | 当前接触的零指帧提交最后高亮的方向 |

`gesture_step` 负责判断是否提交，动作方向由轮盘选区提供。无效帧和多指会清除待确认状态。进入 C 后，如果选择「手指离开」，实现会用当前手势开始时间排除属于上一次接触的零指帧。非抬手确认时，如果零指帧先于压力阶段回落到达，代码会等待压力路径更新。左键释放也会把原生阶段归零。

Esc 只有在轮盘待确认时才会取消该轮盘，输入配对的 key down、重复事件和 key up 会在适用时被消费。取消会清除待确认动作和上下文，并在手指仍贴着触控板时要求先抬手再开启下一次手势。原生右键菜单使用其独立的退出路径。

### 轮盘与指针坐标

- 轮盘是320 × 320 点的无边框、非激活 AppKit 面板，忽略鼠标输入。轮盘可以成为 key window 以显示激活态的玻璃材质，同时保留前台应用。面板以开启时的指针为首选中心，并约束在光标所在屏幕的 `visibleFrame` 内。
- 进入 C 之前的 B 拖动交给前台应用。轮盘接管后，`DragFilter` 把后续左键拖动转换为普通鼠标移动，并将该事件的绝对位置交给轮盘。这个路径保证 C 和 B 阶段也能更新高亮。手指回到 A 时，普通鼠标移动同样更新位置。
- Quartz 事件使用顶端为参考的屏幕坐标，AppKit 使用底端为参考的坐标。轮盘开启时记住主屏幕的顶部坐标，移动事件以 `(x, screenTop - y)` 换算。
- 以轮盘实际中心为基准，圆形中心区先于方向判定。区外用绝对位移较大的轴选择上下左右。屏幕边缘会内缩轮盘，距离开启位置 2 点内仍视作原地按压。中心半径由已存的 `dragDistance` 转成屏幕点，为 `70.4 + (sqrt(distance / 0.08) - 1) * 32`，默认 70.4 点。外圈半径为 154 点，超出外圈时不高亮选区。
- 高亮和提交共用最后的屏幕光标选区。轮盘没有独立的触点蓝点。无活动拦截的局部阶段测试使用 `NSEvent.mouseLocation`。
- Option 会重新解析同一场景的备用轮盘。切换时不重设开启位置，最后按确认时采用的绑定执行。

### 3D Touch 模式

开启后，符合条件的单指左键 down 暂存于 `DragFilter`。普通拖动或释放会转发暂存的 down。若及时捕获 C，暂存的 down 被转换成原生右键菜单入口，后续移动被转换成右键拖动。确认时若光标有移动且前台 PID 仍与开始时一致，就提交右键释放。取消时会先退出菜单追踪再释放合成按钮。该流程要求能够发送事件；若原有拖动已经使暂存的 down 转发，菜单入口就不再接管这一按压。

## 5. 场景、绑定和偏好设置

偏好设置域为 `local.trackpad.MagicTouch`，由 `NSUserDefaults` 管理。

| 键 | 数据和范围 |
| --- | --- |
| `enabled` | 布尔值。全局手势开关 |
| `nativeContextMenuMode` | 布尔值。启用原生右键菜单模式 |
| `gestureCommitTiming` | 整数。0 回 B，1 回 A，2 抬手，其他值回退到 0 |
| `dragDistance` | 0.03–0.30 的小数。保留历史存储格式，用于计算屏幕中心半径 |
| `interfaceLanguage` | `system`、`en`、`zh-Hans` |
| `sceneBindings` | 场景键到动作字典的映射。每个场景包含 `press`、`left`、`right`、`up` 或 `down` |
| `applicationScenes` | 应用 bundle ID 到用户看到的应用名称 |
| `finderMenuCollection` | 最近一次读取 Finder 选区生成的动作目录缓存 |
| `didMigrateShortcut` | 旧偏好已迁移的标记 |

场景键为 `default`、`text`、`window`、`finder` 或 `app:<bundleID>`。Option 层在键前加 `option:`。运行时先取前台进程的 PID 和 bundle ID，随后选用应用专属场景，或由 Finder、选中文本和普通窗口的上下文决定内置场景。解析动作先拷贝**同层**默认绑定，再套用当前场景的覆盖项。Option 默认层有独立配置。清除自定义绑定会恢复继承，保存 `type = disabled` 会覆盖继承。

偏好迁移仅填补当前域里不存在的键。旧 `bindings` 字典仍可作为默认场景来源，老式单快捷键通过 `shortcutName`、`keyCode` 和 `modifiers` 转成一条 `keys` 动作。变更存储格式时先检查 [迁移和加载路径](Sources/Actions.m)，并验证已设置的常规层和 Option 层都能保留。

下面用 JSON 表示一份可序列化的绑定结构。程序实际存储为偏好字典。键码和修饰位应由录制器或快捷键构造函数提供。

```json
{
  "default": {
    "press": {"type": "copy"},
    "left": {"type": "tileLeft"}
  },
  "app:com.apple.TextEdit": {
    "left": {"type": "disabled"},
    "right": {"type": "tileRight"}
  },
  "option:default": {
    "up": {"type": "openURL", "url": "https://example.com/"}
  }
}
```

## 6. 动作目录、执行与扩展

### 现有动作

| 动作类型 | 核心字段及执行方式 |
| --- | --- |
| `keys` | `chords` 为有序数组。每个组合包含数字 `code`、数字 `flags`，也可带 `title`。可选 `targetBundle` 约束前台应用 |
| `copy`、`preview` | 复用按键执行路径，分别发送复制和 Finder 快速查看 |
| `maximize`、`tileLeft`、`tileRight` | 通过 AX 设置窗口位置和尺寸。按窗口与各屏幕的交集面积选择屏幕，使用该屏幕的可见区域 |
| `finderMenu` | `menuPath` 为逐层匹配条件，可含 `role`、`id`、`name`、`tags` 等。执行时读取当前 Finder 菜单 |
| `airdrop` | 使用进入 C 时捕获的选中文件 URL，调用 macOS AirDrop 分享界面，用户在系统界面选择目标 |
| `translate` | `language` 保存目标语言。读取支持 AX 的选中文本，用默认浏览器打开 Google Translate，最多接收 5000 字符 |
| `command` | `command` 交给 `/bin/zsh -c`，工作目录为用户家目录。界面报告启动失败或非零退出 |
| `app`、`systemApp` | 按 `path` 打开选定应用，或依次按 `bundles` 查找系统应用 |
| `openFile`、`openFolder`、`openURL` | 文件和文件夹使用 `resource`，网页使用 `url`，仅接受具有主机名的 HTTP 或 HTTPS |
| `runShortcut` | `shortcutName` 传给系统 `/usr/bin/shortcuts`，按名称运行用户已配置的快捷指令 |
| `horizontalScroll`、`mediaKey` | 使用 `delta` 或 `key` 构造对应 Quartz 与系统定义事件 |
| `mouseClick`、`advancedClick` | `button` 指定左、右或中键，可选 `flags` 指定修饰键 |
| `pointerSpeed`、`dictation` | 通过 IOKit 设定鼠标速度 `speed`（0–3），或查找前台应用的系统听写菜单项 |
| `disabled` | 显式关闭绑定，此项不会提交给执行器 |

快捷键录制器支持最多 16 组组合，执行队列最多暂存 12 个序列，每组按键之间约 120 毫秒。指定 `targetBundle` 的动作在入队前和发送每组前都会检查前台应用，避免切换焦点后继续发送。程序重新读取设置时会取消旧的按键队列。Finder 菜单、合成鼠标点击及方向触发的 AirDrop 经过延迟提交路径，等待实体按钮释放或接触结束，通过约 80 毫秒的延时避开原生操作的收尾。

### 添加或修改一项动作

1. 为动作定义稳定的 `type` 和可写入 property list 的字段。运行期对象和回调留在执行器或上下文。
2. 向动作目录添加预设。常规动作查看 [ActionLibrary.m](Sources/ActionLibrary.m)，系统动作查看 `SystemActionPresets()`。需要填写参数的动作同时检查编辑窗口和「编辑」按钮的可用状态。
3. 在 `ActionRunner` 或 `RunSystemAction` 增加执行分支，明确权限、目标应用约束、参数校验、错误反馈以及测试模式下的行为。
4. 更新用户可见标题和本地化。简体中文在 [Localizable.strings](Resources/zh-Hans.lproj/Localizable.strings)，代码从 `L()` 和 `LocalizedStoredTitle()` 取得显示文字。
5. 用阶段测试验证选区和提交路径。需要验证外部效果时再用独立测试窗口或临时文件，并测试权限不足、资源不存在、应用切换及取消。

纯快捷键预设可以加入 [Shortcuts.tsv](Resources/Shortcuts.tsv)。每行四列，依次为分组、英文名、中文名和组合，列之间用制表符。组合中 `C`、`S`、`O`、`T` 分别代表 Command、Shift、Option、Control。例如 `CS+S` 表示 Command + Shift + S。指定应用库的目标 bundle ID 在 `CollectionApps()` 映射。运行中应用的菜单会因应用、语言、版本和启用状态变化，Finder 的动态条目也取决于当前选区。

## 7. 权限、调试和故障定位

### 权限的用途

| 检查 | 对应能力 |
| --- | --- |
| `AXIsProcessTrusted()` | 全局主动事件拦截，以及读取或改变其他应用的 Accessibility 对象 |
| `CGPreflightPostEventAccess()` | 发快捷键、合成鼠标点击、媒体键和原生右键菜单所需的事件发送 |
| Finder 自动化 | AirDrop 路径读取 Finder 当前选中文件时所用的 Apple Events 授权 |

控制面板分别报告辅助功能与发送事件权限。「重新检查权限」会重读设置并重建监听。更新 ad hoc 签名后，授权应对应当前实际运行的应用包。查看控制面板的授权结果比查看同名系统设置条目更直接。若当前只能建立只读 tap，仍可能接到部分压力输入，轮盘的生产路径需要主动拦截。

### 启动日志

退出旧进程后运行以下命令。先创建日志目录，避免 `open` 无法重定向。

```sh
mkdir -p .build/dev-logs
open --stdout "$PWD/.build/dev-logs/stages.log" \
     --stderr "$PWD/.build/dev-logs/errors.log" \
     Release/MagicTouch.app --args --trace-stages
tail -f .build/dev-logs/stages.log
```

| 观察 | 排查方向 |
| --- | --- |
| `listener=0` | 查看是否暂停、校准占用或设备数不符合当前支持条件。阶段测试也会报告设备不可用 |
| `dragFilter=0` | 检查实际运行包和辅助功能授权，再重新检查权限 |
| `pressureTap=0` | 当前没有 Quartz tap。阶段测试可尝试本地 AppKit 压力事件 |
| 有阶段 1，缺少阶段 2 | 确认系统用力点按已启用，记录在 Finder、TextEdit 和阶段测试中的差别 |
| `native 1->2` 但 `edge=0` | 检查接触数、是否要求先抬手、是否已有待确认手势、tap 权限 |
| `edge=1` 且 `claim=0` | 接管成功。枚举值 1 为不可用，2 为原生菜单路径无法接管已开始的拖动 |
| C 或 B 阶段缺少预期的 `wheel selection=` | 检查拖动事件是否确实转换为 `MouseMoved`、屏幕坐标转换与中心区配置 |
| 出现 `wheel cancelled` | 松压和抬手之后应无对应动作提交 |
| `action=... result=error` | 同时查看菜单栏或阶段测试状态里的具体错误。快捷键目标、发送权限和窗口可调整性是独立检查项 |

焦点在 MagicTouch 自己的设置窗口时，全局接管会停用。阶段测试只在其窗口为 key window 时识别测试手势。打开校准工具会暂时停止主程序监听，退出校准工具会恢复。睡眠、唤醒、用户会话切换和退出应用都会走监听清理或重建路径。

### 两种测试窗口

**阶段测试**用于观察原生阶段、压力、过渡值、指数量和动作历史。按键动作携带测试标签，只发送给当前进程，窗口记录收到的按下和抬起。外部窗口、应用、命令、分享和文件动作只模拟路径。可先验证按进 C、移动选区、确认、取消一致，再验证目标应用内的实际效果。

**触觉校准**对照系统原生 C、历史算法估算 C 和用户是否感到反馈。空格标记感到 C，回车标记仅感到 B。主程序把 CSV 保存到 `~/Library/Application Support/MagicTouch/haptic-calibration-<UUID>.csv`。字段是 `event`、`pace`、`host_uptime_s`、`device_time_s`、`fingers`、`force`、`force_rate_per_s`、`native_stage` 和 `native_pressure`。接触帧含主机与设备时间。系统压力与人工标记使用主机时间，设备时间列为 0。对齐两种事件时使用主机时间。原始力值未标定为物理单位。

**压力图**使用广义高斯函数估算触点周围的相对压力。可用 `--pressure-map` 直接打开窗口。时间平滑和延迟仅影响预览。原始 JSONL 由一行元数据及多行帧和压力阶段事件组成，可通过 `seconds` 对齐事件。每个触点含识别号、归一化 X/Y 和未经标定的原始压力读数。

## 8. 回归验证

CI 检查 plist、资源、构建结果、签名和主程序链接的库。手势、真实光标移动、TCC 授权和目标应用响应需要另外在交互会话做验证。

| 范围 | 操作与预期 |
| --- | --- |
| 普通输入 | 单按 B、在文本页面拖选、拖动 Finder 测试文件。系统行为正常且无轮盘 |
| C 边沿 | 从 B 进入 C 后停住。轮盘出现一次。另测 B 阶段已经移动后按进 C |
| 按住时移动 | 确认时机选抬手。C 时向左，松到 B 继续向右，再松到 A 且保持接触。B、C 也能高亮，只在最终抬手时提交右侧 |
| 三种确认时机 | 分别选回 B、回 A 和抬手，核对轮盘消失与提交时刻。重复进入 C 和连续抬手应各自最多提交一次 |
| Esc 和多指 | 轮盘打开时按 Esc，随后继续按压并抬手。无动作提交。另测 C 时加入第二指及全部抬手后的恢复 |
| 屏幕几何 | 在屏幕中心、四边、四角及纵向排列的副屏测试四个方向。原地重按仍选中心，扇区高亮与最终动作一致 |
| 场景与 Option | 覆盖默认、文本、Finder、应用专属和备用层。检查继承、显式停用、切换 Option 后的最终动作 |
| 模式切换 | 在原生右键菜单中分别测试普通拖动、菜单打开、静止取消、移动后确认，以及切回自定义轮盘 |
| 权限和重启 | 按不同场景分别确认主动监听、发送事件及 Finder 自动化。测试重新检查权限、冷启动、睡眠与唤醒 |
| 外部动作 | 用临时文件和可恢复的窗口验证快捷键、窗口分屏、菜单动作、分享和打开文件。涉及命令、删除或对外发送时选择无副作用的测试操作 |

### 在终端回放抬手确认

下面的最小示例直接使用生产状态机。它验证在 C、B、A 之间移动时保持待确认，零指帧提交一次。这不会创建窗口或发送事件。

```sh
mkdir -p .build/dev-tests
cat > .build/dev-tests/lift.c <<'C'
#include <assert.h>
#include "Gestures.h"

int main(void) {
    GestureState state = GESTURE_INITIAL;
    TrackpadFrame frame = {.fingers = 1, .time = 1};
    assert(!gesture_step(&state, frame, StageC, true, GestureCommitOnLift));
    assert(state.pending);
    assert(!gesture_step(&state, frame, StageB, false, GestureCommitOnLift));
    assert(!gesture_step(&state, frame, StageA, false, GestureCommitOnLift));
    frame.fingers = 0;
    assert(gesture_step(&state, frame, StageIdle, false, GestureCommitOnLift));
    assert(!state.pending);
    assert(!gesture_step(&state, frame, StageIdle, false, GestureCommitOnLift));
}
C
xcrun clang -std=c17 -Wall -Wextra -Werror -ISources     .build/dev-tests/lift.c -o .build/dev-tests/lift
.build/dev-tests/lift
```

对事件路由改动，可构造 Quartz 鼠标移动和 Esc 事件检查类型转换与取消，再用真实触控板核对实体光标和轮盘高亮。记录构建版本、应用路径、macOS 版本和权限结果。

## 9. 发布与维护

- 版本号位于 [Sources/Info.plist](Sources/Info.plist) 的 `CFBundleShortVersionString` 和 `CFBundleVersion`，当前分别为 0.10.14 和 24。保持 bundle ID 稳定便于偏好延续。
- 完整 Xcode 使用 [Design/AppIcon.icon](Design/AppIcon.icon) 编译 `Assets.car` 并写入 `CFBundleIconName`。命令行工具构建使用 [AppIcon.icns](Resources/AppIcon.icns)。菜单栏模板图标独立存放。
- 发布前先将产物构建到干净目录。确认 helper 可执行、两种语言资源完整、签名验证通过，再完成硬件矩阵中与本次改动相关的项目。
- 默认 ad hoc 签名用于本机开发。对外发布前按发布团队的签名与公证流程处理。当前构建脚本负责本地签名和检查，CI 也只构建和验证。
- 应用设置保存在本机。校准数据、事件日志和未发布构建产物不进入源码包。翻译动作会把所选文本放入发往 Google Translate 的网页请求。用户配置的 shell 命令以运行应用的用户身份执行。收集故障资料时从最小、可复现的测试数据开始。
- 修改触控板 ABI、系统压力解析、鼠标事件转换或权限路径时，在 [研究记录](RESEARCH.md) 中注明实测系统、设备、可复现步骤和观察。保留 [第三方声明](THIRD_PARTY_NOTICES.md) 与 [MIT 许可证](LICENSE)。
