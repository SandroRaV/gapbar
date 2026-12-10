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

    /// Settings window model — hoisted so the status-menu "display layout
    /// changed" hint can open the window *and* its relaunch sheet directly.
    lazy var settingsModel = SettingsModel(
        backend: backend, desiredStore: desiredStore, coordinator: coordinator,
        checkForUpdates: { [weak self] in self?.updaterController.checkForUpdates(nil) }
    )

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
        startDisplayWatcher()

        // Test hook for the display watcher: launch with
        // `-gapbar.selfTestDisplayWatcher` to post the screen-parameters
        // notification back to ourselves after 1 s. Exercises the full
        // watcher path (observer → debounce → gate → menu hint) without a
        // physical display change, which no test machine can fake.
        // Display *sleep* does NOT post the notification — only real
        // configuration changes (add/remove/arrange) do.
        if CommandLine.arguments.contains("-gapbar.selfTestDisplayWatcher") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                NotificationCenter.default.post(
                    name: NSApplication.didChangeScreenParametersNotification, object: nil
                )
            }
        }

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

        // Display-topology hint (issue: icons overlap after unplugging an
        // external display). Reconfiguration can re-create status items, which
        // re-read the spacing keys at creation — items created before and
        // after the change can end up with mixed gaps. The remedy is the
        // verified one (M0 verdict): relaunch the affected apps.
        if displayLayoutChanged {
            let hint = NSMenuItem(title: "⚠ Display layout changed — relaunch affected apps?", action: #selector(openRelaunchPicker), keyEquivalent: "")
            hint.target = self
            menu.addItem(hint)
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
            menu.addItem(makeItem("Copy Debug Info", #selector(copyDebugInfo)))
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
        menu.addItem(makeItem("Copy Debug Info", #selector(copyDebugInfo)))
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

    /// The menu hint's target: acknowledge the layout change, open Settings,
    /// and jump straight into the relaunch sheet. Acknowledging clears the
    /// hint — the user has been pointed at the remedy even if they cancel.
    @objc private func openRelaunchPicker() {
        displayLayoutChanged = false
        rebuildMenu()
        openSettings()
        settingsModel.openRelaunchSheet()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let model = settingsModel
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

    /// One-click bug-report artifact — same text as `gapbar doctor`
    /// (DebugReporter). The `log show` fetch blocks for seconds, so it runs
    /// off-main; collection itself touches NSScreen and must be on-main.
    @objc private func copyDebugInfo() {
        let reporter = DebugReporter(backend: backend, desiredStore: desiredStore)
        Task.detached(priority: .userInitiated) {
            let log = reporter.fetchRecentLog()
            await MainActor.run {
                let text = reporter.collect(recentLog: log)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let lineCount = text.components(separatedBy: "\n").count
                let alert = NSAlert()
                alert.messageText = "Debug info copied to the clipboard"
                alert.informativeText = "\(lineCount) lines — paste into your bug report or issue.\n\nIncludes: capability + keys, desired vs drift, display topology, Bartender check, and the last hour of Gapbar log lines."
                alert.runModal()
            }
        }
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

    // MARK: - Display topology watcher (issue: overlap after display unplug)
    //
    // Unplugging an external display reconfigures the menu bar; status items
    // that get re-created re-read NSStatusItemSpacing/SelectionPadding at
    // creation (M0 verdict), so items created before vs. after the change can
    // render with mixed gaps. Two responses, both cheap and user-mediated:
    //  1. an immediate drift check — if keys were clobbered during the
    //     reconfiguration (hypothesis H2), surface it now instead of up to
    //     30 s later;
    //  2. a menu hint pointing at the relaunch picker (the verified remedy).
    //
    // `NSApplication.didChangeScreenParametersNotification` covers display
    // add/remove/arrangement changes on the main thread — no C callback
    // bookkeeping needed. It can also fire for sleep/resolution changes;
    // that's harmless here (the drift check is idempotent and the hint is
    // gated + debounced).

    private var displayLayoutChanged = false
    private var displayWatcherDebounce: Timer?

    private func startDisplayWatcher() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func screenParametersChanged(_ notification: Notification) {
        NSLog("Gapbar: screen parameters changed — drift check + debounced display hint")
        // Immediate drift check — off-main inside pollDrift already.
        pollDrift()
        // One reconfiguration fires several notifications; coalesce them.
        displayWatcherDebounce?.invalidate()
        displayWatcherDebounce = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayWatcherDebounce = nil
                self?.noteDisplayLayoutChanged()
            }
        }
    }

    private func noteDisplayLayoutChanged() {
        // Only surface the hint when Gapbar's values are actually in play:
        // with nothing applied (or Apple defaults), re-created items read the
        // same values as before, so there is no gapbar-side mixed-gap
        // mechanism to point at. (A pure macOS reconfiguration bug — H3 —
        // can still overlap icons, but that's not ours to diagnose.)
        guard let desired, desired != SpacingValues.appleDefault else {
            // Logged for remote diagnosis (issue: overlap after display
            // unplug) — `log show --predicate 'process == "Gapbar"'`.
            NSLog("Gapbar: display layout changed; hint suppressed (nothing applied or Apple defaults)")
            return
        }
        guard !displayLayoutChanged else { return }
        displayLayoutChanged = true
        NSLog("Gapbar: display layout hint shown (desired \(desired.spacing)/\(desired.padding))")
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