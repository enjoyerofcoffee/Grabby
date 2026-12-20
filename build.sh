#!/bin/bash
# Builds Grabby.app (needs Xcode command line tools: xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"
APP=Grabby.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O Sources/main.swift -o "$APP/Contents/MacOS/Grabby" \
  -framework Cocoa -framework ApplicationServices -framework ServiceManagement

# App icon: Resources/AppIcon.png (1024x1024) -> AppIcon.icns
if [ -f Resources/AppIcon.png ]; then
  mkdir -p "$APP/Contents/Resources" AppIcon.iconset
  for sz in 16 32 128 256 512; do
    sips -z $sz $sz Resources/AppIcon.png --out AppIcon.iconset/icon_${sz}x${sz}.png >/dev/null
    sips -z $((sz*2)) $((sz*2)) Resources/AppIcon.png --out AppIcon.iconset/icon_${sz}x${sz}@2x.png >/dev/null
  done
  iconutil -c icns AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf AppIcon.iconset
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Grabby</string>
  <key>CFBundleIdentifier</key><string>local.grabby</string>
  <key>CFBundleExecutable</key><string>Grabby</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP. Run: open $APP  (then grant Accessibility access)"
