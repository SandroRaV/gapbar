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

# Sparkle release tools (not in brew). Cached in a user-private directory
# (not world-writable /tmp) and verified against a pinned sha256 before use.
SPARKLE_TOOLS_VERSION="2.10.1"
SPARKLE_TOOLS_SHA="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
TOOLS_DIR="${HOME}/.cache/gapbar/sparkle-tools-${SPARKLE_TOOLS_VERSION}"
TARBALL="${TOOLS_DIR}/Sparkle-${SPARKLE_TOOLS_VERSION}.tar.xz"
TOOLS="${TOOLS_DIR}/bin/generate_appcast"

sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

if [ ! -x "$TOOLS" ]; then
    mkdir -p "$TOOLS_DIR"
    if [ ! -f "$TARBALL" ]; then
        echo "downloading Sparkle ${SPARKLE_TOOLS_VERSION} tools…"
        curl -fsSL -o "${TARBALL}.part" \
            "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_TOOLS_VERSION}/Sparkle-${SPARKLE_TOOLS_VERSION}.tar.xz"
        actual="$(sha256_of "${TARBALL}.part")"
        if [ "$actual" != "$SPARKLE_TOOLS_SHA" ]; then
            echo "error: Sparkle tools tarball checksum mismatch" >&2
            echo "  expected: $SPARKLE_TOOLS_SHA" >&2
            echo "  actual:   $actual" >&2
            rm -f "${TARBALL}.part"
            exit 1
        fi
        mv "${TARBALL}.part" "$TARBALL"
    else
        actual="$(sha256_of "$TARBALL")"
        if [ "$actual" != "$SPARKLE_TOOLS_SHA" ]; then
            echo "error: cached Sparkle tarball checksum mismatch — delete $TARBALL and re-run" >&2
            exit 1
        fi
    fi
    tar -xf "$TARBALL" -C "$TOOLS_DIR"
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