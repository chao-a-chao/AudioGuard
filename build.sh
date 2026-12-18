#!/bin/bash
# 一键构建「音频守卫.app」（需要 macOS 自带的 swiftc / iconutil / codesign）
set -euo pipefail
cd "$(dirname "$0")"

APP="音频守卫.app"

rm -rf "$APP" build
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift 源码"
swiftc -O -swift-version 5 \
  -framework AppKit -framework CoreAudio -framework UserNotifications -framework ServiceManagement -framework SwiftUI \
  Sources/*.swift -o "$APP/Contents/MacOS/AudioGuard"

echo "==> 生成应用图标"
swift scripts/make_icon.swift build/AppIcon.iconset >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> 复制资源文件"
cp Resources/donate_qr.jpg "$APP/Contents/Resources/donate_qr.jpg"

cp Info.plist "$APP/Contents/Info.plist"

echo "==> 本地签名（ad-hoc）"
codesign --force --sign - --timestamp=none "$APP"

rm -rf build

echo "==> 打包 zip（zip 用英文文件名，兼容各平台下载）"
ZIP="AudioGuard-macOS.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" > "$ZIP.sha256"

echo "完成：$(pwd)/$APP"
echo "压缩包：$(pwd)/$ZIP"
