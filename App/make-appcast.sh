#!/bin/bash
# Generate appcast.xml for a release and stage it for the mirror repo.
#
# Usage: bash /path/to/gapbar/App/make-appcast.sh v0.1.0
#
# What it does:
#   - collects App/build/Gapbar-<version>.zip (plus optional release notes
#     App/release-notes/Gapbar-<version>.md, same basename) into a staging dir
#   - runs Sparkle's generate_appcast with --download-url-prefix pointing at
#     the GitHub release for <tag>; the item is signed with the EdDSA private
#     key in this machine's keychain (generate_keys, 2026-12-09)
#   - copies the result to <repo>/appcast.xml — commit and push it to the
#     mirror's main branch; that's what SUFeedURL (raw.githubusercontent) serves
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:?usage: make-appcast.sh <tag e.g. v0.1.0>}"
MIRROR="SandroRaV/gapbar"
PREFIX="https://github.com/$MIRROR/releases/download/$TAG/"

# Sparkle release tools (not in brew); fetched once per machine.
TOOLS_DIR=/tmp/sparkle-tools-dl
TOOLS="$TOOLS_DIR/bin/generate_appcast"
if [ ! -x "$TOOLS" ]; then
    mkdir -p "$TOOLS_DIR"
    curl -fsSL -o "$TOOLS_DIR/Sparkle-2.10.1.tar.xz" \
        https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-2.10.1.tar.xz
    tar -xf "$TOOLS_DIR/Sparkle-2.10.1.tar.xz" -C "$TOOLS_DIR"
fi

ZIP="$REPO/App/build/Gapbar-${TAG#v}.zip"
[ -f "$ZIP" ] || { echo "error: $ZIP not found — run make-app.sh + sign-notarize.sh first" >&2; exit 1; }

STAGE="$REPO/App/build/appcast-zips"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp "$ZIP" "$STAGE/"
NOTES="$REPO/App/release-notes/Gapbar-${TAG#v}.md"
if [ -f "$NOTES" ]; then cp "$NOTES" "$STAGE/"; fi

"$TOOLS" --download-url-prefix "$PREFIX" --embed-release-notes "$STAGE"
cp "$STAGE/appcast.xml" "$REPO/appcast.xml"
echo "wrote $REPO/appcast.xml — commit + push it to the mirror's main branch"