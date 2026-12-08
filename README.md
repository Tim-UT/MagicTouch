# MagicTouch

A macOS menu bar app for one-finger Force Click gestures and real-time 3D trackpad pressure visualization. Open a configurable action wheel, or use 3D Touch Mode to open the frontmost app’s native context menu and choose an item by releasing pressure.

[简体中文](README.zh-Hans.md) · [User guide](INSTRUCTIONS.md) · [Developer guide (中文)](DEVELOPMENT.zh-Hans.md) · [Download v0.10.14](https://github.com/Tim-UT/MagicTouch/releases/tag/v0.10.14)

## Preview

![Trackpad pressure map with a 3D point cloud and top, front, and side views](Github/pressure%20map%20overview.png)

![Animated demo of the pressure map responding to touch and Force Click](Github/pressure%20map%20gif.gif)

![Liquid Glass gesture ring with four directional actions](Github/liquid%20glass%20gesture%20ring.png)

The current Liquid Glass ring is harder to read over busy backgrounds. Long action names can be truncated, and the selected direction can be subtle.

## Build and run

On macOS 26 or later, install Apple’s Xcode Command Line Tools with the macOS 26 SDK if needed, then run the following commands from this directory.

```sh
./scripts/build.sh
open Release/MagicTouch.app --args --panel
```

Full Xcode builds the layered icon from `Design/AppIcon.icon`. Command Line Tools builds use the bundled ICNS rendering.

The build produces a self-contained `MagicTouch.app`. The app uses macOS frameworks at runtime. Hammerspoon is used only by the optional research probe. The Xcode Command Line Tools are a build dependency. The menu bar item opens the control panel. **Language** switches between System Default, English, and Simplified Chinese.

Quit ForceShortcut before opening MagicTouch if you are upgrading. MagicTouch imports existing bindings and pressure-map settings on first launch. macOS treats it as a new app for permissions.

Use a Mac with a Force Touch trackpad and enable Force Click and haptic feedback in System Settings. Allow MagicTouch in **Privacy & Security → Accessibility** for global drag capture, the native context menu, and shortcut delivery. Finder AirDrop may also prompt for **Automation → Finder** when first used.

The release was tested on Apple silicon and macOS 26.5.2. The app reads native macOS pressure stages and loads the system’s private MultitouchSupport framework for finger count and position. The contact layout and device behavior may change across macOS releases. The current build expects one trackpad device.

## View and record trackpad pressure

Open **Pressure Map…** from the menu bar or control panel. The 3D point cloud and three previews display the estimated pressure field and contact positions. In **Settings…**, choose a palette, camera angle and side, primary view, point density, influence radius, background, axes, and ripples. **Temporal smoothing** adds an adjustable preview delay.

Click **Record**, then **Stop Recording** and **Export…**. MagicTouch saves a local JSONL file with original contact coordinates, raw pressure, timestamps, and reported stage changes. Preview smoothing does not affect the recorded values.

## Configure a gesture

- **A** is light touch, **B** is the first click, and **C** is Force Click. Press into C to open the wheel, including while moving. The pointer highlights the choice and selects it at confirmation. Press Esc to close the wheel without running an action. **Confirm at** controls whether the gesture runs on return to B, return to A, or finger lift.
- Assign actions to the center and four directions. Add app-specific scenes and configure an alternate wheel shown while Option is held.
- **Tile Window Left** and **Tile Window Right** move the focused window into the corresponding half of its current display.
- Search the library for macOS and app shortcuts, Finder menu commands, and actions such as shell commands, opening apps, and Google Translate. In **Live App Menus**, read the shortcuts exposed by a running app. Finder and other apps supply their own menu titles in their configured language.
- **System & Mouse Actions** includes horizontal scrolling, modifier clicks, media controls, desktop shortcuts, and opening files, folders, and websites. **Run Apple Shortcut** runs a named workflow from Shortcuts. To bind Do Not Disturb, create a shortcut with a Set Focus action first. Synthetic mouse clicks wait for the physical click to release.
- In **3D Touch Mode**, press to C over a text or file selection, move to a native menu item, and release at the configured point to choose it. Turn the switch off to return to the action wheel.
- The panel reports the current app’s Accessibility and event-posting permissions. Use **Recheck Access** after a change in System Settings. **Stage Test** shows native stages and simulates external actions. **Haptic Test** pauses the global listener while it records a local CSV.

Google Translate sends the selected text to Google when you run a translation gesture. The app stores settings locally and keeps diagnostic CSVs under `~/Library/Application Support/MagicTouch`.

## Source and releases

- [Research and hardware validation](RESEARCH.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)
- [MIT license](LICENSE)

GitHub Actions builds and checks the macOS bundle. The downloadable ZIP contains an ad hoc-signed Apple silicon build without Apple notarization. You can also build from source using the steps above. Rebuilding may require granting Accessibility again.
