#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ARCHIVE_PATH="$DIST_DIR/dvScanner.xcarchive"
EXPORT_DIR="$DIST_DIR/export"
APP_PATH="$EXPORT_DIR/dvScanner.app"

VERSION="${VERSION:-1.0.0}"
TEAM_ID="${TEAM_ID:-CYBU2TR6YZ}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Anton Vlasov (CYBU2TR6YZ)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-dvScanner-notary}"
ZIP_PATH="$DIST_DIR/dvScanner-${VERSION}-macOS.zip"
DMG_PATH="$DIST_DIR/dvScanner-${VERSION}-macOS.dmg"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

echo "==> Building Release archive (universal arm64 + x86_64)..."
xcodebuild \
  -project "$ROOT_DIR/dvScanner.xcodeproj" \
  -scheme dvScanner \
  -configuration Release \
  -archivePath "$ARCHIVE_PATH" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
  ENABLE_HARDENED_RUNTIME=YES \
  archive

mkdir -p "$EXPORT_DIR"
ditto "$ARCHIVE_PATH/Products/Applications/dvScanner.app" "$APP_PATH"

echo "==> Re-signing with Developer ID Application + Hardened Runtime..."
codesign --force --deep --options runtime --timestamp \
  --entitlements "$ROOT_DIR/dvScanner/dvScanner.entitlements" \
  --sign "$SIGN_IDENTITY" \
  "$APP_PATH"

codesign --verify --deep --strict --verbose=2 "$APP_PATH"

echo "==> Creating ZIP for notarization..."
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

echo "==> Submitting to Apple Notary Service (profile: $NOTARY_PROFILE)..."
xcrun notarytool submit "$ZIP_PATH" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait

echo "==> Stapling notarization ticket to dvScanner.app..."
xcrun stapler staple "$APP_PATH"

echo "==> Re-creating stapled ZIP and DMG..."
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

DMG_STAGE="$DIST_DIR/dmg-stage"
mkdir -p "$DMG_STAGE"
ditto "$APP_PATH" "$DMG_STAGE/dvScanner.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "dvScanner" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_STAGE"

codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG_PATH"

echo "==> Verifying Gatekeeper acceptance..."
spctl --assess --type execute --verbose=4 "$APP_PATH"

echo ""
echo "Done!"
echo "  ZIP: $ZIP_PATH"
echo "  DMG: $DMG_PATH"
