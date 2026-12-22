#!/bin/bash
# Public pins only. Never provision a replacement identity during a build.
set -euo pipefail
mode="${1:?sign or verify}"
app="${2:?请指定拾影应用路径}"
identifier=local.hu.ShiYing
identity=6B58D6C31A7A8B5A771D9910AA1620DB8C29A19A
leaf_sha256=d8701b0335a3b04b193fdbc179059e1fcec615a3b67e01bab159e239871f640e
requirement='identifier "local.hu.ShiYing" and certificate leaf = H"6b58d6c31a7a8b5a771d9910aa1620db8c29a19a"'
fail() { echo "拾影签名检查失败，$1" >&2; exit 1; }
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "$identifier" ]] ||
    fail '应用标识不符。'
arches=$(lipo -archs "$app/Contents/MacOS/ShiYing")
[[ "$arches" == "arm64 x86_64" || "$arches" == "x86_64 arm64" ]] || fail '发行架构不符。'
case "$mode" in
    sign)
        /usr/bin/codesign --force --sign "$identity" --timestamp=none --identifier "$identifier" "$app" ||
            fail '请检查登录钥匙串中的拾影专用证书和私钥。禁止退回临时签名。' ;;
    verify) ;;
    *) exit 64 ;;
esac
/usr/bin/codesign --verify --strict --all-architectures -R "=$requirement" "$app" ||
    fail '签名无效或签名身份不符。'
build="$(dirname "$0")/output/ShiYingBuild"
mkdir -p "$build"
work=$(mktemp -d "$build/leaf.XXXXXXXX")
trap 'rm -r "$work"' EXIT
for arch in arm64 x86_64; do
    actual=$(/usr/bin/codesign -d --arch "$arch" -r- "$app" 2>&1 | sed -n 's/^designated => //p')
    [[ "$actual" == "$requirement" ]] || fail "$arch 的身份要求已改变。"
    /usr/bin/codesign -d --arch "$arch" --extract-certificates="$work/$arch-" "$app" 2>/dev/null
    digest=$(shasum -a 256 "$work/$arch-0" | awk '{print $1}')
    [[ "$digest" == "$leaf_sha256" ]] || fail "$arch 的签名证书不符。"
done
