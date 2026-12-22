#!/bin/bash
# Produce a native macOS Installer package, with no permanent build copy of the app.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/ai_analyze/output"
mkdir -p "$out/ShiYingBuild"
work=$(mktemp -d "$out/ShiYingBuild/package.XXXXXXXX")
trap 'rm -r "$work"' EXIT
root="$work/root"
mkdir "$root"
ai_analyze/ai_build_shiying.sh test "$root"
app="$root/拾影.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
manifest="$work/components.plist"
pkgbuild --analyze --root "$root" "$manifest"
plutil -replace 0.BundleIsRelocatable -bool NO "$manifest"
plutil -replace 0.BundleIsVersionChecked -bool YES "$manifest"
plutil -replace 0.BundleHasStrictIdentifier -bool YES "$manifest"
plutil -replace 0.BundleOverwriteAction -string upgrade "$manifest"
pkgbuild --root "$root" --component-plist "$manifest" --install-location /Applications \
    --identifier local.hu.ShiYing.pkg --version "$version" "$work/ShiYing.pkg"
mkdir "$work/resources"
cat > "$work/resources/完成.txt" <<'NOTE'
在「应用程序」中打开拾影，按 ⌥A 截图。

截取区域或窗口后会直接打开编辑器。在编辑器中可复制、保存 PNG 或另存为，也可以通过菜单栏的「编辑上次截图」继续处理。

拾影从 1.2.1 起使用固定签名。第一次安装或从临时签名切换时，请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许拾影，然后退出并重新打开。以后用同一签名升级时通常可沿用授权，无需手动移除拾影。
NOTE
cat > "$work/Distribution.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<installer-gui-script minSpecVersion="2">
  <title>拾影 $version</title>
  <conclusion file="完成.txt" mime-type="text/plain"/>
  <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check><allowed-os-versions><os-version min="14.0"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="main"/></choices-outline>
  <choice id="main" visible="false" title="拾影"><pkg-ref id="local.hu.ShiYing.pkg"/></choice>
  <pkg-ref id="local.hu.ShiYing.pkg" version="$version" onConclusion="none">ShiYing.pkg</pkg-ref>
  <pkg-ref id="local.hu.ShiYing.pkg"><must-close><app id="local.hu.ShiYing"/></must-close></pkg-ref>
</installer-gui-script>
XML
package="$work/拾影-$version.pkg"
productbuild --distribution "$work/Distribution.xml" --resources "$work/resources" --package-path "$work" "$package"
pkgutil --expand-full "$package" "$work/expanded"
expanded="$work/expanded/ShiYing.pkg/Payload/拾影.app"
codesign --verify --strict --all-architectures --verbose=2 "$expanded"
cmp "$expanded/Contents/MacOS/ShiYing" "$app/Contents/MacOS/ShiYing"
ai_analyze/ai_shiying_check_upgrade.sh "$expanded"
ai_analyze/ai_shiying_test_upgrade.sh "$expanded"
installer -showChoicesXML -pkg "$package" -target / > "$work/choices.plist"
plutil -lint "$work/choices.plist"
archive="$work/拾影-$version-源码.zip"
zip -q -r "$archive" .gitignore README.md Resources Sources Tests ai_report/img \
    ai_analyze/ai_{build,package}_shiying.sh ai_analyze/ai_shiying_{fixture,check_upgrade,sign,test_upgrade}.sh \
    ai_analyze/ai_shiying_{icon.swift,identity.m}
unzip -tq "$archive"
app_archive="$work/拾影-$version-app.zip"
ditto -c -k --keepParent --sequesterRsrc "$expanded" "$app_archive"
ditto -x -k "$app_archive" "$work/app-zip-check"
ai_analyze/ai_shiying_sign.sh verify "$work/app-zip-check/拾影.app"
diff -qr "$expanded" "$work/app-zip-check/拾影.app"
mv "$package" "$archive" "$app_archive" "$out/"
ls -lh "$out/拾影-$version"*
