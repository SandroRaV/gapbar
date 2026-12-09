> Snapshot of the approved implementation plan (Claude Code plan file
> `/path/to/plan-file`), copied 2026-12-09 after M0
> completed. M0 is done — see [SPIKE-RESULTS.md](SPIKE-RESULTS.md) for the verdict that
> fills in the plan's macOS 27 capability entries; current work state lives in the
> project's GitLab issues, not in this document.

# Gapbar — open-source macOS menu bar spacing app

## Context

The user relied on Bartender to tighten the gaps between macOS menu bar icons; Bartender misbehaves on recent macOS versions (v5 incompatible with Tahoe 26; v6 had lag/ghost-click issues; user runs **Bartender 7.3.0 on macOS 27.2.1** and reports it still misbehaves). Goal: build **Gapbar**, an open-source (MIT) macOS app whose v1 feature is **adjusting menu bar icon spacing**, architected so v2 can add hide/show-with-overflow later.

**Decisions (confirmed with user):**
- Scope: v1 = spacing only; v2 = hiding (research needed, see Risks)
- Private APIs / hidden settings: acceptable; distributed **outside** the Mac App Store
- Target: **macOS 26.0+** (Tahoe + 27) via a capability table
- License: **MIT**; Name: **Gapbar** (verify GitHub org / Homebrew cask availability during M1)
- Apple Developer Program: yes → Developer ID signing + notarization + Sparkle
- Repo location: `/path/to/gapbar` — **inside Nextcloud** so the user can work on it from different hosts locally (see sync caveats below)

## Verified research findings (Dec 2026 — facts the design bends around)

1. **No public or working private API exists for per-gap spacing.** Every working tool (Sindre Sorhus's "Menu Bar Spacing", Ice 0.11.x beta spacing, TighterMenubar, Clamper, nlink-jp/menubar-spacer) uses two hidden global preference keys, Apple defaults both **16**:
   - `NSStatusItemSpacing` — gap between adjacent status items
   - `NSStatusItemSelectionPadding` — padding around the selected/open item
   Historical recipe: `defaults -currentHost write -globalDomain NSStatusItemSpacing -int N`. Values are read **at login**; Sindre's app avoids logout by restarting ControlCenter/SystemUIServer (interrupts screen recording). macOS 26 Tahoe bug: third-party status items may need relaunch to re-render at new spacing.
2. **On this machine (macOS 27.2.1, build 26B131, arm64) — verified read-only:**
   - Keys exist with value **2** in the **plain global domain** (`defaults read -g`, i.e. `~/Library/Preferences/.GlobalPreferences.plist`; likely written by Bartender 7). **NOT** in the currentHost/ByHost domain.
   - macOS 27 ships a new first-class process: **`/System/Library/CoreServices/MenuBarAgent.app`** (user-owned, launchd `KeepAlive` → `killall` respawns instantly; label `com.apple.MenuBarAgent`; man page: "provides menu bar functionality"). ControlCenter and SystemUIServer still exist alongside it.
   - Working hypothesis: keys may still be honored on 27, but the **reader moved to MenuBarAgent**, so Sindre's restart targets no longer trigger a re-read → appears "broken". M0 settles this empirically.
   - macOS 27 renders the whole menu bar as **one unified window** (per-item windows are gone) — this is why *window-based hiding* tools (Bartender 6, Ice, Dozer, Thaw) broke; the spacer trick is defeated; MenuBarAgent filters "unsupported" items. Irrelevant to v1 keys, defines the v2 ceiling.
   - `com.apple.controlcenter` pref domain holds per-item keys (`NSStatusItem Visible <Item>`, `NSStatusItem Preferred Position <Item>`, …) — a v2 research lead.
3. **Environment:** Swift 6.4.2, Command Line Tools only (**no Xcode**), **0 codesigning identities**, Homebrew at `/opt/homebrew/bin/brew`. M0/M1 unblocked with CLT (ad-hoc signing); M2 needs Xcode + Developer ID.
4. **Norms:** LSUIElement agent app; AppKit `NSStatusItem` (not SwiftUI `MenuBarExtra` — no direct NSStatusItem access); launch-at-login via `SMAppService.mainApp.register()`; a keys-based spacing app needs **no Accessibility / Screen Recording permissions** (trust differentiator — say it loudly); notarization via Developer ID + hardened runtime (**sandbox OFF** — a sandboxed container cannot write `.GlobalPreferences`); Sparkle 2 appcast; Homebrew tap → cask.

## Architecture

**Design axiom: the spacing mechanism is OS-version-fragile** (domain location moved currentHost→global on 27; reader process may have moved to MenuBarAgent; Sindre claims dead). All OS-specifics are **data behind interfaces**, never scattered branching logic.

### Repo layout (hybrid Swift package + Xcode app)

```
/path/to/gapbar/
├── Package.swift                     # tools 6.0, platforms [.macOS(.v26)]
├── Sources/
│   ├── GapbarCore/                   # ALL mechanism logic; no UI; unit-testable
│   │   ├── Model/SpacingValues.swift       # value object, clamping (spacing 0–30, padding 0–20), presets
│   │   ├── Model/OSInfo.swift              # OS detection → capability-table lookup
│   │   ├── Backends/SpacingBackend.swift   # protocol (below)
│   │   ├── Backends/KeysBackend.swift      # defaults-keys adapter (v1)
│   │   ├── Backends/BackendSelector.swift  # OS → BackendCapability table (seeded from M0)
│   │   ├── System/PrefsStore.swift         # CFPreferences wrapper: read/write/remove, both domains, write-verify
│   │   ├── System/ProcessRestarter.swift   # killall MenuBarAgent / ControlCenter / SystemUIServer (no sudo needed)
│   │   ├── Apply/ApplyCoordinator.swift    # write → apply → verify → report
│   │   └── Reconcile/DriftDetector.swift   # desired vs actual polling; wake/launch re-check
│   ├── GapbarCLI/                    # `gapbar read|set|reset|doctor` — diagnostics for GitHub issues
│   └── GapbarApp/                    # M1+: @main AppKit shell, NSStatusItem dropdown, SwiftUI settings (NSHostingView), SMAppService
├── Tests/GapbarCoreTests/            # clamping, presets, reconciliation state machine w/ MockSpacingBackend
├── App/Gapbar.xcodeproj              # added M1/M2; consumes local GapbarCore
├── docs/RESEARCH.md                  # mechanism history + macOS 27 findings
├── docs/SPIKE-RESULTS.md             # M0 verdict → seeds capability table
└── .github/workflows/ci.yml          # PR: swift build/test/lint; Release (M2+): archive→notarytool→stapler→Sparkle appcast
```

### Nextcloud sync caveats (multi-host development)

- Git owns history; Nextcloud owns file transport between hosts. **Never build on two hosts simultaneously** — wait for sync to settle before `xcodebuild`/`swift build` on another machine.
- Keep build artifacts out of the sync set: Xcode DerivedData already lives outside the repo (`~/Library/Developer/…`); for SPM/CLI builds use a scratch path outside the folder (or `.gitignore` + Nextcloud-exclude `.build/`, `build/`, `*.xcresult`, `*.xcarchive`).
- `App/Gapbar.xcodeproj/project.pbxproj` is the conflict-prone file if both hosts edit the Xcode project — resolve conflicts by picking one side; prefer doing project-file surgery on a single host.
- Sparkle's EdDSA private key and notarization credentials stay in CI secrets / keychain — never in the synced repo.

### Core protocol

```swift
protocol SpacingBackend {
    var capability: BackendCapability { get }
    func read() throws -> SpacingSnapshot
    func write(_ values: SpacingValues, apply: ApplyMethod) throws -> ApplyResult
    func resetToDefaults() throws
}
enum ApplyMethod { case immediate, processRestart([RestartTarget]), logout }
enum RestartTarget { case menuBarAgent, controlCenter, systemUIServer }
struct BackendCapability {
    let supported: Bool                   // false → "not supported on this OS yet" UI, never blind writes
    let domainsToWrite: [PrefDomain]      // .currentHost / .global — from M0
    let workingApplyMethods: [ApplyMethod]// ordered preference — from M0
    let needsRelaunchWorkaround: Bool     // Tahoe re-render bug
}
```

`BackendSelector` maps `ProcessInfo.operatingSystemVersion` → capability entries (macOS 26: proven path; macOS 27: M0 verdict). Unknown newer OS → `supported: false` + explanatory UI. **This table is the single place a macOS 28 change lands.**

### PrefsStore — safe system-pref writes

- Use **CFPreferences**, not shelling out to `defaults` (no subprocess surface; goes through cfprefsd). Global domain: `CFPreferencesSetAppValue(key, value, kCFPreferencesAnyApplication)` + `CFPreferencesAppSynchronize`. currentHost/ByHost: `CFPreferencesSetValue(..., kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)` family (verify in M0 which path lands in the right plist — check with `plutil -p`). Fallback to `/usr/bin/defaults` via `Process` if CF misbehaves.
- Values as CFNumbers (integers). Removal via `CFPreferencesRemoveAppValueForKey` (escape hatch).
- **Write both domains by default** (idempotent; maximizes chance the reader finds its value) — M0 decides precedence/necessity.
- Hardened runtime ON (required for notarization), sandbox OFF, no special entitlements (user-writable prefs, nothing TCC-gated in v1).
- After every write: re-read through CFPreferences; report `.failed` if it didn't stick.

### Reconciliation (3 sources of truth)

1. **AppSettings** (app `UserDefaults`): desired values, apply-mode pref, launch-at-login, last-known-good.
2. **SystemState** (PrefsStore reads): actual key values per domain, now.
3. **EffectiveState**: believed rendered state — equals SystemState only after a *verified* apply.

`DriftDetector` (timer 30–60 s, re-check on sleep/wake + every launch): SystemState ≠ AppSettings and user didn't just change it → drift event (OS update clobber, **Bartender 7 fighting over the same keys**, manual `defaults`). UI: "Spacing was changed externally — re-apply?" one click. Detect a running Bartender (`NSWorkspace.shared.runningApplications`, bundle id from M0) and warn about conflicts.

### Apply/reload decision tree (per-OS from capability table; M0 fills it in)

```
write keys (both domains)
 └─ try apply methods in capability order:
    macOS 27: killall MenuBarAgent (KeepAlive → instant respawn; prime suspect reader)
      ├─ verify → if stale: killall ControlCenter → if stale: killall SystemUIServer
      └─ still stale: .needsLogout
    macOS 26: killall ControlCenter SystemUIServer (Sindre's proven path)
      └─ Tahoe bug: third-party items may need per-app relaunch → warn, offer list
    macOS ≤25: same as 26 (logout also works)
 fallback everywhere: logout/login (values read at login — guaranteed)
```

All three processes are user-owned (verified) → `killall` needs **no sudo**, no privileged helper. UX: "Apply now" (warn: menu bar flicker, screen-recording interruption) vs "Apply at next login"; state chips *Applied / Pending / Drifted*.

### Safeguards (menu bar must never become unusable)

- Model-level clamp always: spacing 0–30, padding 0–20 (Apple default 16/16); `SpacingValues` unconstructible outside bounds; KeysBackend re-clamps defensively. No negatives.
- Escape hatches: (1) in-app "Reset to Apple defaults" (removes both keys); (2) `gapbar reset` + documented one-liner `defaults delete -g NSStatusItemSpacing NSStatusItemSelectionPadding` (and `-currentHost` equivalents); (3) safe mode: `--reset` arg / `GAPBAR_SAFE_MODE=1` / hold-Option-at-launch removes keys pre-UI; crash-loop guard: 3 launches in 60 s without interaction → auto-reset + notify.

### UI/UX

- **AppKit `NSStatusItem` + `NSMenu`** dropdown: icon, current value ("8 pt"), presets (Default 16/16 · Compact 8/8 · Tight 4/4 · Custom…), status line, Settings…, Reset, Quit.
- **Settings window** (SwiftUI via NSHostingView): two sliders (spacing 0–30, padding 0–20) with numeric readouts and **live "current system value" next to desired** (drift visualization); presets; apply-mode radio + warning; diagnostics (OS build, backend verdict, key values per domain, "Run doctor", Reset); launch-at-login toggle (M3); disabled "Hide icons (v2) — coming later" tab.
- **First run:** read current values → "Your menu bar uses spacing N (Apple default 16)" → preset/sliders → Apply. **No permission prompts in v1** — headline this in README/first-run.
- **Per-display spacing: NOT feasible with the keys mechanism — do not promise.** (macOS 27 `com.apple.controlcenter` per-item keys are an M3+ research lead.)
- String Catalog (`.xcstrings`) from day one; English at launch.

### v2 readiness (hide/show — reserve, don't build)

macOS 27's unified-window rewrite killed the window-based hiding ecosystem, so v2 is a research project, not an Ice port. Reserve now (near-zero cost): `SpacingBackend`'s capability/apply shape as template for a future `MenuBarControlBackend`; document the two 27 leads in `docs/RESEARCH.md` (`com.apple.controlcenter` per-item `NSStatusItem Visible <Item>` keys; macOS 26+ third-party Control Center applets — Apple's apparent direction, possible future public API); `StatusItemObserving` protocol stub; keep app framing neutral ("menu bar manager, spacing first"); **no Accessibility permission in v1**.

## Milestones

### M0 — Feasibility spike on this machine (~1 day; shell only, no Xcode)

**Requires user consent: temporarily quits Bartender 7, restarts menu bar processes, one logout.** Warn beforehand. Deliverable: `docs/SPIKE-RESULTS.md` decision table → fills macOS 27 capability entries (`domainsToWrite`, `workingApplyMethods`, `needsRelaunchWorkaround`, `supported`).

1. Baseline (read-only): `defaults read -g NSStatusItemSpacing` (expect 2), `defaults read -g NSStatusItemSelectionPadding` (expect 2), `defaults -currentHost read -g NSStatusItemSpacing` (expect not found), `plutil -p ~/Library/Preferences/.GlobalPreferences.plist | grep -i statusitem`, same on ByHost plists; screenshot menu bar (`screencapture -x -R0,0,<screenW>,30 ~/Desktop/menubar-before.png`).
2. Bartender coexistence: quit Bartender 7 (`osascript -e 'quit app "Bartender 7"'`), re-read keys (vanish/change → Bartender owns them); note its bundle id; relaunch to confirm it rewrites (drift scenario documented).
3. Domain × apply ladder, one variable at a time, observe rendered gap (iStat Menus icon position = Tahoe re-render test subject): Test A global-only `defaults write -g NSStatusItemSpacing -int 8`; Test B currentHost-only (`defaults delete -g …` then `defaults -currentHost write -globalDomain …`); Test C both. After each write: observe → `killall MenuBarAgent` → observe → `killall ControlCenter SystemUIServer` → observe → logout/login → observe. Repeat A–C for padding (open a menu).
4. Range probe: 0, 1, 4, 16, 30, 40, 100, −1 via Test-A path; watch `log stream --predicate 'process == "MenuBarAgent"' --level debug` in a second terminal for rejections/filters.
5. Persistence/drift: after logout/login re-read keys; note whether third-party items re-rendered or went stale.

**Gate:** if no domain × no apply method changes the rendered gap → keys dead on 27 → trigger Risk #1 fallback *before* UI build; M1 then = "macOS ≤26 support + 27 explanatory mode".

### M1 — Core app (1–2 weeks)

Setup: install Xcode (`xcode-select` switch, confirm `xcodebuild -version`); create repo at `/path/to/gapbar`; `Package.swift` macOS 26+. Build in order:
1. `GapbarCore`: SpacingValues, PrefsStore (M0-verified API paths), KeysBackend, BackendSelector table, ApplyCoordinator, ProcessRestarter, DriftDetector.
2. `GapbarCLI`: `read` / `set N` / `reset` / `doctor` (doctor dumps OS version, domains, key values, capability verdict — the GitHub-issue artifact).
3. Xcode app target: LSUIElement=1, hardened runtime, no sandbox; NSStatusItem dropdown + SwiftUI settings wired to GapbarCore; first-run flow; safe-mode reset. Verify name availability (GitHub org, Homebrew cask) before committing.
4. Tests: clamping/presets; reconciliation state machine with MockSpacingBackend; PrefsStore round-trip against a **scratch app domain (never real keys in CI)**; CLI parsing.

**Verify on this machine:** app sets 8 → bar tightens via M0's proven path; Reset → 16/16; external `defaults write -g NSStatusItemSpacing -int 16` behind the app → UI shows "changed externally / re-apply" within one poll; quit/relaunch restores state; `gapbar doctor` coherent.

### M2 — Packaging, signing, notarization, Sparkle, Homebrew (~1 week)

1. Apple Developer Program → **Developer ID Application** cert (hard prerequisite; machine has 0 identities).
2. Build/sign/notarize:
```
xcodebuild -scheme Gapbar -configuration Release -archivePath build/Gapbar.xcarchive archive
xcodebuild -exportArchive -archivePath build/Gapbar.xcarchive -exportOptionsPlist Export.plist -exportPath build/out
xcrun notarytool store-credentials gapbar --apple-id <id> --team-id <team> --password <app-specific>
xcrun notarytool submit build/out/Gapbar.zip --keychain-profile gapbar --wait
xcrun stapler staple build/out/Gapbar.app
```
3. **Sparkle 2** (SPM): EdDSA keypair, private key as CI secret, `appcast.xml` per release via `generate_appcast`.
4. Tap repo `homebrew-gapbar` cask → GitHub releases; later upstream to `homebrew/cask`. README documents Developer ID / no-App-Store stance.
5. Release CI (tag-gated): archive → notarytool → stapler → DMG/zip → appcast → GitHub Release; build-only until secrets exist.

**Verify:** fresh user account (or 2nd Mac): download → no Gatekeeper warning → `spctl -a -vvv` accepted → older version installed → Sparkle offers update → cask installs/launches.

### M3 — Polish (ongoing)

Launch-at-login (`SMAppService.mainApp.register()`; handle `.notFound`/`.requiresApproval`; app in `/Applications`); drift re-check on wake/launch + "re-apply on login" option; optional opt-in Screen-Recording render verification; README mechanism write-up (search-driven niche — honest docs + doctor output = trust play), issue templates, CONTRIBUTING; v2 research spike (test `NSStatusItem Visible` writability; watch Ice/Bartender rebuilds and any public menu-bar API).

## Risks & mitigations

1. **Keys confirmed dead on macOS 27** (Sindre right; local value-2 keys vestigial) — M0 gates before UI build. Fallback ladder: (a) class-dump/`strings`/`nm` on MenuBarAgent.app, ControlCenter.app + their linked private frameworks (`otool -L`) for replacement keys/selectors; `log stream` while toggling defaults to see who reads what; (b) watch 27.x point releases (keys stable since 10.x; removals sometimes reverted); (c) watch for a **public** API — macOS 26 Control Center applets are Apple's direction; capability table makes adoption a data change; (d) worst case: ship scoped to macOS ≤26 with honest "27: not yet supported" screen.
2. **Bartender 7 coexistence** — same keys; detect running competitor, warn, DriftDetector names likely cause; README: run one tool, not both.
3. **Restart side effects** (flicker, screen-recording interruption) — M0 finds minimal effective restart set on 27 (MenuBarAgent-only may suffice); user choice instant vs logout-mode.
4. **cfprefsd propagation lag / stale reads** — always `CFPreferencesAppSynchronize`, re-read to verify, never report unverified success.
5. **OS update resets keys** — launch-time drift check + re-apply prompt.
6. **App Store exclusion** — inherent (sandbox vs global prefs); audience lives on Homebrew/GitHub; documented, not mitigated.
7. **v2 uncertainty** — hiding is a research project on macOS 27+ (unified window); positioned as such.

## Post-approval housekeeping (not part of the app)

- Add WebFetch/WebSearch allow rules to Claude Code settings so website research never prompts again (user request, 2026-12-09).
- Save memory: "always do web research first before proposing" + project memory for Gapbar decisions.