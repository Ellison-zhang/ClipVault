#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build-release"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/ClipVault.app"
SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"

if [[ "$ARCH" != "arm64" && "$ARCH" != "x86_64" ]]; then
  echo "Unsupported architecture: $ARCH" >&2
  exit 1
fi

echo "==> Cleaning build workspace..."
rm -rf "$BUILD_DIR" "$APP_BUNDLE"
mkdir -p "$BUILD_DIR" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "==> Building ClipVaultCore ($ARCH)..."
xcrun swiftc \
  -O \
  -swift-version 5 \
  -parse-as-library \
  -module-name ClipVaultCore \
  -emit-module \
  -emit-module-path "$BUILD_DIR/ClipVaultCore.swiftmodule" \
  -emit-library -static \
  -o "$BUILD_DIR/libClipVaultCore.a" \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macosx14.0" \
  "$ROOT_DIR"/Sources/ClipVaultCore/*.swift

echo "==> Running ClipVaultCoreTests..."
xcrun swiftc \
  -swift-version 5 \
  -I "$BUILD_DIR" \
  -L "$BUILD_DIR" \
  -lClipVaultCore \
  -lsqlite3 \
  -framework AppKit \
  -framework Carbon \
  -framework ApplicationServices \
  -framework CryptoKit \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macosx14.0" \
  -o "$BUILD_DIR/ClipVaultCoreTests" \
  "$ROOT_DIR/Tests/ClipVaultCoreTests/main.swift"

"$BUILD_DIR/ClipVaultCoreTests"

echo "==> Building ClipVault app binary ($ARCH)..."
xcrun swiftc \
  -O \
  -swift-version 5 \
  -parse-as-library \
  -I "$BUILD_DIR" \
  -L "$BUILD_DIR" \
  -lClipVaultCore \
  -lsqlite3 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -framework Carbon \
  -framework ApplicationServices \
  -framework CryptoKit \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macosx14.0" \
  -o "$APP_BUNDLE/Contents/MacOS/ClipVault" \
  "$ROOT_DIR"/Sources/ClipVault/*.swift

echo "==> Generating AppIcon.icns..."
xcrun swift "$ROOT_DIR/scripts/generate_icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Writing Info.plist..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>ClipVault</string>
    <key>CFBundleExecutable</key>
    <string>ClipVault</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ellison.clipvault</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ClipVault</string>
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
</dict>
</plist>
PLIST

plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "==> Signing ClipVault.app (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built successfully: $APP_BUNDLE"
ls -lh "$APP_BUNDLE/Contents/MacOS/ClipVault"
