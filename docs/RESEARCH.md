# RESEARCH — the spacing mechanism and macOS 26/27 findings

Background for Gapbar's design. Empirical M0 results live in [SPIKE-RESULTS.md](SPIKE-RESULTS.md);
the approved implementation plan lives in [PLAN.md](PLAN.md).

## The mechanism

macOS has two hidden, undocumented preference keys for menu bar status-item spacing,
which Apple itself defaults to **16**:

- `NSStatusItemSpacing` — gap between adjacent status items
- `NSStatusItemSelectionPadding` — padding around the selected/open item

Every working third-party spacing tool (Sindre Sorhus's "Menu Bar Spacing", Ice's spacing
mode, TighterMenubar, Clamper, nlink-jp/menubar-spacer) writes these keys. The historical
recipe is `defaults -currentHost write -globalDomain NSStatusItemSpacing -int N`; on macOS
27.2.1 the values live in the **plain global domain** (`~/Library/Preferences/.GlobalPreferences.plist`,
i.e. `defaults read -g`), not currentHost — on 27.2.1 the client AppKit reads **both**
domains (verified in M0 tests D and F), so Gapbar writes both.

Historically the values are re-read at login; tools avoid the logout by restarting
`ControlCenter` / `SystemUIServer`. On macOS 27.2.1 that no longer works (see below).

## macOS 26 (Tahoe) findings

- Third-party status items may need a per-app relaunch to re-render at a new spacing
  (the "Tahoe re-render bug") — reported by users of the tools above.

## macOS 27 findings

- The menu bar is rendered as **one unified window**; per-item windows are gone. This is
  why window-based hiding tools (Bartender 6, Ice, Dozer, Thaw) broke, and it defines the
  ceiling for a future v2 "hide" feature.
- Hiding on 27 goes through a `VisibilityRestrictionServer` API (observed in logs:
  Bartender 7 spamming `didActivate`/`didInvalidateVisibilityRestriction`; quitting
  Bartender released the restrictions).
- `/System/Library/CoreServices/MenuBarAgent.app` ships on 27 (user-owned, launchd
  `KeepAlive`, label `com.apple.MenuBarAgent`). It hosts the `MenuBarItemServer` XPC that
  third-party apps register status items with, and logs "No server elements for status
  item" per bundle id — but M0 proved it is **not** the spacing reader: restarting it (or
  `ControlCenter`/`SystemUIServer`) does not re-space running items.
- **The spacing reader is each hosting app's own AppKit, read once at `NSStatusItem`
  creation (app launch).** Consequences, all verified in M0:
  - restarting menu bar processes never re-spaces running items;
  - per-app relaunch and logout/login do;
  - rendered gap = 18 px + `NSStatusItemSpacing`, 1:1 (verified 4/8/16 → 22/26/34 px);
  - an absent key renders the default 16, not 0 — AppKit distinguishes absent from explicit 0;
  - this also explains the "Tahoe: third-party items need relaunch" bug reports.
- Forensics (dyld shared-cache chunk scan): the key strings survive on 27 inside AppKit's
  own status-bar code (context: `NSSystemStatusBar`, `NSWindowEnableGlassStyle`). New
  private frameworks `MenuBarClient.framework` / `MenuBarClientCore.framework` exist on 27
  (code only in shared-cache chunks, no on-disk binary).
- Operational gotcha: after `defaults` writes, run `killall -9 cfprefsd` or freshly
  launched processes read stale cached values (observed twice during M0).

## v2 (hiding) research — macOS 27 mechanisms (researched 2026-12-09)

macOS 27 renders the whole menu bar as one unified window, so the per-item
window manipulation that Bartender 6 / Ice / Dozer / Thaw relied on is dead.
Three live mechanisms exist (tracked in the M3/v2 GitLab issue):

1. **MenuBarClientCore assessment-mode assertion (private, de facto standard).**
   `MBAssessmentModeAssertion` / `MBAssessmentModeConfiguration` hold an allow-list
   of apps whose status items the system draws; swapping the assertion's allow-list
   collapses/expands the bar. Needs no Screen Recording, Accessibility, or Full
   Disk Access permission. Open-source implementations: Stash (brentc22/stash),
   MenuBarHider (happy666End/MenuBarHider), Pelmet (resolves the framework at
   runtime), Fire (tr1k25/Fire). Consistent with M0's log observation of
   `VisibilityRestrictionServer` activity while Bartender 7 ran. Risk: private
   API — can break on any OS update.
2. **Overflow exploit (public API only).** macOS 27 drops status items that exceed
   half the display width, together with everything to their left. CleanMenuBar
   (atilac/CleanMenuBar) inflates a "pusher" item to just under that threshold,
   lets it vanish, and keeps a visible toggle ("arrow") to its right. No private
   APIs, no permissions; macOS 26+, arm64 only. Limits: push capped at the
   narrowest attached display's half-width; hides only items left of the pusher.
3. **Apple's public direction: ExtensionKit Control Center applets** (macOS 26
   Tahoe). Public API, but it is a surface for *new* controls inside Control
   Center — not a way to hide existing menu bar items. Watch for convergence.

Local corroboration (2026-12-09): the `com.apple.controlcenter` domain holds
per-item keys (`NSStatusItem Visible <Item>`, `NSStatusItem VisibleCC <name>`,
`NSStatusItem Preferred Position <name>`); the Bartender 7 binary references
`com.apple.controlcenter-*` module keys plus `__hasControlCenterAccess` and
`GoldenGateControlCenterPendingWrites` — i.e. it goes through Control Center
module access for system items. **Writer of `NSStatusItem Visible Item-N`
identified (spike step 1, read-only, 2026-12-09):** the system itself, at
logout/login — the plist's mtime (Dec 9 13:48:09) falls inside M0's logout
window (13:45→13:49 per the SPIKE-RESULTS timeline), and Bartender 7 is ruled
out (zero log activity in the preceding day). So the `Item-N` slots are the
system's own overflow/visibility bookkeeping, persisted across logouts. The
domain is user-owned (`-rw-------`), i.e. writable — but step 2's probe
answered the read question negatively: flipping these keys produces no
visible change (see spike plan below).

### Spike plan (ordered) — status 2026-12-09

1. ~~Identify the writer of `NSStatusItem Visible Item-N`~~ — **done,
   read-only**: written by the system at logout/login (Control Center
   persisting overflow/visibility state); evidence in the corroboration note
   above.
2. **Done — negative** (2026-12-09): writability probe — `NSStatusItem
   Visible Item-0` 0→1 and `NSStatusItem VisibleCC WiFi` 1→0, then
   `killall -9 cfprefsd` + `killall ControlCenter`. Both writes stuck
   (readback confirmed; the plist mtime was NOT touched by the ControlCenter
   restart, so the keys are not even rewritten from live state), yet the
   human observed **no visible change**: the WiFi icon stayed, and the
   `Item-0` slot produced nothing. Verdict: on macOS 27.2.1 these keys are
   **write-persistent but inert for rendering** — a record, not a control.
   The "flip system keys to hide items" path is dead; v2 hiding must go
   through mechanism 1 (assertion) or mechanism 2 (overflow pusher).
3. **Done — verified on-device** (2026-12-09, macOS 27.2.1): prototype
   `Sources/GapbarHideLab/` (arrow + pusher, `shoveLength =
   narrowestDisplay/2 − 20`, click toggle, USR1/USR2 debug hooks,
   `GAPBAR_FORCE_LEN` override), gated by `HidingCapability` (macOS 26+,
   arm64). Human clicked the arrow: items to the pusher's left disappeared
   and returned — the public-API overflow mechanism works on this build,
   with no permissions. Lab log evidence: 1710 pt display → shoveLength
   835, four clean state transitions recorded.
4. **Done (extraction + live build probe)**: shape extracted from Stash +
   MenuBarHider (below), then confirmed live on this build by
   `tools/probe-menu-bar-client-core.swift` (read-only dlopen +
   introspection): both frameworks load from the shared cache, and the
   assessment API exists with exactly the extracted shape. The live
   experiment (create an assertion → does the bar collapse?) still needs a
   coordinated human-eyes run before anything ships.

### CleanMenuBar mechanics (step 3 reference, source read 2026-12-09)

`atilac/CleanMenuBar` `StatusBarController.swift` (MIT) — the public-API
overflow exploit, measured on macOS 27.0 (1512 pt display, cliff at 756 pt):

- length 10000 — renders 5016 pt wide, yields its slot, moves no neighbour
  (an over-long item is dropped WITHOUT pushing anything);
- length 730 — not drawn anywhere, but icons to its left disappear (the
  pusher sweet spot: just under the cliff);
- length 500 — draws, icons to its left move into the system's native
  overflow, but the item sprawls across the bar and the push is far weaker.

Implementation points GapbarHideLab mirrors: pusher length =
`narrowestDisplay/2 − 20`; arrow created first (items are created
right-to-left) so it sits to the pusher's right and survives the drop;
never `isVisible = false` on the pusher (an item outside the bar cannot
push — hide its glyph instead, and the glyph MUST be cleared while inflated,
because the button centres its image in the item's width); `restoreRemovedItems`
at launch (⌘-drag removal is persisted via autosaveName); re-apply on
`didChangeScreenParametersNotification` (the threshold moves with layout).
Hover-to-expand uses a global `mouseMoved` monitor + 0.5 s dwell (no
Accessibility permission needed); auto-collapse 5–60 s, skipped while the
pointer is in the bar band; global hot key via Carbon `RegisterEventHotKey`
(⌃⌥⌘C — no Accessibility permission, sandbox-safe). The "become frontmost to
reclaim the menu width" activation-policy trick does NOT work on macOS 27
(background apps cannot activate).

### MenuBarClientCore assertion API shape (step 4, extracted 2026-12-09)

From Stash (brentc22/stash) and MenuBarHider (happy666End/MenuBarHider):

- Types: `MBAssessmentModeConfiguration` (the allow-list) +
  `MBAssessmentModeAssertion` (holds a configuration), in
  `MenuBarClientCore.framework` (on macOS 27 the code lives in the dyld
  shared cache — no on-disk binary to link against).
- Access: `dlopen` the framework at runtime + an Objective-C shim (Stash's
  "MenuBarShim") — no link-time dependency, so the app still launches when
  the framework is absent or renamed.
- Lifecycle: create assertion → apply/replace configuration → `invalidate`
  on quit (a stale assertion would keep the bar collapsed after the app
  exits).
- Allow-list: `allowedSystemItems` is a bitmask of system items (bits 0–63);
  third-party items are allowed by bundle ID. Swapping the allow-list
  collapses/expands the bar.
- Permissions: none of Screen Recording / Accessibility / Full Disk Access
  needed for the hiding itself (Stash and MenuBarHider use Accessibility
  only for hover detection).
- Known limits (both projects): per-app granularity only, no reordering, a
  single global allow-list (two hiders fight), not MAS-shippable.
  MenuBarHider extras: the MenuBarAgent allow-list covers system items +
  bundle IDs; items without a bundle ID and apps outside /Applications are
  ignored; hover-reapply every 0.5 s works around assertion drops; graceful
  "Hiding unavailable on this macOS build" fallback.

Build-probe corroboration (2026-12-09, `tools/probe-menu-bar-client-core.swift`,
macOS 27.2.1): the extracted shape matches the live build exactly —
`MBAssessmentModeAssertion`: `init` / `activate:completion:` /
`activateWithCompletionHandler:` / `activateWithConfiguration:completionHandler:`
/ `invalidate`; `MBAssessmentModeConfiguration`:
`initWithAllowedSystemItems:allowedBundleIdentifiers:` /
`initWithUnrestrictedMenuBarItems` + properties `allowedSystemItems` /
`allowedBundleIdentifiers`. The class listing also surfaces a **second
system**: `VisibilityRestrictionAssertion` / `VisibilityRestrictionMonitorSession`
(MenuBarClientCore) — which is what Bartender 7's M0 log signature
(`didActivate`/`didInvalidateVisibilityRestriction`) was driving, i.e.
per-item visibility restrictions, distinct from the whole-bar assessment-mode
allow-list. Also present: `MBMenuBarItemManager`, `MBEditModeAssertion`
(⌘-drag reordering?), `MBUserSessionTransitionAssertion`, Control Center
item / AV module / system banner assertions.

Per-display spacing is **not** feasible with the keys mechanism — do not promise it.