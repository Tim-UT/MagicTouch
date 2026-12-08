#!/bin/bash
set -euo pipefail
app="${1:-/Applications/BetterTouchTool.app}"
binary="$app/Contents/MacOS/BetterTouchTool"
if [[ ! -f "$binary" ]]; then
    printf 'BetterTouchTool executable not found: %s\n' "$binary" >&2
    exit 1
fi
otool -L "$binary" | awk '/Multitouch|CoreGraphics|AppKit|IOKit|CoreHaptics/'
nm -um "$binary" | awk '/MTDevice|MTRegister|MTUnregister|MTActuator|CGEventTap|CGEventPost|IOHIDEventGetFloatValue/'
strings -a "$binary" | awk 'length < 180 && /MultitouchSupport|[Ff]orceClick|^pressure$/' | sort -u
