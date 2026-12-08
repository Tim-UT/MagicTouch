# MagicTouch user guide

[简体中文](INSTRUCTIONS.zh-Hans.md)

MagicTouch is a macOS menu bar app for Force Touch gestures and real-time trackpad pressure visualization.

## Build and launch

On a Mac with a Force Touch trackpad, install the Xcode Command Line Tools if needed with `xcode-select --install`. Then build and open MagicTouch:

```sh
git clone https://github.com/Tim-UT/MagicTouch.git
cd MagicTouch
./scripts/build.sh
open Release/MagicTouch.app --args --panel
```

In **System Settings → Trackpad**, turn on **Force Click and haptic feedback**. For the global action wheel, native context menus, or simulated keystrokes, grant MagicTouch **Accessibility** permission in **Privacy & Security**, then click **Recheck Access** in the control panel.

If you are upgrading from ForceShortcut, quit it before opening MagicTouch. MagicTouch imports existing gesture bindings and pressure-map preferences on its first launch.

## Pressure map

Open **Pressure Map…** from the menu bar or control panel. Touch the trackpad to see the 3D point cloud and its top, front, and side views. The views show contact positions and relative pressure.

![MagicTouch pressure map with five contacts, a 3D point cloud, and three pressure previews](docs/images/pressure-map.png)

- Open **Settings…** to change the palette, main view, camera angle, point density, influence radius, or background. You can also toggle axes and ripples.
- **Temporal smoothing** smooths pressure, color, and focus with an adjustable preview delay. The default delay is 0.5 seconds.
- Click **Record**, then **Stop Recording → Export…** to save a local JSONL file. It contains raw pressure, contact coordinates, timestamps, and native pressure-stage changes. The export preserves the original samples when temporal smoothing is on.

To launch directly into the pressure map when MagicTouch is closed, run `open Release/MagicTouch.app --args --pressure-map`.

## Force Click gestures

In the control panel, assign actions to the center and four directions of the action wheel, then choose when to confirm them. Press a single finger into **C** (Force Click) to open the wheel. Move the pointer to highlight an action, then release pressure or lift your finger at the point you configured. Press **Esc** to cancel.

![MagicTouch action wheel with the left window-tiling action highlighted](docs/images/action-wheel.png)

Enable **3D Touch Mode** to use the frontmost app’s native context menu.

See the [developer guide](DEVELOPMENT.zh-Hans.md) for build details and troubleshooting.
