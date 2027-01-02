#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/澄影.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

echo "==> [1/4] Building ChengYing release binary..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/ChengYing"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> [2/4] Generating ChengYing AppIcon.icns..."
rm -rf "$APP_BUNDLE" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> [3/4] Assembling 澄影.app bundle & Info.plist..."
cp "$BIN_PATH" "$MACOS_DIR/ChengYing"
chmod +x "$MACOS_DIR/ChengYing"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>澄影</string>
    <key>CFBundleExecutable</key>
    <string>ChengYing</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.chengying.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>澄影</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>UIDesignRequiresCompatibility</key>
    <false/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>澄影需要“屏幕录制”权限以进行截图、滚动长截图、文字识别与屏幕录制。</string>
    <key>NSCameraUsageDescription</key>
    <string>澄影使用摄像头在录屏时叠加悬浮摄像头画面。</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>澄影使用麦克风在录屏时同步录制人声解说。</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>澄影使用 Apple Events 以支持 URL Scheme 自动化与访达桌面图标切换。</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>CFBundleURLName</key>
            <string>com.chengying.app.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>chengying</string>
            </array>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>chengying</string>
            </array>
            <key>CFBundleTypeName</key>
            <string>澄影可编辑工程</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.chengying.project</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
                <string>public.json</string>
            </array>
            <key>UTTypeDescription</key>
            <string>澄影可编辑标注工程</string>
            <key>UTTypeIdentifier</key>
            <string>com.chengying.project</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>chengying</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

plutil -lint "$CONTENTS/Info.plist"

echo "==> [4/4] Ad-hoc codesigning 澄影.app..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "✅ Built and signed: $APP_BUNDLE"
