#!/bin/bash
# Build an isolated GUI fixture using a test image and a separate bundle identifier.
set -euo pipefail
cd "$(dirname "$0")/.."
ai_analyze/ai_build_shiying.sh test-only
build="$PWD/ai_analyze/output/ShiYingBuild"
app="$build/拾影测试.app"
mkdir -p "$app/Contents/Resources" "$app/Contents/MacOS"
swiftc -parse-as-library -D SHIYING_UI_TEST -module-cache-path "$build/modules" \
    Sources/ShiYing/{App,Capture,Editor,UI}/*.swift -o "$app/Contents/MacOS/ShiYingFixture"
cp "$build/settings.png" "$app/Contents/Resources/fixture.png"
cp "$build/AppIcon.icns" "$app/Contents/Resources/"
info="$app/Contents/Info.plist"
cp Resources/Info.plist "$info"
plutil -replace CFBundleName -string 拾影测试 "$info"
plutil -replace CFBundleDisplayName -string 拾影测试 "$info"
plutil -replace CFBundleExecutable -string ShiYingFixture "$info"
plutil -replace CFBundleIdentifier -string local.hu.ShiYingFixture "$info"
codesign --force --sign - "$app"
