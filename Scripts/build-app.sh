#!/bin/bash
set -e
cd "$(dirname "$0")/.."
BUILD_CONFIG="${1:-release}"
APP_BUNDLE="MDmaker.app"
APP_DIR="$APP_BUNDLE/Contents"

# 兼容仅安装 CommandLineTools 且 MacOSX27.sdk 缺失 SwiftUIMacros 插件的环境
SDK_FLAGS=()
if [ "$(xcode-select -p 2>/dev/null)" = "/Library/Developer/CommandLineTools" ] \
   && [ ! -f "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ] \
   && [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk" ]; then
    SDK_FLAGS=(--sdk "/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk")
fi

echo "🔨 正在编译 ($BUILD_CONFIG)..."
swift build -c "$BUILD_CONFIG" "${SDK_FLAGS[@]}"
BIN_DIR=$(swift build -c "$BUILD_CONFIG" "${SDK_FLAGS[@]}" --show-bin-path)

echo "📁 正在构建 .app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_DIR/MacOS"
mkdir -p "$APP_DIR/Resources"

cp "$BIN_DIR/MDmaker" "$APP_DIR/MacOS/MDmaker"
cp Info.plist "$APP_DIR/Info.plist"

# 拷贝离线高亮与资源包到标准 Contents/Resources（不再依赖硬编码 .build 路径）
cp Sources/MDmaker/Resources/highlight.min.js "$APP_DIR/Resources/highlight.min.js"
if [ -d "$BIN_DIR/MDmaker_MDmaker.bundle" ]; then
    cp -R "$BIN_DIR/MDmaker_MDmaker.bundle" "$APP_DIR/Resources/"
fi

echo "🎨 正在生成图标..."
swift Scripts/generate-icon.swift "$APP_DIR/Resources/AppIcon.iconset"
iconutil -c icns "$APP_DIR/Resources/AppIcon.iconset" -o "$APP_DIR/Resources/AppIcon.icns"
rm -rf "$APP_DIR/Resources/AppIcon.iconset"

echo "🔐 正在执行 ad-hoc 签名..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ MDmaker.app ($BUILD_CONFIG) 构建完成！"
echo "运行: open MDmaker.app"
