import Foundation
import AppKit

/// Per-app relaunch is the verified "apply now" path on macOS 26/27 (M0 verdict:
/// restarting MenuBarAgent / ControlCenter / SystemUIServer never re-spaces
/// running items — each app's own AppKit reads the keys at `NSStatusItem`
/// creation). This type provides the mechanism; choosing *which* apps to
/// relaunch is the UI's job (they are the user's apps — relaunching is
/// disruptive, so nothing here is ever called automatically).
///
/// Apple system processes are refused: bundle ids starting with `com.apple.`
/// are excluded both because relaunching them is disruptive and because M0
/// proved restarting the menu-bar processes has no effect on spacing.
public struct ProcessRestarter: Sendable {
    public enum RelaunchOutcome: Equatable, Sendable {
        case relaunched
        case notRunning
        case refusedSystemApp
        /// The app refused or timed out on a graceful quit (e.g. unsaved-changes
        /// dialog). Never SIGKILLed; the user must quit it, then relaunch.
        case didNotQuit
        case failed(String)
    }

    /// Injectable so tests never touch real applications.
    public protocol AppSession: Sendable {
        func runningBundleIdentifiers() -> Set<String>
        /// Bundle URL of the running instance, for a faithful relaunch.
        /// `open -b` can resolve to a different copy; capturing the URL before
        /// terminate ensures we restart the exact bundle the user was using.
        func bundleURL(_ bundleIdentifier: String) -> URL?
        /// Asks the app to quit gracefully (SIGTERM semantics) and waits for it
        /// to leave the process table (up to 5 s — call from a background
        /// thread). Returns false if it never exited.
        @discardableResult
        func terminate(_ bundleIdentifier: String) -> Bool
        /// Launches the app (fresh start). When `url` is non-nil (the bundle that
        /// was running), that exact bundle is launched; otherwise falls back to
        /// the bundle id. Returns false on failure.
        @discardableResult
        func launch(_ bundleIdentifier: String, at url: URL?) -> Bool
    }

    public let session: AppSession

    public init(session: AppSession = LiveAppSession()) {
        self.session = session
    }

    public static func isSystemApp(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier.hasPrefix("com.apple.")
    }

    /// Third-party running apps — the candidate list for the UI's relaunch picker.
    /// Gapbar cannot know which of these actually own status items (no
    /// Accessibility permission in v1), so the list is "all third-party apps",
    /// filtered by the user's choice.
    public func thirdPartyRunningBundleIdentifiers() -> [String] {
        session.runningBundleIdentifiers()
            .filter { !Self.isSystemApp($0) }
            .sorted()
    }

    /// Terminate then relaunch each app. Order within one app: terminate →
    /// launch. An app that is not running is reported `.notRunning` and left
    /// alone (nothing to re-space).
    public func relaunch(_ bundleIdentifiers: [String]) -> [String: RelaunchOutcome] {
        var outcomes: [String: RelaunchOutcome] = [:]
        for bundleID in bundleIdentifiers {
            outcomes[bundleID] = relaunchOne(bundleID)
        }
        return outcomes
    }

    private func relaunchOne(_ bundleID: String) -> RelaunchOutcome {
        guard !Self.isSystemApp(bundleID) else { return .refusedSystemApp }
        guard session.runningBundleIdentifiers().contains(bundleID) else { return .notRunning }
        // Capture the running bundle's URL BEFORE quitting, so the relaunch starts
        // the same copy (open -b can otherwise resolve to a different one).
        let url = session.bundleURL(bundleID)
        guard session.terminate(bundleID) else { return .didNotQuit }
        guard session.launch(bundleID, at: url) else { return .failed("relaunch failed") }
        return .relaunched
    }
}

/// Live implementation over NSWorkspace / NSRunningApplication / `/usr/bin/open`.
public struct LiveAppSession: ProcessRestarter.AppSession {
    public init() {}

    public func runningBundleIdentifiers() -> Set<String> {
        // Skip background-only helpers (activationPolicy .prohibited): updaters,
        // XPC hosts, launch agents. Menu bar apps are .accessory and stay listed.
        Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited }
            .compactMap(\.bundleIdentifier))
    }

    public func bundleURL(_ bundleIdentifier: String) -> URL? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.bundleURL
    }

    @discardableResult
    public func terminate(_ bundleIdentifier: String) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard !apps.isEmpty else { return false }
        for app in apps { app.terminate() }
        // Poll up to 5 s for a graceful exit; a hung app is reported as failure
        // rather than SIGKILLed (never kill a user's app with prejudice).
        for _ in 0..<50 {
            Thread.sleep(forTimeInterval: 0.1)
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
                return true
            }
        }
        return false
    }

    @discardableResult
    public func launch(_ bundleIdentifier: String, at url: URL?) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let url {
            // Relaunch the exact bundle that was running.
            process.arguments = [url.path]
        } else {
            // Fallback to bundle id (should not happen in normal flow).
            process.arguments = ["-b", bundleIdentifier]
        }
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}