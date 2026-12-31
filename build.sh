#!/bin/bash
# Build locally with Apple Command Line Tools. Does not install or start a service.
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo '请在 Apple 芯片 Mac 的原生终端中构建。' >&2
    exit 1
fi
out="$PWD/build"
mkdir -p "$out/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$out/ModuleCache"
stage=$(mktemp -d "$out/compile.XXXXXXXX")
app="$stage/软件管理.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
target=arm64-apple-macosx14.0
xcrun clang -fobjc-arc -fblocks -O2 -target "$target" -c client/Bridge.m -o "$out/Bridge.o"
xcrun swiftc -swift-version 5 -target "$target" -import-objc-header client/Bridge.h \
    client/*.swift "$out/Bridge.o" -o "$app/Contents/MacOS/AppSwitch"
cp client/Info.plist "$app/Contents/Info.plist"
cp client/Stack.icns "$app/Contents/Resources/"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --options runtime --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
if [[ -e "$out/软件管理.app" || -L "$out/软件管理.app" ]]; then
    previous=$(mktemp -d "$out/previous.XXXXXXXX")
    mv "$out/软件管理.app" "$previous/"
    echo "上次构建已保留在 $previous"
fi
mv "$app" "$out/"
rmdir "$stage"
echo "构建完成  $out/软件管理.app"
