#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.build"
app="${MAGIC_TOUCH_BUILD_DIR:-$PWD/Release}/MagicTouch.app"
mkdir -p "$out" "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

xcrun clang -std=c17 -Wall -Wextra -Werror -O2 -c Sources/TrackpadContacts.c -o "$out/contacts.o"
flags=(-fobjc-arc -O2 -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations)
frameworks=(-framework AppKit -framework ApplicationServices -framework CoreFoundation -framework Carbon -framework IOKit)
xcrun clang "${flags[@]}" Sources/HapticCalibration.m Sources/Localization.m "$out/contacts.o" "${frameworks[@]}" -o "$app/Contents/Helpers/haptic-calibration"
swift_build_dir="$(mktemp -d "$out/swift.XXXXXX")"
trap 'rm -rf "$swift_build_dir"' EXIT
source scripts/swift-build-env.sh
sdk="$(xcrun --show-sdk-path)"
xcrun swiftc ${swift_args[@]+"${swift_args[@]}"} -parse-as-library -O -warnings-as-errors \
    -target "$(uname -m)-apple-macosx26.0" -sdk "$sdk" -module-name MagicTouchGlass \
    -emit-object -emit-objc-header-path "$swift_build_dir/MagicTouchGlass-Swift.h" \
    Sources/GlassAnnulus.swift -o "$swift_build_dir/GlassAnnulus.o"
xcrun clang "${flags[@]}" -mmacosx-version-min=26.0 -I "$swift_build_dir" \
    Sources/MagicTouch.m Sources/Localization.m Sources/ControlPanel.m Sources/ActionLibrary.m Sources/Actions.m \
    Sources/SystemActions.m Sources/MenuActions.m Sources/Scenes.m Sources/GestureWheel.m Sources/DragFilter.m \
    Sources/PressureMap.m Sources/PressureRecording.m "$out/contacts.o" \
    "$swift_build_dir/GlassAnnulus.o" -L "$sdk/usr/lib/swift" "${frameworks[@]}" -o "$app/Contents/MacOS/MagicTouch"
cp Sources/Info.plist "$app/Contents/Info.plist"
ditto Resources "$app/Contents/Resources"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
if xcrun --find actool >/dev/null 2>&1; then
    icon_out="$(mktemp -d "$out/icon.XXXXXX")"
    trap 'rm -r "$icon_out"' EXIT
    xcrun actool Design/AppIcon.icon --compile "$icon_out" --app-icon AppIcon \
        --platform macosx --target-device mac --minimum-deployment-target 26.0 \
        --output-partial-info-plist "$icon_out/icon.plist" --errors --warnings >&2
    cp "$icon_out/Assets.car" "$app/Contents/Resources/"
    plutil -insert CFBundleIconName -string AppIcon "$app/Contents/Info.plist"
else
    rm -f "$app/Contents/Resources/Assets.car"
fi
identity="${MAGIC_TOUCH_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$app/Contents/Helpers/haptic-calibration"
codesign --force --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
printf '%s\n' "$app"
