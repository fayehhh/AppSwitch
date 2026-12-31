#!/bin/bash
# Developer target only. No installation, launchctl calls or sudo.
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/软件管理.app"
out="$PWD/build/helper"
mkdir -p "$out"
name=local.community.AppSwitch.helper
hash=$(/usr/bin/codesign -dvvv "$app" 2>&1 | sed -n 's/^CDHash=//p')
[[ "$hash" =~ ^[0-9a-f]{40}$ ]]
req="identifier \"local.community.AppSwitch\" and cdhash H\"$hash\""
/usr/bin/codesign -v -R="$req" "$app"
printf '#define LOCAL_UID %s\n#define CLIENT_REQUIREMENT "%s"\n' "$(id -u)" "$(echo "$req" | sed 's/"/\\"/g')" > "$out/pin.h"
xcrun clang -fobjc-arc -fblocks -O2 -Wall -target arm64-apple-macosx14.0 \
    -I "$out" -framework Foundation helper/service.m -o "$out/$name"
/usr/bin/codesign --force --options runtime --identifier "$name" --sign - "$out/$name"
/usr/bin/codesign --verify --strict "$out/$name"
echo "仅完成编译，未安装或启动辅助服务。" 
