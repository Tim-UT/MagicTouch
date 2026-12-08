# MagicTouch 使用说明

MagicTouch 是面向 macOS 的菜单栏 App。它可以用 Force Touch 重按触发快捷动作，也可以实时显示触控板压力和触点位置。

## 构建和启动

在带 Force Touch 触控板的 Mac 上，先安装 Xcode 命令行工具（如有需要，运行 `xcode-select --install`），然后执行：

```sh
git clone https://github.com/Tim-UT/MagicTouch.git
cd MagicTouch
./scripts/build.sh
open Release/MagicTouch.app --args --panel
```

仓库访问需要 GitHub 权限。如果之前运行过 ForceShortcut，先从菜单栏退出它。MagicTouch 首次启动会导入旧版的快捷动作、手势和压力图偏好。请在 macOS「系统设置 → 触控板」启用用力点按和触感反馈。使用全局快捷轮盘、原生菜单或发送按键时，按控制面板提示为 MagicTouch 开启辅助功能权限，然后点「重新检查权限」。

## 压力图

1. 从菜单栏图标或控制面板打开「压力图…」。也可在 App 尚未运行时执行 `open Release/MagicTouch.app --args --pressure-map`。
2. 触碰或按压触控板。主图显示 3D 点云，右侧显示俯视、正视和侧视，便于对照触点位置和相对压力。
3. 打开「设置…」，选择色标、主视角、相机位置和角度、点云密度、影响半径或背景颜色。可以单独开关坐标轴和涟漪。开启时间平滑后可调节预览延迟，默认是 0.5 秒。
4. 点「记录」开始采集，再点「停止记录 → 导出…」，选择本地文件位置。导出的 JSONL 含触点位置、原始压力、时间戳和原生按压阶段事件。预览中的平滑和延迟只影响画面。

## 重按手势

在控制面板为轮盘中心和四个方向绑定动作，并选择执行时机。单指按到 C（重按）打开轮盘。移动指针选择动作，在设定的阶段松压或抬手即可执行。按 Esc 取消。也可以启用「3D Touch 模式」来操作前台 App 的原生右键菜单。

开发和故障排查见 [开发手册](DEVELOPMENT.zh-Hans.md)。
