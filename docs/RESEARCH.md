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

## v2 (hiding) research leads — reserved, not built

- `com.apple.controlcenter` preference domain holds per-item keys
  (`NSStatusItem Visible <Item>`, `NSStatusItem Preferred Position <Item>`, …) — writability untested.
- macOS 26+ Control Center applets (third-party menu bar extensions) are Apple's apparent
  direction for menu bar items; possible future public API.
- Per-display spacing is **not** feasible with the keys mechanism — do not promise it.