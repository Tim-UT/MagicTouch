# MagicTouch 使用说明

[English](INSTRUCTIONS.md)

MagicTouch 是一款 macOS 菜单栏 App，支持 Force Touch 重按手势和实时触控板压力可视化。

## 下载或构建

MagicTouch 需要 macOS 26 或更新版本和 Force Touch 触控板。下载包适用于 Apple 芯片 Mac，使用临时签名，未经过 Apple 公证。[下载 v0.10.14](https://github.com/Tim-UT/MagicTouch/releases/tag/v0.10.14)。

如果要从源码构建，请先安装包含 macOS 26 SDK 的 Xcode 命令行工具（可运行 `xcode-select --install`），再执行：

```sh
git clone https://github.com/Tim-UT/MagicTouch.git
cd MagicTouch
./scripts/build.sh
open Release/MagicTouch.app --args --panel
```

在「系统设置 → 触控板」启用「用力点按和触感反馈」。使用全局轮盘、原生右键菜单或模拟按键时，在「隐私与安全性」为 MagicTouch 开启辅助功能权限，再在控制面板点「重新检查权限」。

从 ForceShortcut 升级时，请先退出旧 App。MagicTouch 首次启动时会导入现有的手势绑定和压力图偏好。

## 压力图

从菜单栏或控制面板打开「压力图…」。触碰触控板后，3D 点云和右侧的俯视、正视、侧视图会显示触点位置和相对压力。

![MagicTouch 压力图的 3D 点云和三个视角预览](Github/pressure%20map%20overview.png)

- 打开「设置…」可调整色标、主视角、相机俯仰角、点云密度和背景。相机可切换为垂直于 X 或 Y 轴，压力影响半径可在 0.60–2.40 厘米之间调整。「显示坐标轴」也控制触控板轮廓线；「显示涟漪」控制按压阶段变化时的动画。
- 「时间平滑」让压力、颜色和焦点逐渐过渡。预览延迟为 0–0.5 秒，步长为 0.01 秒，默认 0.1 秒。
- 点「记录」，再点「停止记录 → 导出…」可将原始压力、触点坐标、时间戳和原生阶段变化保存成 JSONL 文件。开启时间平滑时，导出仍使用原始采样。

如果 MagicTouch 尚未运行，可执行 `open Release/MagicTouch.app --args --pressure-map` 直接打开压力图。

## 重按手势

在控制面板为轮盘中心和四个方向绑定动作，再选择执行时机。单指按到 **C**（重按）打开轮盘。移动指针高亮动作，到设定的时机松压或抬手即可执行。按 **Esc** 取消。

![MagicTouch Liquid Glass 重按轮盘和四向快捷动作](Github/liquid%20glass%20gesture%20ring.png)

目前 Liquid Glass 轮盘在复杂背景上可读性一般。较长的动作名称会被截断，选中方向也有时不够醒目。

开启「3D Touch 模式」可使用前台 App 的原生右键菜单。

构建细节和故障排查见 [开发手册](DEVELOPMENT.zh-Hans.md)。
