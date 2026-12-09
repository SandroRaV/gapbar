import Foundation
import GapbarCore

// Minimal self-check harness: no test framework, plain checks, exit code 0/1.
// This is a deliberate workaround for a Command-Line-Tools-only machine that
// ships neither XCTest.framework (Xcode-only) nor a working swift-testing
// macro plugin (CLT has libTestingMacros.dylib but SwiftDriver does not load
// it). Once Xcode is installed, migrate to XCTest and keep these checks as-is.
//
// Run: swift run GapbarCoreTests --scratch-path /tmp/gapbar-scratch

@MainActor
func runChecks() {
    var failures: [String] = []
    var checks = 0

    func check(_ condition: Bool, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        checks += 1
        if !condition {
            failures.append("\(name) (line \(line))")
            print("FAIL: \(name) at \(file):\(line)")
        }
    }

    func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        check(actual == expected, "\(name): \(actual) != \(expected)", file: file, line: line)
    }

    // MARK: - SpacingValues clamping

    checkEqual(SpacingValues(spacing: -5, padding: 8).spacing, 0, "spacing clamps low")
    checkEqual(SpacingValues(spacing: 8, padding: -3).padding, 0, "padding clamps low")
    checkEqual(SpacingValues(spacing: 99, padding: 5).spacing, SpacingValues.spacingRange.upperBound, "spacing clamps high")
    checkEqual(SpacingValues(spacing: 5, padding: 99).padding, SpacingValues.paddingRange.upperBound, "padding clamps high")
    checkEqual(SpacingValues(spacing: 16, padding: 16).isAppleDefault, true, "16/16 is Apple default")
    checkEqual(SpacingValues(spacing: 8, padding: 8).isAppleDefault, false, "8/8 is not Apple default")
    checkEqual(SpacingValues.appleDefault.spacing, 16, "appleDefault spacing")
    checkEqual(SpacingValues.appleDefault.padding, 16, "appleDefault padding")
    checkEqual(SpacingValues.compact.spacing, 8, "compact spacing")
    checkEqual(SpacingValues.tight.padding, 4, "tight padding")

    // MARK: - OSInfo

    let current = OSInfo.current()
    check(current.major >= 25, "OSInfo.current() returns a sane major version: \(current.major)")

    // MARK: - BackendSelector capability table (macOS 26/27 supported, others refused)

    let cap26 = BackendSelector.capability(for: OSInfo(major: 26, minor: 0, patch: 0))
    check(cap26.supported, "macOS 26 supported")
    checkEqual(Set(cap26.domainsToWrite), Set(PrefDomain.allCases), "macOS 26 writes both domains")
    checkEqual(cap26.workingApplyMethods.count, 2, "macOS 26 has two working apply methods")
    checkEqual(cap26.needsRelaunchWorkaround, true, "macOS 26 needs relaunch workaround")

    let cap27 = BackendSelector.capability(for: OSInfo(major: 27, minor: 2, patch: 1))
    check(cap27.supported, "macOS 27 supported")
    check(cap27.note?.contains("M0 verdict") == true, "macOS 27 note references M0 verdict")

    for major in [25, 28, 99] {
        let cap = BackendSelector.capability(for: OSInfo(major: major, minor: 0, patch: 0))
        check(!cap.supported, "macOS \(major) refused (unverified)")
        check(cap.domainsToWrite.isEmpty, "macOS \(major) writes nothing")
        check(cap.note?.contains("refusing blind writes") == true, "macOS \(major) note explains refusal")
    }

    checkEqual(ApplyMethod.allCases.count, 2, "exactly two apply methods")
    checkEqual(Set(ApplyMethod.allCases), Set([ApplyMethod.perAppRelaunch, ApplyMethod.logout]), "apply methods are relaunch + logout")

    // MARK: - PrefsStore + KeysBackend round-trips in the scratch domain
    //
    // Each round-trip uses a unique scratch domain so tests never touch real
    // system keys and never interfere with each other.

    func scratchBackend() -> KeysBackend {
        let app = "ch.ravana.gapbar.tests.\(UUID().uuidString)"
        return KeysBackend(
            capability: BackendSelector.capability(for: current),
            store: PrefsStore(scope: .scratch(appIdentifier: app))
        )
    }

    do {
        let backend = scratchBackend()
        // Start clean: read must show both keys absent in both domains.
        let before = try backend.read()
        checkEqual(before.spacing[.global] ?? nil, nil, "scratch read: global spacing absent")
        checkEqual(before.padding[.global] ?? nil, nil, "scratch read: global padding absent")
        checkEqual(before.spacing[.currentHost] ?? nil, nil, "scratch read: currentHost spacing absent")

        // Write and verify.
        let result = try backend.write(SpacingValues(spacing: 10, padding: 12))
        checkEqual(result, ApplyResult.appliedVerified, "write verifies by re-read")
        let after = try backend.read()
        checkEqual(after.spacing[.global] ?? nil, 10, "scratch write: global spacing sticks")
        checkEqual(after.padding[.global] ?? nil, 12, "scratch write: global padding sticks")
        checkEqual(after.spacing[.currentHost] ?? nil, 10, "scratch write: currentHost spacing sticks")

        // Reset removes both keys from both domains.
        try backend.resetToDefaults()
        let reset = try backend.read()
        let allAbsent = PrefDomain.allCases.allSatisfy {
            (reset.spacing[$0] ?? nil) == nil && (reset.padding[$0] ?? nil) == nil
        }
        check(allAbsent, "reset removes both keys from all domains")
    } catch {
        check(false, "scratch round-trip threw: \(error)")
    }

    // MARK: - Mocks for reconciliation / apply / relaunch tests

    final class MockSpacingBackend: SpacingBackend, @unchecked Sendable {
        let capability: BackendCapability
        var spacing: [PrefDomain: Int?]
        var padding: [PrefDomain: Int?]
        var writeCount = 0

        init(
            capability: BackendCapability,
            spacing: [PrefDomain: Int?] = [:],
            padding: [PrefDomain: Int?] = [:]
        ) {
            self.capability = capability
            self.spacing = spacing
            self.padding = padding
        }

        func read() throws -> SpacingSnapshot { SpacingSnapshot(spacing: spacing, padding: padding) }

        func write(_ values: SpacingValues) throws -> ApplyResult {
            writeCount += 1
            for domain in capability.domainsToWrite {
                spacing[domain] = values.spacing
                padding[domain] = values.padding
            }
            return .appliedVerified
        }

        func resetToDefaults() throws {
            for domain in capability.domainsToWrite {
                spacing[domain] = nil
                padding[domain] = nil
            }
        }
    }

    final class MockDesiredStore: DesiredStore, @unchecked Sendable {
        var stored: SpacingValues?
        func load() -> SpacingValues? { stored }
        func save(_ values: SpacingValues) { stored = values }
        func clear() { stored = nil }
    }

    final class MockAppSession: ProcessRestarter.AppSession, @unchecked Sendable {
        var running: Set<String>
        var terminated: [String] = []
        var launched: [String] = []

        init(running: Set<String>) { self.running = running }

        func runningBundleIdentifiers() -> Set<String> { running }

        @discardableResult
        func terminate(_ bundleIdentifier: String) -> Bool {
            guard running.contains(bundleIdentifier) else { return false }
            terminated.append(bundleIdentifier)
            running.remove(bundleIdentifier)
            return true
        }

        @discardableResult
        func launch(_ bundleIdentifier: String) -> Bool {
            launched.append(bundleIdentifier)
            return true
        }
    }

    let supported27 = BackendSelector.capability(for: OSInfo(major: 27, minor: 2, patch: 1))
    let unsupported = BackendCapability(supported: false, domainsToWrite: [], workingApplyMethods: [], needsRelaunchWorkaround: false)

    // MARK: - DriftDetector (reconciliation state machine)

    do {
        // No desired values yet → first-run.
        let backend = MockSpacingBackend(capability: supported27)
        let store = MockDesiredStore()
        let detector = DriftDetector(backend: backend, desiredStore: store)
        checkEqual(detector.check(), DriftDetector.DriftStatus.notYetApplied, "drift: no desired → notYetApplied")

        // Keys absent + desired 16/16 → in sync (absent renders as 16, M0).
        store.save(.appleDefault)
        checkEqual(detector.check(), DriftDetector.DriftStatus.inSync(desired: .appleDefault), "drift: absent keys + desired 16 = inSync")

        // Keys 8/8 + desired 8/8 → in sync.
        let tightBackend = MockSpacingBackend(
            capability: supported27,
            spacing: [.global: 8, .currentHost: 8],
            padding: [.global: 8, .currentHost: 8]
        )
        let tightStore = MockDesiredStore()
        tightStore.save(.compact)
        let tightDetector = DriftDetector(backend: tightBackend, desiredStore: tightStore)
        checkEqual(tightDetector.check(), DriftDetector.DriftStatus.inSync(desired: .compact), "drift: keys 8/8 + desired 8 = inSync")

        // Keys 8/8 + desired 16/16 → externally changed (Bartender/manual defaults).
        let defaultStore = MockDesiredStore()
        defaultStore.save(.appleDefault)
        let driftDetector = DriftDetector(backend: tightBackend, desiredStore: defaultStore)
        if case .externallyChanged(let actual, let desired) = driftDetector.check() {
            checkEqual(actual.effectiveSpacing ?? -1, 8, "drift: reports actual spacing")
            checkEqual(desired, .appleDefault, "drift: reports desired")
        } else {
            check(false, "drift: 8/8 vs desired 16 must be externallyChanged")
        }

        // Desired 4/4 + keys absent → externally changed (absent renders 16 ≠ 4).
        let absentBackend = MockSpacingBackend(capability: supported27)
        let tightStore2 = MockDesiredStore()
        tightStore2.save(.tight)
        let drift2 = DriftDetector(backend: absentBackend, desiredStore: tightStore2)
        if case .externallyChanged = drift2.check() {
            check(true, "drift: desired 4/4 + absent keys = externallyChanged")
        } else {
            check(false, "drift: desired 4/4 + absent keys = externallyChanged")
        }
    }

    // MARK: - UserDefaultsDesiredStore round-trip (scratch suite, never real keys)

    do {
        let suite = "ch.ravana.gapbar.tests.desired.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = UserDefaultsDesiredStore(defaults: defaults)
        checkEqual(store.load(), nil, "desired store: empty suite → nil")
        store.save(.compact)
        checkEqual(store.load(), .compact, "desired store: round-trip 8/8")
        store.save(SpacingValues(spacing: 30, padding: 20))
        checkEqual(store.load(), SpacingValues(spacing: 30, padding: 20), "desired store: round-trip clamped extremes")
        store.clear()
        checkEqual(store.load(), nil, "desired store: clear → nil")
    }

    // MARK: - ApplyCoordinator

    do {
        // Happy path: verified write persists desired and reports guidance.
        let backend = MockSpacingBackend(capability: supported27)
        let store = MockDesiredStore()
        let coordinator = ApplyCoordinator(backend: backend, desiredStore: store)
        let report = try coordinator.apply(.compact)
        checkEqual(report.result, ApplyResult.appliedVerified, "apply: verified on supported OS")
        check(report.desiredStored, "apply: desired persisted after verified write")
        checkEqual(store.load(), .compact, "apply: store holds applied values")
        checkEqual(backend.writeCount, 1, "apply: wrote once")
        checkEqual(report.snapshotAfter?.effectiveSpacing ?? -1, 8, "apply: snapshot reflects written keys")
        check(!report.guidance.isEmpty, "apply: guidance non-empty")
        check(report.guidance.contains { $0.contains("relaunch") }, "apply: guidance mentions relaunch")
        // Drift check right after apply must be in sync.
        let detector = DriftDetector(backend: backend, desiredStore: store)
        checkEqual(detector.check(), DriftDetector.DriftStatus.inSync(desired: .compact), "apply: followed by drift check = inSync")

        // Unsupported OS: refuse, write nothing, store nothing.
        let badBackend = MockSpacingBackend(capability: unsupported)
        let badStore = MockDesiredStore()
        let badCoordinator = ApplyCoordinator(backend: badBackend, desiredStore: badStore)
        let badReport = try badCoordinator.apply(.tight)
        if case .failed = badReport.result {
            check(true, "apply: unsupported OS refused")
        } else {
            check(false, "apply: unsupported OS must fail")
        }
        checkEqual(badBackend.writeCount, 0, "apply: unsupported OS wrote nothing")
        checkEqual(badStore.load(), nil, "apply: unsupported OS stored no desired")
    } catch {
        check(false, "apply threw unexpectedly: \(error)")
    }

    // MARK: - ProcessRestarter (mock session — never touches real apps)

    do {
        let session = MockAppSession(running: ["com.apple.dock", "com.example.thirdparty", "ch.ravana.other"])
        let restarter = ProcessRestarter(session: session)

        let candidates = restarter.thirdPartyRunningBundleIdentifiers()
        checkEqual(candidates, ["ch.ravana.other", "com.example.thirdparty"], "relaunch: candidate list excludes com.apple.* and sorts")

        let outcomes = restarter.relaunch([
            "com.apple.dock",
            "ch.ravana.other",
            "com.example.gone",
        ])
        checkEqual(outcomes["com.apple.dock"], ProcessRestarter.RelaunchOutcome.refusedSystemApp, "relaunch: system app refused")
        checkEqual(outcomes["ch.ravana.other"], ProcessRestarter.RelaunchOutcome.relaunched, "relaunch: running third-party app relaunched")
        checkEqual(outcomes["com.example.gone"], ProcessRestarter.RelaunchOutcome.notRunning, "relaunch: not-running app skipped")
        checkEqual(session.terminated, ["ch.ravana.other"], "relaunch: only the picked app was terminated")
        checkEqual(session.launched, ["ch.ravana.other"], "relaunch: only the picked app was launched")
        check(session.running.contains("com.apple.dock"), "relaunch: system app still running")
    }

    // MARK: - Result

    if failures.isEmpty {
        print("OK: \(checks) checks passed")
        exit(0)
    } else {
        print("\(failures.count) of \(checks) checks FAILED:")
        for failure in failures { print("  - \(failure)") }
        exit(1)
    }
}

runChecks()