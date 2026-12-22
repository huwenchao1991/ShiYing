#!/bin/bash
# Simulate the next release in a disposable directory. Never launch the copies.
set -euo pipefail
app="${1:?请指定已签名的拾影应用路径}"
scripts=$(dirname "$0")
work=$(mktemp -d "$scripts/output/ShiYingBuild/upgrade.XXXXXXXX")
trap 'rm -r "$work"' EXIT
next="$work/拾影.app"
ditto "$app" "$next"
plist="$next/Contents/Info.plist"
version=$(plutil -extract CFBundleVersion raw "$plist")
plutil -replace CFBundleVersion -string "$((version + 1))" "$plist"
"$scripts/ai_shiying_sign.sh" sign "$next"
cdhash() {
    codesign -d --arch "$1" --verbose=3 "$2" 2>&1 | sed -n 's/^CDHash=//p'
}
for arch in arm64 x86_64; do
    original=$(cdhash "$arch" "$app")
    newer=$(cdhash "$arch" "$next")
    [[ -n "$original" && -n "$newer" && "$original" != "$newer" ]]
    echo "$arch 模拟更新，已确认代码哈希改变。"
done
"$scripts/ai_shiying_check_upgrade.sh" "$next" "$app"
# Negative control, only on the disposable copy.
codesign --force --sign - --identifier local.hu.ShiYing "$next"
codesign --verify --strict --all-architectures "$next"
for pair in forward reverse; do
    if [[ "$pair" == forward ]]; then
        set -- "$next" "$app"
    else
        set -- "$app" "$next"
    fi
    if "$scripts/ai_shiying_check_upgrade.sh" "$1" "$2" > "$work/reject.log" 2>&1; then
        echo '未拦截临时签名，已停止打包。' >&2
        exit 1
    fi
    grep -q '签名无效或签名身份不符' "$work/reject.log"
done
echo '临时签名的更新和来源不匹配的旧版本均已拦截。'
