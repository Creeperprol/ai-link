#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="AILinkMac"
APP_BUNDLE="$APP_ROOT/dist/${APP_NAME}.app"
BUILT_EXECUTABLE="$APP_ROOT/.build/release/AILinkMacApp"
ICON_FILE="$(mktemp -t AILinkAppIcon).icns"
trap 'rm -f "$ICON_FILE"' EXIT

cd "$APP_ROOT"
swift test
swift build -c release
swift Scripts/make-app-icon.swift "$ICON_FILE"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILT_EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/AILinkMacApp"
cp "$ICON_FILE" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if [ -d "$APP_ROOT/.build/release/AILinkMac_AILinkMacApp.bundle" ]; then
    cp -R "$APP_ROOT/.build/release/AILinkMac_AILinkMacApp.bundle" "$APP_BUNDLE/Contents/Resources/"
fi
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>LinkOffice</string>
    <key>CFBundleDisplayName</key><string>LinkOffice</string>
    <key>CFBundleIdentifier</key><string>local.ai-link.mac</string>
    <key>CFBundleExecutable</key><string>AILinkMacApp</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_BUNDLE"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/${APP_NAME}.app"
cp -R "$APP_BUNDLE" "$HOME/Applications/${APP_NAME}.app"
