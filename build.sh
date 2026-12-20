#!/bin/bash
# Builds Grabby.app (needs Xcode command line tools: xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"
APP=Grabby.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O Sources/main.swift -o "$APP/Contents/MacOS/Grabby" \
  -framework Cocoa -framework ApplicationServices -framework ServiceManagement

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Grabby</string>
  <key>CFBundleIdentifier</key><string>local.grabby</string>
  <key>CFBundleExecutable</key><string>Grabby</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP. Run: open $APP  (then grant Accessibility access)"
