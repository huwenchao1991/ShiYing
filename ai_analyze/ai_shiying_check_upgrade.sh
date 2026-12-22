#!/bin/bash
# Read-only. Fail closed, except for the exact legacy release on this Mac.
set -euo pipefail
candidate="${1:?请指定待安装的拾影应用路径}"
installed="${2:-/Applications/拾影.app}"
signer="$(dirname "$0")/ai_shiying_sign.sh"
"$signer" verify "$candidate"
if [[ ! -e "$installed" ]]; then
    echo '首次安装，已核实拾影专用签名。'
    exit 0
fi
legacy='cdhash H"7e98396846631b22a9ee7512c77b9356d725ca57" or cdhash H"5de41940ff74600d95cbd8a6210fc3056331dab4"'
plist="$installed/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == local.hu.ShiYing ]] || exit 1
if [[ "$(plutil -extract CFBundleVersion raw "$plist")" == 3 &&
      "$(plutil -extract CFBundleShortVersionString raw "$plist")" == 1.2.0 ]] &&
   codesign --verify --strict --all-architectures -R "=$legacy" "$installed" 2>/dev/null; then
    echo '检测到已核实的 1.2.0 临时签名。首次改用固定签名需要重新确认录屏权限。'
    exit 0
fi
"$signer" verify "$installed"
requirement() {
    codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}
codesign --verify --strict --all-architectures -R "=$(requirement "$installed")" "$candidate"
codesign --verify --strict --all-architectures -R "=$(requirement "$candidate")" "$installed"
echo '两个版本的签名身份一致，双向验证通过。'
