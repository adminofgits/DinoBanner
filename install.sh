#!/bin/bash
# Build DinoBanner.app and install to ~/Applications.
# Launch from Spotlight ("DinoBanner") -- no auto-start, no daemon.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="DinoBanner"
APP_DIR="$HOME/Applications/$APP_NAME.app"
BUNDLE_ID="com.adminofgits.dinobanner"

# Remove any prior launchd agent from earlier installs
LEGACY_PLIST="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
if [ -f "$LEGACY_PLIST" ]; then
  echo "==> Removing legacy launchd agent"
  launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
  rm -f "$LEGACY_PLIST"
fi

echo "==> Building release binary"
swift build -c release

BIN=".build/release/$APP_NAME"
RES_DIR=".build/release/${APP_NAME}_${APP_NAME}.bundle"

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN" "$APP_DIR/Contents/MacOS/$APP_NAME"
if [ -d "$RES_DIR" ]; then
  cp -R "$RES_DIR" "$APP_DIR/Contents/Resources/"
fi

# Generate icon
ICONSET="$(mktemp -d)/icon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 64 128 256 512 1024; do
  sips -z "$size" "$size" "Sources/DinoBanner/dino_notice.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null 2>&1
done
cp "$ICONSET/icon_32x32.png"     "$ICONSET/icon_16x16@2x.png"
cp "$ICONSET/icon_64x64.png"     "$ICONSET/icon_32x32@2x.png"
cp "$ICONSET/icon_256x256.png"   "$ICONSET/icon_128x128@2x.png"
cp "$ICONSET/icon_512x512.png"   "$ICONSET/icon_256x256@2x.png"
cp "$ICONSET/icon_1024x1024.png" "$ICONSET/icon_512x512@2x.png"
iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

cat >"$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

echo
echo "Installed: $APP_DIR"
echo "Launch from Spotlight: type 'DinoBanner' and hit return."
echo "Look for the dino icon in your menu bar -- everything's there."
