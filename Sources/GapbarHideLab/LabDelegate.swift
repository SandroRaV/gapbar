import AppKit
import GapbarCore

/// Owns the lab's two status items and drives collapse/expand.
///
/// Deliberately minimal versus CleanMenuBar's StatusBarController: two states
/// (no "always hidden" tier), no hot key, no hover monitor, no auto-collapse,
/// no settings window. The spike question is only whether inflating the pusher
/// hides the items to its left on this macOS build.
@MainActor
final class LabDelegate: NSObject, NSApplicationDelegate {
    private var arrowItem: NSStatusItem!
    private var pusherItem: NSStatusItem!
    private var collapsed = false
    private var signalSources: [DispatchSourceSignal] = []

    /// macOS 27 drops an item once its length reaches half the display width.
    /// Size against the *narrowest* attached display — that is the one that
    /// decides whether the item survives — and stay clear of the cliff.
    private var shoveLength: CGFloat {
        if let forced = ProcessInfo.processInfo.environment["GAPBAR_FORCE_LEN"],
           let value = Double(forced) {
            return CGFloat(value)
        }
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 1512
        return (narrowest / 2) - 20
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bar = NSStatusBar.system
        // Created right-to-left: arrow first (rightmost), pusher second.
        arrowItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        pusherItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        // Unique autosave names so ⌘-dragged positions persist but never
        // collide with CleanMenuBar's position tables.
        arrowItem.autosaveName = "GapbarHideLab.arrow_v27"
        pusherItem.autosaveName = "GapbarHideLab.pusher_v27"
        // ⌘-dragging an item off the bar is persisted by macOS via its
        // autosave name; these two items are the lab's only UI, so bring them
        // back at launch.
        arrowItem.isVisible = true
        pusherItem.isVisible = true

        if let button = arrowItem.button {
            button.target = self
            button.action = #selector(arrowClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        updateAppearance()
        installSignalHandlers()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        diagnostics()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Appearance

    /// A missing SF Symbol yields a nil image, which leaves a zero-width,
    /// invisible status item the user can neither find nor drag — so always
    /// fall back to a glyph we draw ourselves.
    private static func symbol(_ name: String, _ description: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: description) ?? handleImage()
    }

    /// The pusher's drag handle: a thin vertical bar, drawn rather than looked
    /// up. It has to stay visible while the pusher is deflated, because an
    /// invisible status item cannot be ⌘-dragged into position.
    private static func handleImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 5, height: 13), flipped: false) { rect in
            NSColor.black.setFill()
            let x = rect.midX - 1
            NSBezierPath(roundedRect: NSRect(x: x, y: rect.minY, width: 2, height: rect.height),
                         xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func updateAppearance() {
        arrowItem.button?.image = Self.symbol(
            collapsed ? "chevron.left" : "chevron.right",
            collapsed ? "Expand hidden menu bar items" : "Collapse menu bar items")

        // Never set pusherItem.isVisible = false: an item that is not in the
        // bar cannot push. Hiding the pusher means inflating it (the system
        // drops it) — and the glyph MUST go while inflated, because a status
        // item button centres its image in the item's width, so a 736 pt item
        // would paint the handle mid-bar.
        pusherItem.button?.image = collapsed ? nil : Self.handleImage()
    }

    // MARK: - State

    @objc private func arrowClicked() {
        guard let event = NSApp.currentEvent else { toggle(); return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            popUpMenu()
        } else {
            toggle()
        }
    }

    private func toggle() {
        collapsed.toggle()
        applyState()
    }

    private func applyState() {
        pusherItem.length = collapsed ? shoveLength : NSStatusItem.variableLength
        updateAppearance()
        diagnostics()
    }

    /// Attaching the menu makes the next click open it; detach right
    /// afterwards so a plain left click keeps toggling instead.
    private func popUpMenu() {
        let menu = NSMenu()
        let quit = NSMenuItem(title: "Quit GapbarHideLab",
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        arrowItem.menu = menu
        arrowItem.button?.performClick(nil)
        arrowItem.menu = nil
    }

    @objc private func screenParametersChanged() {
        // Display layout changed, so the drop threshold moved with it.
        applyState()
    }

    // MARK: - Debug hooks

    private func installSignalHandlers() {
        signal(SIGUSR1, SIG_IGN)
        signal(SIGUSR2, SIG_IGN)
        let toggleSource = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        toggleSource.setEventHandler { MainActor.assumeIsolated { self.toggle() } }
        toggleSource.resume()
        let dumpSource = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        dumpSource.setEventHandler { MainActor.assumeIsolated { self.diagnostics() } }
        dumpSource.resume()
        signalSources = [toggleSource, dumpSource]
    }

    /// What is actually in effect right now — real item lengths, not intent.
    /// Printed on every state change so a terminal log records the spike.
    private func diagnostics() {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 0
        print(String(
            format: "[GapbarHideLab] collapsed=%@ shoveLength=%.0f narrowestDisplay=%.0f "
                + "arrow(len=%.0f visible=%@) pusher(len=%.0f visible=%@)",
            collapsed ? "YES" : "no", shoveLength, narrowest,
            arrowItem.length, arrowItem.isVisible ? "Y" : "N",
            pusherItem.length, pusherItem.isVisible ? "Y" : "N"))
    }
}