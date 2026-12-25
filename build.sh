#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="OfflineCopy"
VERSION="1.0.0"
BUILD_NUMBER="1"
BUNDLE_ID="com.offlinemactools.offlinecopy"

echo "==> Running automated synthetic test suites..."
for check in PrivacyChecks CoreChecks StoreChecks; do
    swift run "$check"
done

echo "==> Building release binary ($APP_NAME $VERSION)..."
swift build -c release --product "$APP_NAME"
bin=$(swift build -c release --show-bin-path)

mkdir -p dist ../marketing
stage=$(mktemp -d dist/.build.XXXXXX)
trap 'rm -rf "$stage"' EXIT

app="$stage/$APP_NAME.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp -f "$bin/$APP_NAME" "$contents/MacOS/$APP_NAME"

echo "==> Generating app icon..."
swift Tools/Icon.swift "$contents/Resources/AppIcon.icns" "../marketing/offlinecopy-icon-512.png"

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright 2026 Offline Mac Tools</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>OfflineCopy only reads the screen when you explicitly choose Search Full Screen. No audio or video is recorded.</string>
</dict>
</plist>
PLIST
plutil -lint "$contents/Info.plist"

echo "==> Enforcing Zero-Permission & Zero-Network binary gates..."
BINARY="$contents/MacOS/$APP_NAME"

if nm -u "$BINARY" | grep -E '_(CG(Preflight|Request)PostEventAccess|CGEvent(CreateKeyboardEvent|Post)|AXIsProcessTrusted)'; then
    echo "FAIL: Accessibility or synthetic keystroke injection symbol found!" >&2
    exit 1
fi

if nm -u "$BINARY" | grep -F 'addGlobalMonitorForEvents'; then
    echo "FAIL: Global event monitor symbol found!" >&2
    exit 1
fi

if nm -u "$BINARY" | grep -E '_SecItem(CopyMatching|Add|Update|Delete)'; then
    echo "FAIL: Unexpected Keychain symbol found!" >&2
    exit 1
fi

if nm -u "$BINARY" | grep -E '(NSURLSession|CFNetwork|CFHTTPMessage|SCContentSharingPicker)'; then
    echo "FAIL: Unexpected network or window-picker symbol found!" >&2
    exit 1
fi

if strings "$BINARY" "$contents/Info.plist" | grep -E '/Users/' | grep -v '/Users/example'; then
    echo "FAIL: Local user path leaked into binary or Info.plist!" >&2
    exit 1
fi

if [[ -n "${FORBIDDEN_STRINGS_REGEX:-}" ]] && strings "$BINARY" "$contents/Info.plist" | grep -iE "$FORBIDDEN_STRINGS_REGEX"; then
    echo "FAIL: Forbidden string matched in binary or Info.plist!" >&2
    exit 1
fi

if ! otool -l "$BINARY" | grep -A 3 LC_BUILD_VERSION | grep -q 'minos 14.0'; then
    echo "FAIL: Deployment target is not minos 14.0!" >&2
    exit 1
fi

echo "==> Signing $APP_NAME.app..."
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp --entitlements OfflineCopy.entitlements "$app"
else
    codesign --force --sign "-" --timestamp=none "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"

if [[ -e "dist/$APP_NAME.app" ]]; then
    mv -f "dist/$APP_NAME.app" "$stage/$APP_NAME.previous"
fi
mv -f "$stage/$APP_NAME.app" "dist/$APP_NAME.app"
echo "==> Built $PWD/dist/$APP_NAME.app (Zero-Accessibility, Zero-Input-Monitoring, Zero-Network verified)"
