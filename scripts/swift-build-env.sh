#!/bin/bash
# Source after creating a temporary swift_build_dir.
swift_args=()
developer_dir="$(xcode-select -p)"
# Some CLT versions declare SwiftBridging in two adjacent module maps.
# Shadow the duplicate for this build only, without editing the toolchain.
include_dir="$developer_dir/usr/include/swift"
if [[ "$developer_dir" == /Library/Developer/CommandLineTools &&
      -f "$include_dir/module.modulemap" && -f "$include_dir/bridging.modulemap" ]] &&
    [[ "$(<"$include_dir/module.modulemap")" == *'module SwiftBridging'* ]] &&
    [[ "$(<"$include_dir/bridging.modulemap")" == *'module SwiftBridging'* ]]; then
    overlay_dir="$swift_build_dir"
    printf '// Shadowed duplicate module map.\n' > "$overlay_dir/empty.modulemap"
    printf '{"version":0,"roots":[{"type":"file","name":"%s","external-contents":"%s"}]}\n' \
        "$include_dir/bridging.modulemap" "$overlay_dir/empty.modulemap" > "$overlay_dir/overlay.json"
    swift_args=(-vfsoverlay "$overlay_dir/overlay.json")
fi
