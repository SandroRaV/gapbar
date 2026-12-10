import Testing
import Foundation
import GapbarCore

// DebugReporter renders text; the log fetch is injected (recentLog param), so
// nothing here shells out to `log` or touches real keys. NSScreen reads are
// safe headless (empty list → "displays (0):").

@Suite("DebugReporter")
struct DebugReporterTests {
    private func reporter(
        spacing: [PrefDomain: Int?] = [:],
        padding: [PrefDomain: Int?] = [:],
        desired: SpacingValues? = nil
    ) -> (DebugReporter, MockDesiredStore) {
        let backend = MockSpacingBackend(
            capability: TestCapabilities.supported27, spacing: spacing, padding: padding
        )
        let store = MockDesiredStore()
        store.stored = desired
        return (DebugReporter(backend: backend, desiredStore: store), store)
    }

    @MainActor @Test("first run: desired absent, drift notYetApplied, all sections present")
    func firstRun() async {
        let (rep, _) = reporter()
        let text = rep.collect(recentLog: "(none in the last 1h)")
        #expect(text.contains("gapbar debug report — macOS"))
        #expect(text.contains("capability: supported=true"))
        #expect(text.contains("desired (Gapbar): none applied yet"))
        #expect(text.contains("drift: notYetApplied"))
        #expect(text.contains("keys:"))
        #expect(text.contains("displays ("))
        #expect(text.contains("recent Gapbar log (last 1h):"))
        #expect(text.contains("(none in the last 1h)"))
        #expect(text.contains("Bartender 7 running:"))
    }

    @MainActor @Test("desired vs actual: drift verdict names both value pairs")
    func driftVerdict() async {
        let (rep, _) = reporter(
            spacing: [.global: 8, .currentHost: 8],
            padding: [.global: 8, .currentHost: 8],
            desired: .tight
        )
        let text = rep.collect(recentLog: "x")
        #expect(text.contains("desired (Gapbar): spacing 4 / padding 4"))
        #expect(text.contains("drift: EXTERNALLY CHANGED — actual 8/8 vs desired 4/4"))
    }

    @MainActor @Test("in-sync report shows the inSync verdict")
    func inSyncVerdict() async {
        let (rep, _) = reporter(
            spacing: [.global: 4, .currentHost: 4],
            padding: [.global: 4, .currentHost: 4],
            desired: .tight
        )
        let text = rep.collect(recentLog: "x")
        #expect(text.contains("drift: inSync (desired 4/4)"))
    }

    @MainActor @Test("prefetched log lines are embedded verbatim, indented")
    func logLinesEmbedded() async {
        let (rep, _) = reporter()
        let text = rep.collect(recentLog: "2026-12-10 22:17:25 Gapbar: screen parameters changed\n2026-12-10 22:17:26 Gapbar: display layout hint shown (desired 4/4)")
        #expect(text.contains("  2026-12-10 22:17:25 Gapbar: screen parameters changed"))
        #expect(text.contains("  2026-12-10 22:17:26 Gapbar: display layout hint shown (desired 4/4)"))
    }

    @Test("snapshotLines: absent keys render explicitly, present keys render values")
    func snapshotLines() {
        let absent = DebugReporter.snapshotLines(SpacingSnapshot(spacing: [:], padding: [:]))
        #expect(absent.contains { $0.contains("spacing=absent") })
        #expect(absent.contains { $0.contains("absent (renders 16)") })

        let present = DebugReporter.snapshotLines(SpacingSnapshot(
            spacing: [.global: 4], padding: [.global: 4]
        ))
        #expect(present.contains { $0.contains("global") && $0.contains("spacing=4") && $0.contains("padding=4") })
        #expect(present.contains { $0.contains("effective") && $0.contains("spacing=4") })
    }

    @Test("snapshotLines(nil) marks the section unavailable instead of crashing")
    func snapshotNil() {
        #expect(DebugReporter.snapshotLines(nil) == ["  (unavailable)"])
    }

    @Test("filterOwnMessages keeps Gapbar's lines and drops system noise")
    func filterOwnMessages() {
        let raw = """
        Timestamp               Ty Process[PID:TID]
        2026-12-10 22:20:58.836 Df gapbar[85209] [com.apple.xpc:connection] activating connection
        2026-12-10 22:17:25.500 Gapbar[1:2] Gapbar: screen parameters changed — drift check + debounced display hint
        2026-12-10 22:20:59.463 Df gapbar[85209] [com.apple.SkyLight:default] New connection
        """
        let filtered = DebugReporter.filterOwnMessages(raw, window: "1h")
        #expect(filtered == "2026-12-10 22:17:25.500 Gapbar[1:2] Gapbar: screen parameters changed — drift check + debounced display hint")

        let noiseOnly = "Timestamp  Ty Process\n2026-12-10 Df gapbar[1] [com.apple.xpc] noise"
        #expect(DebugReporter.filterOwnMessages(noiseOnly, window: "1h") == "(no Gapbar messages in the last 1h)")
        #expect(DebugReporter.filterOwnMessages("", window: "2h") == "(no Gapbar messages in the last 2h)")
    }

    @MainActor @Test("key read failure degrades to a 'read failed' line, report still renders")
    func readFailureDegrades() async {
        // A backend whose read throws: use a capability-valid mock but empty
        // domains are fine — read failure is simulated via a throwing wrapper.
        final class ThrowingBackend: SpacingBackend, @unchecked Sendable {
            let capability = TestCapabilities.supported27
            func read() throws -> SpacingSnapshot { throw NSError(domain: "test", code: 1) }
            func write(_ values: SpacingValues) throws -> ApplyResult { .appliedVerified }
            func resetToDefaults() throws {}
        }
        let store = MockDesiredStore()
        store.stored = .tight
        let text = DebugReporter(backend: ThrowingBackend(), desiredStore: store)
            .collect(recentLog: "x")
        #expect(text.contains("keys: read failed:"))
        #expect(text.contains("drift: unreadable"))
    }
}