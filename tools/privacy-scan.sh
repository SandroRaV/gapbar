#!/bin/bash
# Privacy scanner for the public GitHub mirror.
#
# The mirror (remote `github`) is PUBLIC; the home GitLab is private. This
# scanner blocks private content from reaching the public remote. The
# versioned pre-push hook (tools/hooks/pre-push) runs it for every push to a
# github.com remote; it can also be run by hand at any time.
#
# Usage:
#   bash tools/privacy-scan.sh worktree                # tracked files
#   bash tools/privacy-scan.sh range <sha>..<sha>      # commits in the range
#   bash tools/privacy-scan.sh full <sha>              # whole reachable history
#
# Exit 0 = clean, 1 = findings. Deliberate override (visible in shell history):
#   GAPBAR_PUSH_ALLOW_PRIVATE=1
#
# Blocklist rationale (2026-12-09 privacy audit, issue #6): credential shapes,
# private key blocks, internal infra naming (home GitLab host, runner names),
# the second test machine's hostname, new screenshot/binaries under docs/
# (menu bar captures show the maintainer's running apps), and personal
# absolute paths. Personal paths were added 2026-12-09 after the maintainer
# asked to remove them from the public mirror: home-directory and sync-folder
# paths disclose the maintainer's machine layout. Public docs and scripts use
# `/path/to/gapbar` placeholders instead; the one code occurrence
# (tools/make-brand-assets.swift) derives its repo root from #filePath.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO" || exit 2

MODE="${1:-worktree}"

# Pattern literals live ONLY in this file and tools/hooks/pre-push (both
# self-exempted), so the scanner never flags its own source.
#
# Sensitive literals (home infra names, second machine, sync folder) are
# base64-encoded below so this public file never contains the strings the
# scanner blocks—GitHub code search and casual greps won't surface them.
# This is obfuscation against casual discovery, not cryptography: anyone can
# decode base64. The alternative (a gitignored blocklist) would make the scanner
# weaker on fresh clones; this keeps it self-contained.
_b64d() { printf '%s' "$1" | base64 --decode 2>/dev/null || printf '%s' "$1" | base64 -D; }
_HOST="$(_b64d 'Z2l0MDEucmF2YW5hLm1l')"          # home GitLab host
_RUNNER="$(_b64d 'cnVubmVyMDE=')"                  # runner name prefix
_MACHINE="$(_b64d 'ZWxlbmE=')"                     # second machine
_SYNC="$(_b64d 'TmV4dGNsb3Vkcw==')"               # sync folder

PATTERNS=(
  '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  '(glpat-|ghp_|github_pat_|sk-|xox[baprs]-)[A-Za-z0-9_-]{12,}|AKIA[0-9A-Z]{16}'
  "${_HOST//./\\.}|${_RUNNER}[.A-Za-z0-9-]*"
  "(^|[^[:alnum:]_])${_MACHINE}([^[:alnum:]_]|$)"
  "${_SYNC}|/Users/[A-Za-z0-9_.-]+"
)
LABELS=(
  'private key material'
  'credential or token shape'
  'internal infra naming (home GitLab host / runner name)'
  'second test machine hostname'
  'personal absolute path (home dir / sync-folder layout)'
)
IMAGE_RE='^docs/.*\.(png|jpe?g|tiff?|gif|webp|bmp)$'
SELF_RE='^(tools/privacy-scan\.sh|tools/hooks/pre-push)$'
# Commits whose messages legitimately quote the blocked patterns (e.g. this
# scanner's own development history). Exempted from the message scan only —
# their diffs are still scanned.
MESSAGE_EXEMPT_COMMITS=(4eadeaa)

findings=0
report() {
  echo "FINDING [${2}] in ${1}"
  findings=$((findings + 1))
}

# check_line <path> <text>: one report per offending line is enough.
check_line() {
  local file="$1" text="$2" i
  [[ "$file" =~ $SELF_RE ]] && return 0
  [[ "$file" =~ $IMAGE_RE ]] && return 0  # binaries: guarded by path checks
  for i in "${!PATTERNS[@]}"; do
    if printf '%s\n' "$text" | grep -qE -e "${PATTERNS[$i]}"; then
      report "$file" "${LABELS[$i]}"
      return 0
    fi
  done
  return 0
}

scan_added_images() {  # $1 = rev range/rev
  local p
  while IFS= read -r p; do
    [ -n "$p" ] && [[ "$p" =~ $IMAGE_RE ]] && report "$p" "screenshot/binary added under docs/"
  done < <(git log --diff-filter=AM --name-only --format= "$1")
}

case "$MODE" in
  worktree)
    local_i=0
    for _ in "${PATTERNS[@]}"; do
      hits=$(git grep -nIE -e "${PATTERNS[$local_i]}" -- . 2>/dev/null \
             | grep -vE '^tools/(privacy-scan\.sh|hooks/pre-push):' || true)
      while IFS= read -r h; do
        [ -n "$h" ] && report "${h%%:*}" "${LABELS[$local_i]}"
      done <<< "$hits"
      local_i=$((local_i + 1))
    done
    while IFS= read -r p; do
      [ -n "$p" ] && [[ "$p" =~ $IMAGE_RE ]] && report "$p" "screenshot/binary under docs/"
    done < <(git ls-files)
    ;;
  range|full)
    REV="${2:-}"
    [ -n "$REV" ] || { echo "usage: privacy-scan.sh $MODE <rev or range>" >&2; exit 2; }
    # Scan commit messages (the patch pass below shows diffs, not messages).
    # Skip the exempted commits (their messages quote the patterns by design).
    # Build awk exclusion pattern from MESSAGE_EXEMPT_COMMITS.
    if [ "${#MESSAGE_EXEMPT_COMMITS[@]}" -gt 0 ]; then
      exempt_pat=$(IFS='|'; echo "${MESSAGE_EXEMPT_COMMITS[*]}")
    else
      exempt_pat="__never_match__"
    fi
    # Use git log with a format that lets awk skip entire commits.
    git log --format='commit %H%n%B%n---END---' "$REV" | awk -v exempt="$exempt_pat" '
      /^commit / { sha=substr($0, 8); skip=(sha ~ exempt); next }
      /^---END---$/ { next }
      !skip { print }
    ' | while IFS= read -r line; do
      check_line "commit message" "$line"
    done
    # Scan diffs. `git log -p` skips merge-commit diffs by default, but the
    # merge's parents are in the range and scanned; only "evil merge" resolutions
    # (where the merge commit itself introduces content) would be missed. Binary
    # file content is not scanned (git reports "Binary files differ" only); the
    # path guard below catches added images under docs/.
    while IFS= read -r line; do
      case "$line" in
        'diff --git a/'*) f="${line##* b/}" ;;
        '+++ b/'*)        f="${line#\+\+\+ b/}" ;;
        +*)               check_line "${f:-?}" "${line:1}" ;;
      esac
    done < <(git log -p --format='commit %h %s' "$REV")
    scan_added_images "$REV"
    ;;
  *)
    echo "usage: privacy-scan.sh worktree | range <sha>..<sha> | full <sha>" >&2
    exit 2
    ;;
esac

if [ "$findings" -gt 0 ]; then
  echo "privacy-scan: ${findings} finding(s) — private content, do not publish."
  exit 1
fi
echo "privacy-scan: clean (${MODE})"
exit 0