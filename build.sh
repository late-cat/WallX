#!/bin/zsh
# Builds WallX.app with the Swift command-line tools (no Xcode needed).  usage: ./build.sh
set -e
cd "$(dirname "$0")"
APP=build/WallX.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 Sources/*.swift -o "$APP/Contents/MacOS/WallX" 2>&1 | grep -E "error|warning: unre|warning: var" -A3 || true
[ -x "$APP/Contents/MacOS/WallX" ] || { echo "build failed"; exit 1; }
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>WallX</string>
  <key>CFBundleDisplayName</key><string>WallX</string>
  <key>CFBundleIdentifier</key><string>com.latecat.wallx</string>
  <key>CFBundleExecutable</key><string>WallX</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Each build carries its date and time, shown in About, so it is clear which download is installed.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y%m%d.%H%M)" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
touch "$APP"
echo "built $APP"
