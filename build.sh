#!/bin/bash
# 一键构建「音频守卫.app」（需要 macOS 自带的 swiftc / iconutil / codesign）
set -euo pipefail
cd "$(dirname "$0")"

APP="音频守卫.app"
ZIP="AudioGuard-macOS.zip"

rm -rf "$APP" build
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

# ---- 并行：编译与图标生成互不依赖，同时跑 ----
# 图标脚本只依赖 AppKit，与主程序编译无先后关系，并行可以省掉这段串行等待。

echo "==> 编译 Swift 源码（并行生成图标）"

# 编译参数说明：
#   -O                          发布构建用优化级别
#   -whole-module-optimization  整模块优化：跨文件内联，比默认增量编译快且产物更小
#   -num-threads                编译本身是单核瓶颈，给足线程让前端并行
swiftc -O -swift-version 5 \
  -whole-module-optimization \
  -num-threads "$(sysctl -n hw.ncpu 2>/dev/null || echo 4)" \
  -framework AppKit -framework CoreAudio -framework UserNotifications -framework ServiceManagement -framework SwiftUI \
  Sources/*.swift -o "$APP/Contents/MacOS/AudioGuard" &
BUILD_PID=$!

swift scripts/make_icon.swift build/AppIcon.iconset >/dev/null &
ICON_PID=$!

# 等两个并行任务都结束；任一失败立即退出
wait $BUILD_PID
wait $ICON_PID

echo "==> 打包应用图标"
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> 复制资源文件"
cp Resources/donate_qr.jpg "$APP/Contents/Resources/donate_qr.jpg"
cp Info.plist "$APP/Contents/Info.plist"

echo "==> 本地签名（ad-hoc）"
codesign --force --sign - --timestamp=none "$APP" 2>/dev/null

rm -rf build

echo "==> 打包 zip（zip 用英文文件名，兼容各平台下载）"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" > "$ZIP.sha256"

echo "完成：$(pwd)/$APP"
echo "压缩包：$(pwd)/$ZIP"
