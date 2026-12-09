import AppKit

// Gapbar M0 test harness: creates one NSStatusItem so we can measure the
// rendered gap around it under different key states.
// The item's AppKit (in THIS process) reads NSStatusItemSpacing at creation
// time if the client-side-read hypothesis is correct.

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// What does this process see in the global domain right now?
let d = UserDefaults.standard
print("gaptest: NSStatusItemSpacing visible to this process = \(d.integer(forKey: "NSStatusItemSpacing"))")
print("gaptest: NSStatusItemSelectionPadding visible = \(d.integer(forKey: "NSStatusItemSelectionPadding"))")
fflush(stdout)

let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
item.button?.title = " GAPTEST "
print("gaptest: status item created, running")
fflush(stdout)

app.run()