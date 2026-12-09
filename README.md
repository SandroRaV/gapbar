# Gapbar

Open-source macOS menu bar spacing app — a Bartender replacement whose v1 feature is adjusting the gaps between menu bar icons.

Gapbar adjusts the two hidden preference keys Apple itself uses for status-item spacing
(`NSStatusItemSpacing` / `NSStatusItemSelectionPadding`). **No Accessibility or Screen
Recording permissions are required** — the app only writes user-writable preferences.

- **License:** MIT (see [LICENSE](LICENSE))
- **Status:** v0.1.2 released (2026-12-09) — spacing + launch at login; hiding parked by
  maintainer decision (use [Chest](https://github.com/boringbar/chest) for hiding); verdict and
  evidence in [docs/SPIKE-RESULTS.md](docs/SPIKE-RESULTS.md)
- **Process & handoff:** this project's GitLab issues document the working process,
  open probes, and gotchas so new sessions/contributors can pick up cold

## Installation

Requires macOS 26 or later. Install with Homebrew from the tap:

```bash
brew tap SandroRaV/gapbar
brew trust SandroRaV/gapbar    # Homebrew's tap-trust gate: third-party casks
                               # execute Ruby at install time, so the tap must
                               # be trusted once before it loads
brew install --cask gapbar
```

Or download `Gapbar-<version>.zip` from the
[releases page](https://github.com/SandroRaV/gapbar/releases) of the mirror and
move `Gapbar.app` to `/Applications`. The app is notarized by Developer ID;
from v0.1.1 onwards it updates itself through Sparkle (Settings → Check for
Updates…). No permissions beyond writing two user preference keys.

## Repository layout

| Path | Contents |
| --- | --- |
| `docs/SPIKE-RESULTS.md` | M0 spike log, checkpoint-by-checkpoint, plus the final verdict |
| `docs/RESEARCH.md` | Mechanism history and macOS 26/27 findings the design bends around |
| `docs/PLAN.md` | Snapshot of the approved implementation plan (milestones M0–M3) |
| `docs/shots/` | Measurement evidence: column profiles (A–H), dyld-cache forensics (menu bar screenshots removed from the repo for privacy) |
| `tools/` | M0 measurement scripts: `gaptest.swift` (test status item), `colprofile.swift` (gap profiler), forensic helpers; `probe-menu-bar-client-core.swift` (M3/v2 read-only framework introspection) |
| `Sources/GapbarCore/` | All mechanism logic, no UI: value model, capability table, `defaults`-keys backend, apply/reconcile/relaunch (built + tested, M1) |
| `Sources/GapbarCLI/` | `gapbar read / set / reset / doctor` — the diagnostics artifact for bug reports |
| `Tests/GapbarCoreTests/` | swift-testing suite (26 tests / 9 suites; `swift test`) — value model, capability table, scratch-domain prefs round-trips, reconciliation state machine, apply + relaunch paths, hiding settings |
| `Sources/GapbarApp/` | Menu bar agent: NSStatusItem dropdown + SwiftUI settings (spacing + startup), drift polling, safe mode |
| `Sources/GapbarCore/Hiding/` | Menu bar hiding (M3/v2, parked): `HidingController` (overflow pusher, hot key, hover, auto-collapse) + `HidingSettings`, gated by `HidingCapability` (macOS 26+, arm64); off by default, not wired into the app UI |
| `Sources/GapbarHideLab/` | M3/v2 spike: the overflow-pusher prototype the production controller was ported from — kept as the reproducible measurement harness, not bundled into Gapbar.app |
| `App/make-app.sh` | Assembles `App/build/Gapbar.app` (Info.plist `LSUIElement`, Sparkle.framework embedded) and signs with Developer ID |
| `App/sign-notarize.sh` | Distribution signing: Sparkle nested code first (never `--deep`), then Developer ID sign + `notarytool` + staple + re-zip with ticket; `--dry-run` exercises the order ad-hoc |
| `.github/workflows/ci.yml` | Build + test on every push to the public GitHub mirror (macOS runners) |

## Build and test

```bash
cd /path/to/gapbar

# Build, run the test suite, and query the live system read-only.
# The scratch path keeps build artifacts out of the synced folder.
swift build --scratch-path /tmp/gapbar-scratch
swift test --scratch-path /tmp/gapbar-scratch
swift run --scratch-path /tmp/gapbar-scratch gapbar doctor
```

## Running the menu bar app

```bash
bash /path/to/gapbar/App/make-app.sh
open /path/to/gapbar/App/build/Gapbar.app
```

Gapbar writes the keys, then tells you how to re-space: relaunch the apps
whose icons should move, or log out (M0 verdict — restarting MenuBarAgent /
ControlCenter / SystemUIServer does not work). Safe mode:
`Gapbar --reset` (or `GAPBAR_SAFE_MODE=1`) removes both keys without UI.

## Releasing

Release artifacts live on the GitHub mirror ([SandroRaV/gapbar](https://github.com/SandroRaV/gapbar));
the Sparkle feed is `appcast.xml` on the mirror's main branch. On the release
machine (Developer ID identity + notarytool profile `gapbar` in the keychain):

```bash
cd /path/to/gapbar
bash App/make-app.sh          # bundle (embeds Sparkle + SUPublicEDKey)
bash App/sign-notarize.sh     # Developer ID sign → notarize → staple → spctl
gh release create v0.1.0 App/build/Gapbar-0.1.0.zip --repo SandroRaV/gapbar
bash App/make-appcast.sh v0.1.0   # signs the appcast item, writes appcast.xml
git add appcast.xml && git commit -m "appcast v0.1.0" && git push github main
```

Then bump `sha256` in `Casks/gapbar.rb` of the [homebrew-gapbar tap](https://github.com/SandroRaV/homebrew-gapbar).
Run the privacy gate before pushing anything to the mirror
(`bash /path/to/gapbar/tools/privacy-scan.sh worktree` —
the pre-push hook enforces it automatically for github pushes).
User-facing install instructions live in the **Installation** section at the
top of this README — keep the two in sync.

## Privacy safeguards (public mirror)

The mirror remote (`github`) is **public**; the home GitLab is private. A
versioned `pre-push` hook (`tools/hooks/pre-push`) runs `tools/privacy-scan.sh`
over every push to a github.com remote and **blocks** it when it finds:
credential/token shapes, private key blocks, internal infra naming (home GitLab
host, runner names), the second test machine's hostname, new screenshot /
binary files under `docs/` (menu bar captures show the maintainer's running
apps), or personal absolute paths (home-directory / sync-folder layout —
public docs use `/path/to/gapbar` placeholders instead). Activate once per clone:

```bash
bash /path/to/gapbar/tools/install-hooks.sh
```

Manual check at any time (also on the release checklist above):

```bash
bash /path/to/gapbar/tools/privacy-scan.sh worktree
```

Deliberate, logged override: `GAPBAR_PUSH_ALLOW_PRIVATE=1 git push github main`.
The scanner and hook self-exempt (they carry the pattern literals); rationale
for every pattern in the header of `tools/privacy-scan.sh`.

## Reproducing the M0 measurements

The gap model verified on macOS 27.2.1: **rendered gap = 18 px + `NSStatusItemSpacing`**, 1:1.

```bash
# 1. Launch the test status item; it prints the key values its own process sees
nohup swift /path/to/gapbar/tools/gaptest.swift > /tmp/gaptest.log 2>&1 &

# 2. Set a spacing value, then flush the preferences daemon or fresh processes read stale values
defaults write -g NSStatusItemSpacing -int 8
defaults -currentHost write -globalDomain NSStatusItemSpacing -int 8
killall -9 cfprefsd

# 3. A human captures the menu bar (⌘⇧4, drag over the bar, saves to Desktop)
#    — agent terminals on this machine lack Screen Recording permission,
#    so the human's eyes/screenshot is the observation channel

# 4. Profile inter-icon gaps from the screenshot
swift /path/to/gapbar/tools/colprofile.swift "<screenshot.png>"
```

Gotchas proven during M0 (details in `docs/SPIKE-RESULTS.md`):

- Restarting `MenuBarAgent` / `ControlCenter` / `SystemUIServer` does **not** re-space running
  items. The reader is each hosting app's own AppKit, once, at `NSStatusItem` creation.
  To apply: relaunch the hosting apps, or log out and back in.
- `killall -9 cfprefsd` after `defaults` writes, or freshly launched processes see stale values.
- Bartender 7 writes the same keys; run one tool, not both.

## Contributing

Pick up an open GitLab issue (the `handoff` label collects working agreements and gotchas).
Commits and MRs follow the milestone structure in [docs/PLAN.md](docs/PLAN.md).