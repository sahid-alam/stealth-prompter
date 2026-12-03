#!/bin/sh
# Builds Prompter.app next to this script. Double-click it, or drag it into /Applications.
set -e
cd "$(dirname "$0")"
APP=Prompter.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O Prompter.swift -o "$APP/Contents/MacOS/Prompter"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Prompter</string>
  <key>CFBundleIdentifier</key><string>local.prompter</string>
  <key>CFBundleExecutable</key><string>Prompter</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Voice follow listens to you to scroll the script as you speak.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Voice follow turns your speech into words to find your place in the script.</string>
</dict></plist>
EOF
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
