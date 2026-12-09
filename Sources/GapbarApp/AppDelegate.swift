import AppKit
import SwiftUI
import Sparkle
import GapbarCore

/// Menu bar agent: NSStatusItem dropdown wired to GapbarCore.
///
/// Nothing here ever relaunches another app or logs the user out automatically —
/// M0's verdict makes both apply methods user-mediated; the app writes the keys
/// and tells the user how to re-space (guidance from the capability table).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var driftTimer: Timer?

    /// Sparkle 2 entry point (SUUpdater is deprecated). Automatic checks are
    /// on (Info.plist `SUEnableAutomaticChecks` = true, since the first
    /// signed release); the menu item and Settings button check on demand.
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )

    let backend = BackendSelector.backend()
    let desiredStore = UserDefaultsDesiredStore()
    lazy var coordinator = ApplyCoordinator(backend: backend, desiredStore: desiredStore)

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard crashLoopGuardPassed() else {
            NSApp.terminate(nil)
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            // Branded template glyph (Resources/menubar.png); SF Symbol fallback
            // if the bundle predates the brand assets.
            if let glyph = NSImage(named: "menubar") {
                glyph.isTemplate = true
                // The asset's natural size is 36×18 pt — too wide for a menu
                // bar this app exists to declutter. Render at 28×14 pt; the
                // @2x pixels keep it crisp at the smaller size.
                glyph.size = NSSize(width: 28, height: 14)
                button.image = glyph
            } else {
                button.image = NSImage(systemSymbolName: "arrow.left.and.right", accessibilityDescription: "Gapbar")
            }
            button.imagePosition = .imageLeading
        }
        statusItem = item
        rebuildMenu()
        startDriftPolling()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Status item + menu

    private var desired: SpacingValues? { desiredStore.load() }

    private func rebuildMenu() {
        let menu = NSMenu()
        let capability = backend.capability

        // Header: what Gapbar wants, or first-run state.
        let header = NSMenuItem()
        header.isEnabled = false
        if let desired {
            header.title = "Gapbar — desired \(desired.spacing) / \(desired.padding)"
        } else {
            header.title = "Gapbar — first run: pick a preset or open Settings"
        }
        menu.addItem(header)

        if case .externallyChanged = lastDrift {
            let warn = NSMenuItem(title: "⚠ Spacing changed externally — re-apply?", action: #selector(reapplyDesired), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        guard capability.supported else {
            let note = NSMenuItem()
            note.isEnabled = false
            note.title = capability.note ?? "Not supported on this OS yet"
            menu.addItem(note)
            menu.addItem(.separator())
            menu.addItem(makeItem("Settings…", #selector(openSettings)))
            menu.addItem(.separator())
            menu.addItem(makeItem("Check for Updates…", #selector(checkForUpdates)))
            menu.addItem(.separator())
            menu.addItem(makeItem("Quit Gapbar", #selector(quit)))
            statusItem?.menu = menu
            return
        }

        for preset in [("Apple Default (16 / 16)", SpacingValues.appleDefault),
                       ("Compact (8 / 8)", .compact),
                       ("Tight (4 / 4)", .tight)] {
            let entry = NSMenuItem(title: preset.0, action: #selector(applyPreset(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = preset.1
            if desired == preset.1 { entry.state = .on }
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(makeItem("Settings…", #selector(openSettings)))
        menu.addItem(makeItem("Reset to Apple Defaults", #selector(resetToDefaults)))
        menu.addItem(makeItem("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Gapbar", #selector(quit)))
        statusItem?.menu = menu
        // No title next to the glyph on purpose: the bar is meant to be
        // decluttered, and a running "N pt" readout only adds noise. The
        // desired values live in the menu header instead.
    }

    private func makeItem(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    // MARK: - Actions

    @objc private func applyPreset(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? SpacingValues else { return }
        applyAndReport(values)
    }

    @objc private func reapplyDesired() {
        guard let desired else { return }
        applyAndReport(desired)
    }

    private func applyAndReport(_ values: SpacingValues) {
        // Any deliberate interaction clears the crash-loop guard's memory.
        UserDefaults.standard.removeObject(forKey: Self.launchStampsKey)
        do {
            let report = try coordinator.apply(values)
            rebuildMenu()
            switch report.result {
            case .appliedVerified:
                let alert = NSAlert()
                alert.messageText = "Spacing \(values.spacing) / \(values.padding) written and verified"
                alert.informativeText = report.guidance.joined(separator: "\n")
                alert.runModal()
            case .writtenUnverified(let reason):
                presentError("Written but NOT verified: \(reason)")
            case .failed(let reason):
                presentError("Write failed: \(reason)")
            }
        } catch {
            presentError("Apply failed: \(error)")
        }
        // Refresh drift state immediately so a stale warning doesn't linger.
        pollDrift()
    }

    @objc private func resetToDefaults() {
        UserDefaults.standard.removeObject(forKey: Self.launchStampsKey)
        do {
            try backend.resetToDefaults()
            desiredStore.clear()
            lastDrift = nil
            rebuildMenu()
        } catch {
            presentError("Reset failed: \(error)")
        }
        // Refresh drift state immediately so a stale warning doesn't linger.
        pollDrift()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let model = SettingsModel(
                backend: backend, desiredStore: desiredStore, coordinator: coordinator,
                checkForUpdates: { [weak self] in self?.updaterController.checkForUpdates(nil) }
            )
            let hosting = NSHostingView(rootView: SettingsView(model: model))
            // 540 pt shows the whole form — including the confirmation line
            // that appears after Apply (content measures ~480 pt plain, ~527 pt
            // with the message) — without scrolling. The ScrollView inside the
            // view stays as a safety net for rare taller states (e.g. the
            // "changed externally" warning plus a message at once).
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 540),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Gapbar Settings"
            window.contentView = hosting
            window.center()
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func checkForUpdates() {
        // Sparkle: feed URL and signing key are configured at release time
        // (Info.plist SUFeedURL / SUPublicEDKey, see App/make-app.sh). Until
        // then the menu item exists but the feed fetch will fail — expected.
        updaterController.checkForUpdates(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Gapbar"
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: - Drift polling (30 s timer + sleep/wake + launch re-check)

    private var lastDrift: DriftDetector.DriftStatus?

    private func startDriftPolling() {
        pollDrift() // re-check on every launch (plan requirement)
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollDrift() }
        }
        RunLoop.main.add(timer, forMode: .common)
        driftTimer = timer
    }

    @objc private func systemDidWake() {
        Task { @MainActor in self.pollDrift() }
    }

    private func pollDrift() {
        // The check shells out to `defaults`; keep it off the main thread.
        let backend = self.backend
        let store = self.desiredStore
        DispatchQueue.global(qos: .utility).async {
            let status = DriftDetector(backend: backend, desiredStore: store).check()
            DispatchQueue.main.async {
                self.handleDrift(status)
            }
        }
    }

    private func handleDrift(_ status: DriftDetector.DriftStatus) {
        guard status != lastDrift else { return }
        lastDrift = status
        rebuildMenu()
    }

    // MARK: - Crash-loop guard (safeguard from the plan)
    //
    // 3 *crashes* within 60 s → reset spacing to Apple defaults, notify, and
    // quit. "Crash" = a launch whose predecessor did not exit gracefully; a
    // normal quit → reopen never trips it.

    private static let launchStampsKey = "gapbar.launchStamps"
    private static let cleanExitKey = "gapbar.cleanExit"

    func applicationWillTerminate(_ notification: Notification) {
        // Marks a graceful exit so the next launch isn't counted as a crash.
        UserDefaults.standard.set(true, forKey: Self.cleanExitKey)
    }

    private func crashLoopGuardPassed() -> Bool {
        let defaults = UserDefaults.standard
        let now = Date().timeIntervalSince1970

        // Consume the "previous instance exited gracefully" flag set in
        // applicationWillTerminate. A clean predecessor means this launch is
        // user-initiated, not part of a crash loop.
        let previousExitClean = defaults.bool(forKey: Self.cleanExitKey)
        defaults.removeObject(forKey: Self.cleanExitKey)

        var stamps = (defaults.array(forKey: Self.launchStampsKey) as? [Double]) ?? []
        stamps = stamps.filter { now - $0 < 60 }
        if previousExitClean {
            stamps = []           // no crash loop in progress
        } else {
            stamps.append(now)    // predecessor died uncleanly → crash candidate
        }
        defaults.set(stamps, forKey: Self.launchStampsKey)

        guard stamps.count >= 3 else { return true }

        // Safe mode: reset, forget the stamps (so the next launch is clean),
        // and let the caller quit.
        try? backend.resetToDefaults()
        desiredStore.clear()
        defaults.removeObject(forKey: Self.launchStampsKey)
        let alert = NSAlert()
        alert.messageText = "Gapbar detected repeated crashes"
        alert.informativeText = "Spacing was reset to Apple defaults (safe mode). Relaunch Gapbar to choose your spacing again."
        alert.runModal()
        return false
    }
}