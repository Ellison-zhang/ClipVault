#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/ClipVault.app"
ARCH="$(uname -m)"

# Build fresh release bundle (including tests + codesign verification)
"$ROOT_DIR/scripts/build_app.sh"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist")"
DMG_NAME="ClipVault-${VERSION}-${ARCH}.dmg"
ZIP_NAME="ClipVault-${VERSION}-${ARCH}.zip"
CHECKSUM_NAME="ClipVault-${VERSION}-checksums.txt"

DMG_PATH="$DIST_DIR/$DMG_NAME"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
CHECKSUM_PATH="$DIST_DIR/$CHECKSUM_NAME"

STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

echo "==> Preparing DMG staging folder..."
ditto "$APP_BUNDLE" "$STAGING_DIR/ClipVault.app"
ln -s /Applications "$STAGING_DIR/Applications"

cat > "$STAGING_DIR/安装说明.txt" <<'TXT'
ClipVault 安装说明
==================

1. 将 ClipVault.app 拖入右侧的 Applications（应用程序）文件夹。
2. 如从 GitHub 下载后首次打开提示“无法验证开发者”或“应用已损坏”，
   打开终端执行一次以下命令清除隔离标记即可：

   xattr -dr com.apple.quarantine /Applications/ClipVault.app

3. 如需按 Enter 自动粘贴到原应用，请在：
   系统设置 → 隐私与安全性 → 辅助功能
   中添加并勾选 ClipVault.app。

默认全局快捷键：⇧⌘V（可在偏好设置中自定义）
TXT

echo "==> Creating compressed DMG: $DMG_PATH..."
rm -f "$DMG_PATH" "$ZIP_PATH" "$CHECKSUM_PATH"
hdiutil create \
  -volname "ClipVault ${VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo "==> Verifying DMG integrity..."
hdiutil verify "$DMG_PATH"

# Optional signing & notarization when Developer ID Application + CLIPVAULT_NOTARY_PROFILE are configured
DEV_ID_HASH="${CLIPVAULT_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application:/ {print $2; exit}')}"
if [[ -n "$DEV_ID_HASH" ]]; then
  echo "==> Signing DMG with Developer ID Application..."
  codesign --force --timestamp --sign "$DEV_ID_HASH" "$DMG_PATH"
  if [[ -n "${CLIPVAULT_NOTARY_PROFILE:-}" ]]; then
    echo "==> Submitting DMG for Apple notarization (profile: $CLIPVAULT_NOTARY_PROFILE)..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$CLIPVAULT_NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
  fi
fi

echo "==> Creating ZIP archive: $ZIP_PATH..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> Writing SHA256 checksums: $CHECKSUM_PATH..."
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "$CHECKSUM_NAME"
)

echo "==> Packaging complete:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$CHECKSUM_PATH"
cat "$CHECKSUM_PATH"
