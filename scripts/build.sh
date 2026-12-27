#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/release .build/module-cache
swiftc -O -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" -module-cache-path .build/module-cache -framework AppKit -framework SwiftUI -framework IOKit -framework QuartzCore -framework ScriptingBridge -framework EventKit -framework AVFoundation Sources/FocusPanel/*.swift -o .build/release/FocusPanel
APP="$PWD/Focus Panel.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/FocusPanel "$APP/Contents/MacOS/FocusPanel"
cp Resources/FocusPanel.icns "$APP/Contents/Resources/FocusPanel.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FocusPanel</string>
<key>CFBundleIconFile</key><string>FocusPanel.icns</string>
<key>CFBundleIdentifier</key><string>local.personal.Perch</string>
<key>CFBundleName</key><string>Focus Panel</string>
<key>CFBundleDisplayName</key><string>Focus Panel</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.8.0</string>
<key>CFBundleVersion</key><string>54</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppleEventsUsageDescription</key><string>Show the current Apple Music track and let you control playback, favorite songs, and add songs to your library when you click those controls.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Show your upcoming calendar events in the island. The app does not create, edit, or delete events.</string>
<key>NSCameraUsageDescription</key><string>Show a live mirrored preview so you can quickly check your appearance. No photos or video are recorded.</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
# Sign outside File Provider storage, which can re-add FinderInfo during signing.
sign_stage=$(mktemp -d /private/tmp/focus-panel-sign.XXXXXX)
trap 'rm -rf "$sign_stage"' EXIT
ditto --norsrc --noextattr "$APP" "$sign_stage/Focus Panel.app"
codesign --force --sign - "$sign_stage/Focus Panel.app"
codesign --verify "$sign_stage/Focus Panel.app"
ditto --norsrc --noextattr "$sign_stage/Focus Panel.app" "$APP"
echo "Built $APP"
