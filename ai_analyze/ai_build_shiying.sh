#!/bin/bash
# Build a universal release or run the tests with the system Swift toolchain.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/ai_analyze/output/ShiYingBuild"
mkdir -p "$build"
flags=(-module-cache-path "$build/modules" -parse-as-library)
common=(Sources/ShiYing/{Capture,Editor,UI}/*.swift)
icon_source=ai_analyze/ai_shiying_icon.swift
if [[ ! -f "$build/AppIcon.icns" || "$icon_source" -nt "$build/AppIcon.icns" ]]; then
    swiftc -module-cache-path "$build/modules" "$icon_source" -o "$build/icon"
    "$build/icon" "$build/AppIcon.iconset"
    iconutil -c icns "$build/AppIcon.iconset" -o "$build/AppIcon.icns"
fi

mode="${1:-build}"
if [[ "$mode" != test-only ]]; then
    if [[ -n "${2:-}" ]]; then
        root="$2"
    else
        root="$(mktemp -d "$build/check.XXXXXXXX")"
        trap 'rm -r "$root"' EXIT
    fi
    app="$root/拾影.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$build/AppIcon.icns" "$app/Contents/Resources/"
    cp Resources/Info.plist "$app/Contents/Info.plist"
    plutil -lint "$app/Contents/Info.plist"
    for arch in arm64 x86_64; do
        swiftc "${flags[@]}" -target "$arch-apple-macos14" -Osize -whole-module-optimization \
            "${common[@]}" Sources/ShiYing/App/ShiYing.swift -o "$build/ShiYing-$arch"
    done
    lipo -create "$build/ShiYing-arm64" "$build/ShiYing-x86_64" -output "$app/Contents/MacOS/ShiYing"
    lipo -info "$app/Contents/MacOS/ShiYing"
    ai_analyze/ai_shiying_sign.sh sign "$app"
fi

if [[ "$mode" == test || "$mode" == test-only ]]; then
    swiftc "${flags[@]}" -D SHIYING_TESTS -target "$(uname -m)-apple-macos14" \
        "${common[@]}" Tests/*.swift -o "$build/tests"
    "$build/tests" "$build" | tee "$build/results.txt"
fi
