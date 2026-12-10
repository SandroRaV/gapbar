import Foundation
import AppKit

/// One-shot diagnostic bundle — the artifact attached to bug reports. Both
/// `gapbar doctor` (CLI) and the app's "Copy Debug Info" menu item produce
/// this same text, so a report from either entry point is comparable.
///
/// `collect()` reads `NSScreen`, so it is `@MainActor`. The only slow part —
/// the `log show` unified-log fetch — is split out into `fetchRecentLog()`
/// (blocking, thread-safe), so the app can prefetch it off-main and hand the
/// result in; the CLI just calls `collect()` and lets it fetch inline.
public struct DebugReporter: Sendable {
    private let backend: any SpacingBackend
    private let desiredStore: any DesiredStore

    public init(backend: any SpacingBackend, desiredStore: any DesiredStore) {
        self.backend = backend
        self.desiredStore = desiredStore
    }

    /// Recent lines from this process's own unified log — e.g. the display
    /// watcher's NSLog lines, which are the only trace a reconfiguration left
    /// behind. Blocking; call from a background thread.
    public func fetchRecentLog(window: String = "1h") -> String {
        let processName = ProcessInfo.processInfo.processName
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = [
            "show",
            "--predicate", "process == \"\(processName)\"",
            "--last", window,
            "--style", "compact",
        ]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
        } catch {
            return "(unavailable: \(error.localizedDescription))"
        }
        // `log show` for one process is normally 1–3 s; hard stop at 15 s.
        let deadline = Date().addingTimeInterval(15)
        while task.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if task.isRunning {
            task.terminate()
            return "(timed out after 15 s)"
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Self.filterOwnMessages(text, window: window)
    }

    /// Keep only Gapbar's own messages (NSLog lines prefixed "Gapbar:").
    /// The unified log also carries every piece of system noise the process
    /// generates — XPC connections, SkyLight, processmanager churn — which
    /// buries the handful of lines that matter (verified against a real
    /// `gapbar doctor` run on 2026-12-10).
    public static func filterOwnMessages(_ text: String, window: String) -> String {
        let own = text.split(separator: "\n").filter { $0.contains("Gapbar:") }
        return own.isEmpty ? "(no Gapbar messages in the last \(window))" : own.joined(separator: "\n")
    }

    /// The full report. `recentLog` is `fetchRecentLog()` output (prefetched
    /// off-main by the app); pass nil to fetch inline — fine for the CLI.
    @MainActor
    public func collect(recentLog: String? = nil) -> String {
        var lines: [String] = []
        let os = OSInfo.current()
        lines.append("gapbar debug report — macOS \(os.shortString)")

        let capability = backend.capability
        lines.append("capability: supported=\(capability.supported)")
        lines.append("  domainsToWrite: \(capability.domainsToWrite.map(\.rawValue).joined(separator: ", "))")
        lines.append("  workingApplyMethods: \(capability.workingApplyMethods.map(\.rawValue).joined(separator: ", "))")
        lines.append("  needsRelaunchWorkaround: \(capability.needsRelaunchWorkaround)")
        if let note = capability.note { lines.append("  note: \(note)") }

        // Desired vs actual + the drift verdict — the two facts that decide
        // whether a spacing problem is Gapbar's, someone else's, or the OS's.
        if let desired = desiredStore.load() {
            lines.append("desired (Gapbar): spacing \(desired.spacing) / padding \(desired.padding)")
        } else {
            lines.append("desired (Gapbar): none applied yet (first run)")
        }
        lines.append("drift: \(Self.describe(DriftDetector(backend: backend, desiredStore: desiredStore).check()))")

        do {
            lines.append("keys:")
            lines.append(contentsOf: Self.snapshotLines(try backend.read()))
        } catch {
            lines.append("keys: read failed: \(error)")
        }

        let bartenderRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.surteesstudios.Bartender"
        }
        lines.append("Bartender 7 running: \(bartenderRunning ? "YES — same keys, run one tool not both" : "no")")

        // Display topology — the fact that matters most for the overlap-after-
        // unplug issue, and the one thing that changes the moment it happens.
        let screens = NSScreen.screens
        lines.append("displays (\(screens.count)):")
        for screen in screens {
            let frame = screen.frame
            let mainMarker = screen == NSScreen.main ? " (main)" : ""
            lines.append("  - \(screen.localizedName) \(Int(frame.width))×\(Int(frame.height)) pt @\(screen.backingScaleFactor)x\(mainMarker)")
        }

        lines.append("recent Gapbar log (last 1h):")
        let log = recentLog ?? fetchRecentLog()
        for line in log.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append("  \(line)")
        }

        lines.append("reminder: after manual `defaults` writes, `killall -9 cfprefsd` or fresh processes read stale values")
        return lines.joined(separator: "\n")
    }

    /// Per-domain key lines — shared with `gapbar read` output so the two
    /// artifacts never drift apart. `nil` snapshot = read failed upstream.
    public static func snapshotLines(_ snapshot: SpacingSnapshot?) -> [String] {
        guard let snapshot else { return ["  (unavailable)"] }
        var out: [String] = []
        for domain in PrefDomain.allCases {
            let spacing = snapshot.spacing[domain] ?? nil
            let padding = snapshot.padding[domain] ?? nil
            let s = spacing.map(String.init) ?? "absent"
            let p = padding.map(String.init) ?? "absent"
            out.append("  \(domain.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0)) spacing=\(s) padding=\(p)")
        }
        let effS = snapshot.effectiveSpacing.map(String.init) ?? "absent (renders 16)"
        let effP = snapshot.effectivePadding.map(String.init) ?? "absent (renders 16)"
        out.append("  effective   spacing=\(effS) padding=\(effP)")
        return out
    }

    static func describe(_ status: DriftDetector.DriftStatus) -> String {
        switch status {
        case .notYetApplied:
            return "notYetApplied"
        case .inSync(let desired):
            return "inSync (desired \(desired.spacing)/\(desired.padding))"
        case .externallyChanged(let actual, let desired):
            return "EXTERNALLY CHANGED — actual \(actual.effectiveSpacing ?? 16)/\(actual.effectivePadding ?? 16) vs desired \(desired.spacing)/\(desired.padding)"
        case .unreadable(let reason):
            return "unreadable (\(reason))"
        }
    }
}