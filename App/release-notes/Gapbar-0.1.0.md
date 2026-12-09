First public release.

- Adjust the gaps between menu bar icons (`NSStatusItemSpacing` /
  `NSStatusItemSelectionPadding`) from a menu bar agent and a SwiftUI
  settings window; presets plus free sliders.
- Drift detection: warns when the keys change behind your back (another
  spacing tool, an OS update, manual `defaults` writes) and offers to
  re-apply.
- Safe mode: `Gapbar --reset` restores Apple defaults without UI.
- No permissions required — Gapbar writes two user-writable preference
  keys and nothing else.
- Sparkle update checks are wired but automatic checks are off in this
  release; use "Check for Updates…" in the Gapbar menu.