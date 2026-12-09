#!/bin/bash
# Compile tools/probe-assessment-mode.swift into a minimal .app bundle and
# run it. Run this only while you are at the machine and watching the screen:
# the probe activates a menu-bar assertion (the menu bar may go empty for the
# hold) and shows a floating countdown banner telling you when to look.
#
# Why a bundle: the swift-frontend interpreted run crashed (exit 139) in a
# BoardServices XPC reply block right after activate returned — hypothesis:
# the assertion's XPC session wants a real bundle identity and native code.
# This script compiles the probe natively and launches it from a minimal
# ad-hoc-signed bundle. The probe writes a timestamped log to
# /tmp/gapbar-assessment.log so a crashed run is still reconstructable.
#
# Usage: bash /path/to/gapbar/tools/make-probe-app.sh [seconds]
# (default hold 20 s; runs in the foreground)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="/tmp/gapbar-probe.app"
SECS="${1:-20}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# swiftc only accepts top-level executable code in a file named main.swift,
# so stage a copy under that name.
cp "$REPO/tools/probe-assessment-mode.swift" "$APP/main.swift"
swiftc -O -o "$APP/Contents/MacOS/gapbar-probe" "$APP/main.swift"
rm "$APP/main.swift"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>ch.ravana.gapbar.probe</string>
    <key>CFBundleName</key>
    <string>Gapbar Assessment Probe</string>
    <key>CFBundleExecutable</key>
    <string>gapbar-probe</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.0.1</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "built + signed $APP — activating for $SECS s; watch the banner"
"$APP/Contents/MacOS/gapbar-probe" activate "$SECS"