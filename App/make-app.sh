#!/bin/bash
# Assemble App/build/Gapbar.app from the SPM-built GapbarApp executable.
# M1 signing is ad-hoc (no Developer ID yet — that is M2). The Xcode app
# target for archiving/notarization lands in M2; this script keeps M1
# buildable with plain `swift build` and no pbxproj to maintain.
set -euo pipefail

REPO="/path/to/gapbar"
SCRATCH="/tmp/gapbar-scratch"
APP="$REPO/App/build/Gapbar.app"

swift build -c release --product GapbarApp --scratch-path "$SCRATCH"
BIN_PATH="$(swift build -c release --product GapbarApp --scratch-path "$SCRATCH" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/GapbarApp" "$APP/Contents/MacOS/Gapbar"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Gapbar</string>
    <key>CFBundleIdentifier</key>
    <string>ch.ravana.gapbar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Gapbar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>MIT — Copyright (c) 2026 Sandro Bolliger</string>
</dict>
</plist>
PLIST

codesign --force --sign - --options runtime "$APP"
codesign --verify --verbose "$APP"
echo "built: $APP"