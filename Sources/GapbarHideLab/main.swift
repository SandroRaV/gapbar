import AppKit
import GapbarCore

// GapbarHideLab — M3/v2 spike step 3: prototype of the overflow-pusher
// hiding mechanism (public API only — no private frameworks, no permissions).
//
// Mechanism (measured by CleanMenuBar on macOS 27.0, reproduced here):
// macOS 27 drops a status item once its length reaches half the display width,
// and drops everything to its left with it. A "pusher" item inflated to just
// under that cliff (narrowest display / 2 − 20 pt) is not drawn anywhere, but
// the icons to its left disappear. A visible "arrow" item created to the
// pusher's RIGHT survives the drop and toggles the state:
//
//     [ other apps' items ] [ pusher ] [ arrow ]
//
// Items are created right-to-left, so the arrow is created first. Measured
// sweet spots on a 756 pt cliff: length 730 — not drawn, but still pushes;
// length 10000 — dropped WITHOUT pushing anything (hence the −20 margin and
// the "just under" requirement).
//
// Gated by GapbarCore's HidingCapability (macOS 26+, arm64): on anything else
// it prints the note and exits without touching the menu bar.
//
// Usage:
//   GapbarHideLab              run; click the arrow to toggle; right-click → Quit
//   kill -USR1 <pid>           toggle from a script (debug hook)
//   kill -USR2 <pid>           print diagnostics to stdout (debug hook)
//   GAPBAR_FORCE_LEN=<pt>      override the pusher length (debugging)
//
// Out of scope for the spike (follow-ups if it validates): global hot key
// (Carbon RegisterEventHotKey — CleanMenuBar's ⌃⌥⌘C), hover-to-expand, auto-
// collapse, and the two-tier "always hidden" section.

let hideCapability = HidingCapability.capability(for: .overflowPusher)
guard hideCapability.supported else {
    print("GapbarHideLab: not supported on this system — \(hideCapability.note ?? "no note")")
    exit(1)
}

let app = NSApplication.shared
let delegate = LabDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // no Dock icon, like GapbarApp
app.run()