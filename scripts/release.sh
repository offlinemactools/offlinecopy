#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="OfflineCopy"
VERSION="1.0.0"
IDENTITY="${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application certificate}"
NOTARY_PROFILE="${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile}"
DMG="dist/${APP_NAME}-${VERSION}-arm64.dmg"
ZIP="dist/${APP_NAME}-${VERSION}-arm64.zip"

echo "==> 1. Building and Developer ID signing ${APP_NAME}.app..."
SIGN_IDENTITY="$IDENTITY" ./build.sh

echo "==> 2. Notarizing & stapling ${APP_NAME}.app..."
rm -f "$ZIP" "$DMG"
/usr/bin/ditto -c -k --keepParent "dist/${APP_NAME}.app" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "dist/${APP_NAME}.app"
xcrun stapler validate "dist/${APP_NAME}.app"
rm -f "$ZIP"

echo "==> 3. Rendering Retina @1x/@2x DMG background..."
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [[ ! -x "$CHROME" ]]; then
    echo "Google Chrome not found for SVG->PNG rendering" >&2
    exit 1
fi
BG_URL="file://${PWD}/Resources/dmg-background.svg"
"$CHROME" --headless=new --disable-gpu --hide-scrollbars --window-size=640,400 --force-device-scale-factor=1 --screenshot=/tmp/offlinecopy-dmg-1x.png "$BG_URL" >/dev/null 2>&1
"$CHROME" --headless=new --disable-gpu --hide-scrollbars --window-size=640,400 --force-device-scale-factor=2 --screenshot=/tmp/offlinecopy-dmg-2x.png "$BG_URL" >/dev/null 2>&1
/usr/bin/tiffutil -cathidpicheck /tmp/offlinecopy-dmg-1x.png /tmp/offlinecopy-dmg-2x.png -out Resources/dmg-background.tiff

echo "==> 4. Building stylized headless Retina DMG with dmgbuild..."
if [[ ! -x /tmp/dmgbuild-venv/bin/dmgbuild ]]; then
    /opt/homebrew/bin/python3 -I -m venv /tmp/dmgbuild-venv
    /tmp/dmgbuild-venv/bin/pip install --quiet dmgbuild
fi
/tmp/dmgbuild-venv/bin/dmgbuild -s scripts/dmg_settings.py \
    -D app="dist/${APP_NAME}.app" \
    -D background="Resources/dmg-background.tiff" \
    -D icon="dist/${APP_NAME}.app/Contents/Resources/AppIcon.icns" \
    "$APP_NAME" "$DMG"

echo "==> 5. Signing, notarizing, stapling & Gatekeeper-verifying DMG..."
/usr/bin/codesign --force --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "==> 6. Gatekeeper assessment (app + DMG)..."
/usr/sbin/spctl --assess --type execute --verbose=4 "dist/${APP_NAME}.app"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG"

echo "==> 7. Release artifact checksums:"
ls -lh "$DMG"
shasum -a 256 "$DMG"
