#!/bin/bash
# Sign App/build/Gapbar.app for distribution, zip it, notarize with Apple,
# and staple the ticket. Run App/make-app.sh first.
#
# Usage:
#   bash /path/to/gapbar/App/sign-notarize.sh --dry-run
#       Ad-hoc signing + zip + deep verify. No Developer ID, no network.
#       Exercises the exact signing order used for real releases.
#   bash /path/to/gapbar/App/sign-notarize.sh
#       Developer ID signing + notarytool submit --wait + stapler + spctl.
#
# Prerequisites for real mode (both one-time, on the release machine):
#   1. A "Developer ID Application" certificate in the login keychain —
#      Xcode → Settings → Accounts → Manage Certificates → + → Developer ID
#      Application. Verify with: security find-identity -v -p codesigning
#   2. notarytool credentials stored under the profile below. Run this in
#      YOUR OWN terminal — the app-specific password (from
#      https://appleid.apple.com → Sign-In and Security → App-Specific
#      Passwords) must not pass through scripts or AI sessions:
#        xcrun notarytool store-credentials gapbar --apple-id <apple-id> --team-id <team-id>
#
# Environment overrides:
#   SIGN_IDENTITY   certificate name (default: first "Developer ID Application")
#   NOTARY_PROFILE  keychain profile for notarytool (default: gapbar)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$REPO/App/build/Gapbar.app"
BUILD="$REPO/App/build"
NOTARY_PROFILE="${NOTARY_PROFILE:-gapbar}"

DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

[ -d "$APP" ] || { echo "error: $APP not found — run App/make-app.sh first" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="$BUILD/Gapbar-$VERSION.zip"

if [ "$DRY_RUN" -eq 1 ]; then
    SIGN_IDENTITY="-"
    echo "== dry run: ad-hoc signing, no Developer ID, no notarization =="
else
    if [ -z "${SIGN_IDENTITY:-}" ]; then
        SIGN_IDENTITY="$(security find-identity -v -p codesigning \
            | grep -m1 "Developer ID Application" \
            | sed 's/.*"\(.*\)".*/\1/')" || true
    fi
    if [ -z "${SIGN_IDENTITY:-}" ]; then
        echo "error: no 'Developer ID Application' identity found." >&2
        echo "       Create one: Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application" >&2
        echo "       If the cert exists (security find-certificate -c \"Developer ID\") but is not" >&2
        echo "       listed here, Apple's intermediate CA is missing on this machine — install it:" >&2
        echo "       curl -fsSL -o /tmp/DeveloperIDG2CA.cer https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer" >&2
        echo '       security import /tmp/DeveloperIDG2CA.cer -k "$HOME/Library/Keychains/login.keychain-db"' >&2
        exit 1
    fi
    echo "== signing with: $SIGN_IDENTITY =="
fi

sign_one() {
    codesign --force --sign "$SIGN_IDENTITY" --options runtime "$@"
}

# --- Sparkle.framework, innermost components first -------------------------
# Never use --deep: it corrupts the XPC services' signatures and produces
# "Failed to gain authorization required to update target" at update time.
# Order per Sparkle 2 + the steipete.me 2025 write-up: XPC services →
# Autoupdate tool → Updater.app (legacy fallback) → framework → main app.
FW="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$FW" ] || { echo "error: $FW missing — re-run App/make-app.sh" >&2; exit 1; }

sign_one "$FW/Versions/B/XPCServices/Installer.xpc" --preserve-metadata=entitlements
sign_one "$FW/Versions/B/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
sign_one "$FW/Versions/B/Autoupdate"
[ -d "$FW/Versions/B/Updater.app" ] && sign_one "$FW/Versions/B/Updater.app"
sign_one "$FW"

# --- Main bundle last -------------------------------------------------------
sign_one "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

# --- Zip for notarization (pre-staple) --------------------------------------
# ditto preserves symlinks and xattrs; Finder's Archive Utility can drop them.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "zip (pre-notarization): $ZIP"

if [ "$DRY_RUN" -eq 1 ]; then
    echo "== dry run complete. Real-mode steps skipped: =="
    echo "   xcrun notarytool submit \"$ZIP\" --keychain-profile $NOTARY_PROFILE --wait"
    echo "   xcrun stapler staple \"$APP\""
    echo "   Re-zip after stapling"
    echo "   spctl -a -vvv -t exec \"$APP\""
    exit 0
fi

# --- Notarize, staple -------------------------------------------------------
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"

# --- Re-zip AFTER stapling --------------------------------------------------
# The staple ticket must be inside the published zip. If we ship the pre-staple
# zip, users only pass Gatekeeper online (Apple's servers must be reachable to
# fetch the ticket); offline users hit a warning. Re-zip now, validate that the
# ticket survived, then spctl.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "zip (stapled, for release): $ZIP"

# Validate the ticket is in the zip.
VERIFY_DIR="$(mktemp -d)"
ditto -x -k "$ZIP" "$VERIFY_DIR"
xcrun stapler validate "$VERIFY_DIR/Gapbar.app"
rm -rf "$VERIFY_DIR"

spctl -a -vvv -t exec "$APP"

echo "signed + notarized + stapled: $APP"
echo "Next: upload $ZIP to the release host and run generate_appcast (issue #6)."