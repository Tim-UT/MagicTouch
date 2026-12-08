# MagicTouch user guide

[简体中文](INSTRUCTIONS.zh-Hans.md)

MagicTouch is a macOS menu bar app for Force Touch gestures and real-time trackpad pressure visualization.

## Download or build

MagicTouch requires macOS 26 or later and a Force Touch trackpad. The downloadable ZIP contains an ad hoc-signed Apple silicon build without Apple notarization. [Download v0.10.14](https://github.com/Tim-UT/MagicTouch/releases/tag/v0.10.14).

To build from source, install Xcode Command Line Tools with the macOS 26 SDK if needed using `xcode-select --install`, then run:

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

![MagicTouch pressure map with a 3D point cloud and three pressure previews](Github/pressure%20map%20overview.png)

- Open **Settings…** to change the palette, main view, camera elevation, point density, or background. Set the camera direction perpendicular to X or Y and adjust the influence radius from 0.60 to 2.40 cm. Toggle **Show axes** to show or hide the axes and trackpad outlines. **Show ripples** toggles the stage-change animation.
- **Temporal smoothing** smooths pressure, color, and focus with an adjustable preview delay. The delay ranges from 0 to 0.5 seconds in 0.01-second steps and defaults to 0.1 seconds.
- Click **Record**, then **Stop Recording → Export…** to save a local JSONL file. It contains raw pressure, contact coordinates, timestamps, and native pressure-stage changes. The export preserves the original samples when temporal smoothing is on.

To launch directly into the pressure map when MagicTouch is closed, run `open Release/MagicTouch.app --args --pressure-map`.

## Force Click gestures

In the control panel, assign actions to the center and four directions of the action wheel, then choose when to confirm them. Press a single finger into **C** (Force Click) to open the wheel. Move the pointer to highlight an action, then release pressure or lift your finger at the point you configured. Press **Esc** to cancel.

![MagicTouch Liquid Glass gesture ring with directional shortcuts](Github/liquid%20glass%20gesture%20ring.png)

The current Liquid Glass ring is harder to read over busy backgrounds. Long action names can be truncated, and the selected direction can be subtle.

Enable **3D Touch Mode** to use the frontmost app’s native context menu.

See the [developer guide](DEVELOPMENT.zh-Hans.md) for build details and troubleshooting.
