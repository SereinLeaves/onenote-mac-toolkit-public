#!/bin/sh
set -eu
cd "$(dirname "$0")"

mkdir -p build
stage=$(mktemp -d "$PWD/build/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/OneNote 工具箱.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
/usr/bin/swiftc -O -module-cache-path "$PWD/build/module-cache" Sources/*.swift -o "$app/Contents/MacOS/OneNoteToolkit"
# 优先用固定身份签名（辅助功能授权跨重建保持有效）；证书缺失时回退 ad-hoc。
if /usr/bin/codesign --verify --strict build/certs/dev.crt >/dev/null 2>&1 || \
   security find-identity -v -p codesigning 2>/dev/null | grep -q "OneNote Toolkit Developer"; then
    /usr/bin/codesign --force --sign "OneNote Toolkit Developer" "$app"
else
    /usr/bin/codesign --force --sign - "$app"
fi
destination="$PWD/build/OneNote 工具箱.app"
if [ -e "$destination" ]; then
    mv "$destination" "$stage/previous.app"
fi
mv "$app" "$destination"
printf '%s\n' "$destination"
