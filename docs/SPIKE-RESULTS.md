> Copied verbatim from `/tmp/gapbar-m0/SPIKE-NOTES.md` on 2026-12-09 (the live spike workspace
> is ephemeral; the profiles referenced as `/tmp/gapbar-m0/shots/…` are archived in this repo
> under `docs/shots/`. The menu bar screenshots themselves were later removed from the repo for
> privacy — they show the maintainer's running apps; the pixel-run profiles are the quantitative
> evidence, and shot filenames below remain as the record of what was captured). The checkpoint log below is the process record;
> the "Findings / verdict" section at the bottom is the result. Open GitLab issues track the
> remaining probes.

# Gapbar M0 Spike Notes — macOS 27.2.1 (build 26B131, arm64)

Started 2026-12-09 ~13:10 local. These notes become `docs/SPIKE-RESULTS.md` in M1.

## Environment
- Display: 2560×1664 Retina; NSScreen.main width = 1710 pt
- Host terminal lacks **Screen Recording** (screencapture → "could not create image from display") and **Accessibility** (AX dump → kAXErrorAPIDisabled) → observation channel = user's eyes (checkpoint-based)
- Processes (all user-owned `sandro`, killable without sudo): MenuBarAgent **PID 1116**, ControlCenter 1063, SystemUIServer 1269, iStat Menus Menubar 1746 (test subject), Bartender 7 (bundle id `com.surteesstudios.Bartender`)
- MenuBarAgent: launchd label `com.apple.MenuBarAgent`, KeepAlive → killall respawns instantly

## Log evidence (BEFORE any changes)
- MenuBarAgent hosts **MenuBarItemServer** XPC: `MenuBarItemServer received connection from pid: NNNNN` — third-party apps (Ferdi, DisplayFlow, Pastebot, 1Password, Tunnelblick, FortiClient, Enpass, Nextcloud) register status items with it
- Subsystem `com.apple.menubar:statusItems`: "No server elements for status item: Optional(\"<bundle id>\")" repeatedly — MenuBarAgent manages item layout state
- Subsystem `com.apple.menubar:reveal`: mode/visibility state per space
- All values redacted `<private>` → logs can't reveal spacing numbers, only events
- Live stream running: `/usr/bin/log stream --predicate 'process == "MenuBarAgent"'` → `/tmp/gapbar-m0/menubaragent.log` (bg task bde0dd4h7). NOTE: zsh `log` builtin shadows /usr/bin/log — always use full path.

## Key state (baseline, ~13:12, pre-changes)
- `defaults read -g NSStatusItemSpacing` = **2**
- `defaults read -g NSStatusItemSelectionPadding` = **2**
- currentHost/ByHost domain: keys **absent** (verified via `defaults -currentHost read -g` + `plutil -p` on `.GlobalPreferences.plist` and ByHost `.GlobalPreferences.35CF96A7-….plist`)
- Likely writer: Bartender 7

## Checkpoint log

### T0/T1 — Bartender quit (13:19)
- Bartender 7 (PID 21574) quit via osascript; quit was clean, app gone
- Keys unchanged: global still 2/2; currentHost still absent → Bartender does NOT reset keys on quit
- MenuBarAgent PID unchanged (1116) — quit did not restart it
- **User report:** baseline (with Bartender running) = *normal/Apple-default spacing* despite key=2 → **the value 2 was NOT being rendered**. Consistent with user's complaint that Bartender misbehaves on 27.
- **User report:** after quit, *hidden icons became visible* → Bartender 7 on macOS 27 hides items via the `VisibilityRestrictionServer` API (logs showed pid 21574 spamming didActivate/didInvalidateVisibilityRestriction); quit released the restriction. Spacing itself did not change on quit.
- Log finding: Bartender's VisibilityRestriction traffic stopped immediately after quit.

### Test A — global-domain write + apply ladder (spacing only)
- Wrote `defaults write -g NSStatusItemSpacing -int 8` at ~13:20:44 (readback confirmed 8)
- `killall MenuBarAgent` at 13:20:52 → respawned as PID 75180
- User could not attribute changes by eye ("not all icons seem to have same spacing") → **switched to screenshot protocol**: user captures menu bar screenshots per state, I compare/measure them. Shots in `/tmp/gapbar-m0/shots/`.
- State after Test A step 1: global=8, currentHost=absent, MenuBarAgent restarted fresh. Bartender still quit.

### Shot A measurements (13:25:12, state: global=8, MenuBarAgent restarted 13:20:52)
- File: `/tmp/gapbar-m0/shots/A-global8-restarted.png`, 1498×76 crop of menu bar (same crop method for all shots → comparable)
- Profiler: `/tmp/gapbar-m0/colprofile.swift` (threshold 120, runs break at ≥3 empty cols); profile at `/tmp/gapbar-m0/shots/A-profile.txt`
- 42 runs; inter-item gaps range 3–53 px, highly uneven (glyph margins differ per icon) → single-shot reading unreliable, A-vs-B diff is the method
- Notable large gaps: x614→642 (27), x904→933 (28), x964→1018 (53), x1051→1086 (34), x1133→1167 (33), x1192→1239 (46)

### A-vs-B verdict (13:27) — GLOBAL DOMAIN DEAD via MenuBarAgent restart
- Shot A (global=8 + MenuBarAgent restart) vs Shot B (global key deleted + restart): **every inter-item gap pixel-identical** (31,12,19,18,8,16,12,…,53,34,33,46 all match; ±3px only where iStat live text changed)
- → writing 8 OR deleting the key in the plain global domain + MenuBarAgent restart: **no rendering effect**

### Forensics round 1 (13:28)
- `NSStatusItemSpacing`/`NSStatusItemSelectionPadding` strings: **absent** from MenuBarAgent, ControlCenter, SystemUIServer binaries
- MenuBarAgent contains: `NSStatusItemHost` (+Delegate/Listener), "Using **legacy** NSStatusItemHost preferredPosition", `NSStatusItem Preferred Position ` key prefix, `leadingItemSpacing`/`trailingItemSpacing`/`windowPadding`/`spacing`/`padding` (likely layout props or renamed keys)
- New PrivateFrameworks: **MenuBarClient.framework**, **MenuBarClientCore.framework** (not present on older macOS)
- Round-1 cache grep INVALID: /System/Volumes/Preboot/.../dyld_shared_cache_arm64e is a 736K stub; positive control (NSStatusItem) = 0 → real cache elsewhere; round 2 running
- Round 2 (13:31): real cache = split map files; `.81.dyldlinkedit` (1.6G) positive control NSStatusItem=**3 hits** (method valid there) but keys=0 — however linkedit holds symbols, not all __cstring literals → round 3 greps ALL ~55 chunk files (background ba23epxiy)
- MenuBarClient/MenuBarClientCore frameworks have **no on-disk binary** (only Info.plist + codesign) → their code lives only in the shared cache chunks; round 3 will also settle whether THEY reference the keys

### Test C (13:28:21) — Shot C verdict: NO EFFECT
- Wrote currentHost=8 AND global=8 (both readback 8); killall MenuBarAgent ControlCenter SystemUIServer; new pids 76192/76195/76194
- Shot C (13:29:11) vs Shot B: **all stable inter-item gaps identical** (31,12,19,18,8,16,12,21,…,53,34,33,46,11,11,3,19,7,3,4,4) → both-domain write + full 3-process restart: still no rendering change

### Forensics round 3 (13:33) — KEY STRINGS STILL IN OS
- Full chunk scan: **HIT in dyld_shared_cache_arm64e.03**: NSStatusItemSpacing=1, NSStatusItemSelectionPadding=1
- Context strings around hit: `NSWindowEnableGlassStyle`, **`NSSystemStatusBar`**, `NSStatusItemSpacing`, `NSStatusItemSelectionPadding`, `_displayedGrayscaleComponent`, `_setUsesToolTipsWhenTruncated…` → **this is AppKit's own status-bar code; the keys are NOT removed from AppKit on macOS 27**
- Revised hypothesis: the READER is each hosting app's own AppKit at NSStatusItem **creation time** (app launch) → explains why restarting MenuBarAgent/CC/SUS changed nothing; explains "Tahoe: third-party items need relaunch to re-render"

### Test D/E — GAPTEST client-side experiment (13:35)
- `/tmp/gapbar-m0/gaptest.swift`: accessory app, one NSStatusItem titled " GAPTEST ", prints what its process sees
- Running pid 77501 with global=8, currentHost=8; process sees spacing=8, padding=2
- Shot D = GAPTEST with keys=8; then delete both keys + relaunch gaptest → Shot E = GAPTEST at default 16
- D vs E gap around GAPTEST: differs → keys ALIVE via client-creation-time read (apply = relaunch hosting apps or logout); identical → keys dead even client-side → logout test as final confirmation, then Risk #1 fallback

### D-vs-E verdict (13:39) — KEYS ALIVE, client-side creation-time read CONFIRMED
- Shot D2 (13:33.52, currentHost=8; global had been deleted): GAPTEST text → next-icon gap = **26 px**
- Shot E (13:39.10, both keys deleted, gaptest relaunched; process saw spacing=0): same gap = **34 px**
- Delta = **+8 px = exactly 16 (default) − 8 (key)** → gap scales 1:1 with NSStatusItemSpacing; absent key renders default 16 (NOT 0 — AppKit distinguishes absent from explicit 0)
- ALL other inter-item gaps pixel-identical between D2 and E (13, 490, 28, 12, 19, 18, 8, 16, 12, 21, 28, 53, 34, 33, 46…) — those apps were never relaunched → they kept their old spacing
- **Machine verdict: keys NOT dead on macOS 27.2.1. Reader = each hosting app's own AppKit at NSStatusItem creation time. Process restarts (MenuBarAgent/CC/SUS) can never trigger a re-read; only per-app relaunch or logout re-spaces existing items.**
- Side findings: (a) `killall -9 cfprefsd` needed after `defaults` writes or fresh processes still see stale values (observed twice); (b) currentHost/ByHost domain IS read by client AppKit (Shot D rendered 8 while global was already absent); (c) explains user's baseline confusion — Bartender's global=2 was written while apps were already running, so nothing ever re-read it
- Capability-table seed for macOS 27: `domainsToWrite=[global, currentHost]`, `workingApplyMethods=[perAppRelaunch, logout]` (NOT process restarts), `needsRelaunchWorkaround=true`, `supported=true`

### Test F — domain precedence probe (13:45)
- global=4 ONLY (currentHost absent), gaptest relaunched (pid 78742, sees spacing=4)
- Predicted render: gap ≈ 22 px (= 18 base + 4) if global is read; ≈ 34 px if only currentHost is read (fallback to default 16)
- **Shot F (13:43.12): gap[4->5] = 22 px — EXACT prediction hit. Global domain IS read by client AppKit.**
- Full model confirmed across D2/E/F: rendered gap = 18 + spacing, 1:1, both domains honored (currentHost read when global absent [D], global read when currentHost absent [F]). Precedence untested, moot — Gapbar writes both.

## M0 CORE VERDICT (resolved 13:45)
**`NSStatusItemSpacing` / `NSStatusItemSelectionPadding` are ALIVE on macOS 27.2.1.** The reader is each hosting app's own AppKit, read once at NSStatusItem creation (app launch). Consequences for Gapbar:
- `supported = true` on macOS 27
- `domainsToWrite = [global, currentHost]` (both proven read; write both for coverage)
- `workingApplyMethods = [per-app relaunch, logout]` — `killall MenuBarAgent/ControlCenter/SystemUIServer` provably does NOT re-space running items (Tests A/C)
- `needsRelaunchWorkaround = true` — this IS the "Tahoe third-party items need relaunch" bug, now explained
- Rendered gap model: gap = 18px base + spacing (verified 4/8/16 → 22/26/34 px)
- Operational gotcha: `killall -9 cfprefsd` after `defaults` writes, or fresh processes read stale cached values
- Bartender conflict confirmed: it owns the same keys (wrote global=2); Gapbar must detect + warn

### Screenshot protocol (agreed with user)
- Shot A = current state (global=8 + MenuBarAgent restarted)
- Shot B = `defaults delete -g NSStatusItemSpacing` + `killall MenuBarAgent` → Apple-default reference
- A vs B: different → keys ALIVE on 27, MenuBarAgent-restart applies them (M0 pass). Identical → keys dead OR need logout → logout test decides.
- Then: currentHost-domain test, padding test, range probe — all screenshot-verified.

### Logout test (G → H, 13:45 → 13:49)
- User logged out / back in; Shot H = `/tmp/gapbar-m0/shots/H-post-login.png` (2430×70 — wider crop than G's 2238×70), profile `/tmp/gapbar-m0/shots/H-profile.txt`
- GAPTEST absent in H — **expected**: gaptest runs from the test shell (`nohup swift …`), is not a login item, died with the logout
- Bartender 7 auto-relaunched at login (it IS a login item); user quit it before H → H is Bartender-free, same as G
- **Keys survived the logout**: global 8/8 + currentHost 8/8 (re-read post-login)
- **Bartender relaunch did NOT rewrite the keys** (still 8/8, not its historical 2) → no clobber-on-launch; DriftDetector only needs to watch user-action writes / OS updates, not every Bartender start
- **G-vs-H pixel diff is NOT attributable**: the bar re-ordered across login (keyhole/wave/card moved into the left cluster, lightning moved, (i)-circle vs lock-circle/target-x differ, battery 26→23) — status items re-request preferred position at launch, and icon set differs → no clean same-icon gap pair to diff
- Clean sub-observation: system-extras gaps (battery→switch→clock = 11,11,3 in both) are **identical** G→H → Apple's own extras appear exempt from `NSStatusItemSpacing` (observation, not conclusion — verify in M1)
- **Logout-apply conclusion by construction** (pixels not needed): logout kills every user-session process → every NSStatusItem is re-created at login → creation-time read (proven in D/E/F/G) applies the current keys to everything. Logout = working apply method; combined with keys persisting across logout, the ladder's last rung is confirmed.

## Findings / verdict
1. `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` are **ALIVE on macOS 27.2.1** (build 26B131, arm64).
2. Reader = **each hosting app's own AppKit, once at NSStatusItem creation** (app launch). Restarting MenuBarAgent / ControlCenter / SystemUIServer provably does NOT re-space running items (Tests A/C); per-app relaunch and logout DO (Tests D/E/F/G + construction).
3. Rendered gap model: **gap = 18 px base + spacing**, 1:1 (verified 4/8/16 → 22/26/34 px). Absent key renders default 16, not 0 — AppKit distinguishes absent from explicit 0.
4. Both domains honored: currentHost read when global absent (D); global read when currentHost absent (F). Gapbar writes both.
5. Gotcha: `killall -9 cfprefsd` after `defaults` writes, or freshly launched processes read stale cached values (observed twice).
6. Bartender 7 owns the same keys (wrote global=2 historically) but does not rewrite them on every launch → conflict = user-action writes only; Gapbar must detect + warn.
7. macOS 27 hides via `VisibilityRestrictionServer` (Bartender's mechanism); quitting it released restrictions — v2-relevant, out of v1 scope.
8. System extras (battery/control-center/clock) gaps unchanged across logout → likely exempt from the spacing keys; confirm in M1.