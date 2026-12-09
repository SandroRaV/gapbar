#!/bin/bash
# Activate the repo's versioned hooks in this clone (idempotent):
# points git's core.hooksPath at tools/hooks, so the privacy pre-push hook
# (gates pushes to the public GitHub mirror) is live in every clone of the
# release machine. Run once per clone:
#   bash /path/to/gapbar/tools/install-hooks.sh
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

chmod +x "$REPO/tools/privacy-scan.sh" "$REPO/tools/hooks/pre-push"
git -C "$REPO" config core.hooksPath "$REPO/tools/hooks"
echo "core.hooksPath -> $REPO/tools/hooks"
echo "privacy pre-push hook active for pushes to github.com remotes"