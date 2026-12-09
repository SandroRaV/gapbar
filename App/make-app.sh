#!/bin/bash
# Assemble App/build/Gapbar.app from the SPM-built GapbarApp executable.
# M1 signing is ad-hoc (no Developer ID yet — that is M2). The Xcode app
# target for archiving/notarization lands in M2; this script keeps M1
# buildable with plain `swift build` and no pbxproj to maintain.
set -euo pipefail

# Repo root derived from the script's location (works locally and on CI).
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"   # swift build resolves the package from the working directory
SCRATCH="${SCRATCH:-/tmp/gapbar-scratch}"
APP="$REPO/App/build/Gapbar.app"

swift build -c release --product GapbarApp --scratch-path "$SCRATCH"
BIN_PATH="$(swift build -c release --product GapbarApp --scratch-path "$SCRATCH" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_PATH/GapbarApp" "$APP/Contents/MacOS/Gapbar"

# Embed Sparkle.framework (SPM binary target unpacked into the scratch dir).
# The executable links it via @rpath (@executable_path/../Frameworks, set in
# Package.swift linkerSettings); the bundle must carry the framework itself.
SPARKLE_FW="$(find "$SCRATCH" -type d -name Sparkle.framework -path "*$(uname -m)*" | head -1)"
if [ -z "$SPARKLE_FW" ]; then
    echo "error: Sparkle.framework not found under $SCRATCH — did the build resolve the Sparkle package?" >&2
    exit 1
fi
cp -R "$SPARKLE_FW" "$APP/Contents/Frameworks/"
# Innermost first: frameworks get signed before the bundle that contains them.
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$APP/Contents/Frameworks/Sparkle.framework"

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
    <!-- Sparkle: feed is appcast.xml on the mirror repo's main branch
         (raw.githubusercontent — stable URL, updated per release);
         automatic checks off until the first signed release exists.
         SUPublicEDKey from `generate_keys` 2026-12-09; the private half
         lives in the release machine's keychain, never in this repo
         (issue #6). -->
    <key>SUFeedURL</key>
    <string>https://raw.githubusercontent.com/SandroRaV/gapbar/main/appcast.xml</string>
    <key>SUEnableAutomaticChecks</key>
    <false/>
    <key>SUPublicEDKey</key>
    <string>ELAyqvKP4HW25QiLjSdR8KVnFZUeAlX/TBAv9GRQhTw=</string>
</dict>
</plist>
PLIST

codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$APP"
codesign --verify --verbose "$APP"
echo "built: $APP"