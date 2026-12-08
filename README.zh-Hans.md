# MagicTouch

[English](README.md) · [使用说明](INSTRUCTIONS.zh-Hans.md) · [开发手册](DEVELOPMENT.zh-Hans.md) · [下载 v0.10.14](https://github.com/Tim-UT/MagicTouch/releases/tag/v0.10.14)

原生 macOS 菜单栏工具，可独立运行，无需额外安装 Hammerspoon。把单指重按和重按后的四向拖动映射到快捷键、Shell 命令、指定应用或系统动作。


## 当前效果

![压力图的 3D 点云、俯视、正视和侧视](Github/pressure%20map%20overview.png)

![压力图响应轻触和按压的动态演示](Github/pressure%20map%20gif.gif)

![带四个方向动作的 Liquid Glass 重按轮盘](Github/liquid%20glass%20gesture%20ring.png)

目前 Liquid Glass 轮盘在复杂背景上可读性一般。较长的动作名称会被截断，选中方向也有时不够醒目。

## 运行

App 需要 macOS 26 或更新版本。下载包适用于 Apple 芯片 Mac，使用临时签名，未经过 Apple 公证。若要从源码构建，请安装包含 macOS 26 SDK 的 Xcode 命令行工具。

```sh
./scripts/build.sh
open Release/MagicTouch.app --args --panel
```

完整版 Xcode 会编译 `Design/AppIcon.icon` 的分层图标。仅安装命令行工具时使用随附的 ICNS 图标。

点菜单栏里的触控图标打开控制面板。面板显示当前应用的辅助功能和发送事件权限。修改系统设置后可点「重新检查权限」。可在「语言」里选择跟随系统、English 或简体中文。选择场景和手势，再选动作。安装新版时，会从原 ForceShortcut 设置迁移快捷键、手势绑定和压力图设置。如果 macOS 留着旧版签名的权限，给「MagicTouch」授权后，退出并重新打开新版。


## 压力图和原始记录

从菜单栏或控制面板打开「压力图…」即可实时查看 3D 点云、俯视、正视和侧视。设置支持压力色标、视角、点云密度、影响半径、背景、坐标轴、阶段涟漪和可调延迟的时间平滑。选择「记录 → 停止记录 → 导出…」，即可把触点坐标、原始压力、时间戳和阶段变化保存为 JSONL 文件。


## 手势和场景

- **默认**用于所有没有专门配置的手势。
- **选中文本**在前台应用通过辅助功能报告有文本选择时生效。
- **应用窗口**适用于普通前台应用，Finder 使用单独的文件场景。
- **Finder 文件**可绑定快速查看和 AirDrop。AirDrop 使用开始手势时 Finder 选中的文件并在抬手后打开系统面板，由你选择收件人。第一次读取文件选择可能需要在「隐私与安全性 → 自动化」允许 MagicTouch 控制 Finder。
- 「填入场景示例」填充仍空白的场景绑定。选中文本重按复制，应用窗口重按最大化，Finder 重按快速查看、重按后向右拖打开 AirDrop。
- **应用场景**按应用标识匹配，优先使用指定应用自己的轮盘。每个场景可编辑常规和 Option 两层，空白动作沿用同层的默认设置。「在此场景停用动作」覆盖继承的动作。轮盘打开时按住 Option 可切换至备用轮盘。

- **左侧分屏／右侧分屏**可把前台窗口贴到所在屏幕的左半边或右半边。

## 3D Touch 模式

在控制面板打开「3D Touch 模式」。选中文字或 Finder 文件后，在选区上按进 C，前台应用会打开其原生右键菜单。移动光标到菜单项，按设置的执行时机确认。停在原地松开会取消。关闭开关即可恢复原来的轮盘和绑定。此模式需要辅助功能权限。

## 动作合集

在控制面板选一个手势，再点「从合集添加动作」。按名称或按键搜索。内置 macOS、Finder、Word、Excel、PowerPoint、Chrome 和 Safari 快捷键，并可在「本机应用菜单」读取运行中应用公布的菜单快捷键。[Apple](https://support.apple.com/102650) · [Word](https://support.microsoft.com/en-us/accessibility/word/keyboard-shortcuts-in-word) · [Excel](https://support.microsoft.com/en-gb/accessibility/excel/keyboard-shortcuts-in-excel?nochrome=true) · [PowerPoint](https://support.microsoft.com/en-us/powerpoint/new-keyboard-shortcuts-in-powerpoint-for-office-365-for-mac) · [Chrome](https://support.google.com/chrome/answer/157179) · [Safari](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac)

「系统与鼠标动作」包含横向滚动、带修饰键的鼠标点按、媒体控制、桌面快捷键和打开文件、文件夹或网页。可按名称运行 Apple 快捷指令，串联多个步骤。绑定勿扰模式前，先在「快捷指令」创建包含「设定专注模式」的指令。模拟鼠标点按会等实体点按释放后执行。

「Finder 右键菜单」包含常见文件动作、标签、分享、快速操作和服务。Finder 选中文件后，点「读取 Finder 选区」可把该选区实际出现的子菜单和第三方扩展加入合集。Finder 只显示适用于当前选区的动作。

A 是轻触，B 是轻按，C 是重按。进入 C 时在光标附近打开轮盘。轮盘打开后可以拖动改选方向。控制面板的「执行时机」可选回到 B（默认）、回到 A，或手指完全离开。到达所选时机会收起轮盘并执行当下选择。若仍在中心，则执行单独重按。直接抬手使用最后一个有效指向。A 取自单指接触，B 和 C 取自 macOS 原生压力事件的 stage 1 和 2。轮盘按照光标位置高亮，确认时以光标所在方向为准。控制面板可调整轮盘中心区大小。系统阶段的读取方法与 Hammerspoon 1 的 `getTouchDetails()` 相同，MagicTouch 可独立运行。

普通 B 拖动直接交给系统。轮盘打开后，仅阻止这次按住期间的左键拖动事件，仍让正常鼠标抬起事件交给系统。拖动中进入 C 时会打开轮盘，从该位置开始选方向。按 Esc 取消本次轮盘，不执行动作。全局轮盘和拖动拦截使用辅助功能权限。Finder 的 AirDrop 仍用进入 C 时选中的文件。

## 动作

- **发送快捷键**支持单键、带多个修饰键的组合，以及最多 16 组按键序列。修饰键可依次按下再按主键。后续主键完成下一组。发送时各组间隔约 120 ms。
- **Shell 命令**支持多行，在本机用户目录用 `/bin/zsh -c` 执行。菜单栏显示启动错误或非零退出码。
- **打开应用**使用 AppKit 启动或唤起选定的 `.app`。
- **最大化窗口**通过辅助功能移动和调整前台窗口，填满它所在屏幕的可用区域。
- **快速查看**让 Finder 处理原生快速查看。**AirDrop**打开系统分享面板。

- **Google 翻译选中文字**在「动作工具」中添加并选择目标语言。执行手势时读取选中文字，在默认浏览器打开 Google 翻译并自动检测原文语言。一次最多处理 5000 字符。

## 两个测试入口

- **阶段测试**显示 A/B/C、系统 stage、压力、过渡值和触发历史。快捷键仅投递到测试窗口并显示按键回执。Shell、应用启动和系统动作只在历史中模拟。
- **触觉校准**会暂停全局手势，用于研究，记录压力帧、旧阈值算法、系统 C 和手动标记。数据保存在 `~/Library/Application Support/MagicTouch`。先选快、中、慢，在灰区单指加力。感到 C 按空格，只感到 B 则松手后按回车。

保留原生触觉时，可在系统触控板设置中单独关闭「查询与数据检测器」。[Apple 触控板设置](https://support.apple.com/en-afri/guide/mac-help/mchlp1226/26/mac/26)

早期接口调查和实测在 [研究记录](RESEARCH.md)。

在 Apple Silicon 和 macOS 26.5.2 上实测。手指数和位置使用系统内置的私有 MultitouchSupport 框架。新版 macOS 更新可能影响兼容性。

[MIT 许可证](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
