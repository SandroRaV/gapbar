import Foundation
import AppKit
import GapbarCore

// Gapbar — menu bar spacing agent (M1 app shell).
//
// Entry point with the plan's safe-mode escape hatches *before* any UI:
//   --reset            remove both spacing keys, exit
//   GAPBAR_SAFE_MODE=1 same
// (A third hatch — hold Option at launch — needs a GUI launch path; deferred.)

if CommandLine.arguments.contains("--reset") || ProcessInfo.processInfo.environment["GAPBAR_SAFE_MODE"] == "1" {
    do {
        let backend = BackendSelector.backend()
        guard backend.capability.supported else {
            print("gapbar safe mode: backend unsupported on this OS — nothing to reset")
            exit(1)
        }
        try backend.resetToDefaults()
        UserDefaultsDesiredStore().clear()
        print("gapbar safe mode: both spacing keys removed from all domains")
        exit(0)
    } catch {
        print("gapbar safe mode: reset failed: \(error)")
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // LSUIElement agent: no Dock icon
app.run()