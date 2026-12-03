#!/bin/sh
# Builds mac/build/Stealth Prompter.app (universal, macOS 14+).
#   ./mac/build.sh             build the app
#   ./mac/build.sh --release   also write dist/StealthPrompter-macOS-<version>.zip
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MAC="$ROOT/mac"
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
NAME="Stealth Prompter"
EXE=StealthPrompter
BUNDLE_ID=io.github.sahid-alam.stealthprompter
BUILD="$MAC/build"
APP="$BUILD/$NAME.app"

rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD/tmp"

# One slice per architecture, then merged. -swift-version 5: the code is not Swift 6 concurrency-clean.
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" "$MAC"/Sources/*.swift -o "$BUILD/tmp/$EXE-$arch"
done
lipo -create "$BUILD/tmp/$EXE-arm64" "$BUILD/tmp/$EXE-x86_64" -output "$APP/Contents/MacOS/$EXE"

# Icon: drawn by code, packed with iconutil.
swiftc -O "$MAC/tools/make-icon.swift" -o "$BUILD/tmp/make-icon"
"$BUILD/tmp/make-icon" "$BUILD/tmp/AppIcon.iconset"
iconutil -c icns "$BUILD/tmp/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Voice follow listens to you to scroll the script as you speak.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Voice follow turns your speech into words to find your place in the script.</string>
</dict></plist>
PLIST

rm -rf "$BUILD/tmp"
codesign --force --deep --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "--release" ]; then
    mkdir -p "$ROOT/dist"
    ZIP="$ROOT/dist/StealthPrompter-macOS-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
    echo "Wrote $ZIP"
fi
