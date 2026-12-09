import Testing
import Foundation
import GapbarCore

@Suite("DriftDetector reconciliation")
struct DriftDetectorTests {
    private func detector(
        spacing: [PrefDomain: Int?] = [:],
        padding: [PrefDomain: Int?] = [:],
        desired: SpacingValues? = nil
    ) -> DriftDetector {
        let backend = MockSpacingBackend(
            capability: TestCapabilities.supported27, spacing: spacing, padding: padding
        )
        let store = MockDesiredStore()
        store.stored = desired
        return DriftDetector(backend: backend, desiredStore: store)
    }

    @Test("nothing applied yet → notYetApplied")
    func notYetApplied() {
        #expect(detector().check() == .notYetApplied)
    }

    @Test("absent keys + desired 16/16 → inSync (absent renders as 16, M0)")
    func absentKeysRenderDefault() {
        #expect(detector(desired: .appleDefault).check() == .inSync(desired: .appleDefault))
    }

    @Test("keys 8/8 + desired 8/8 → inSync")
    func inSync() {
        let d = detector(
            spacing: [.global: 8, .currentHost: 8],
            padding: [.global: 8, .currentHost: 8],
            desired: .compact
        )
        #expect(d.check() == .inSync(desired: .compact))
    }

    @Test("keys 8/8 + desired 16/16 → externallyChanged (Bartender / manual defaults)")
    func externallyChanged() {
        let d = detector(
            spacing: [.global: 8, .currentHost: 8],
            padding: [.global: 8, .currentHost: 8],
            desired: .appleDefault
        )
        if case .externallyChanged(let actual, let desired) = d.check() {
            #expect(actual.effectiveSpacing == 8)
            #expect(desired == .appleDefault)
        } else {
            Issue.record("expected externallyChanged, got \(d.check())")
        }
    }

    @Test("desired 4/4 + absent keys → externallyChanged (absent renders 16 ≠ 4)")
    func desiredNonDefaultWithAbsentKeys() {
        let d = detector(desired: .tight)
        guard case .externallyChanged = d.check() else {
            Issue.record("expected externallyChanged, got \(d.check())")
            return
        }
    }

    @Test("currentHost wins when both domains are set (drift detection honesty)")
    func currentHostPrecedence() {
        // When another tool writes only currentHost, drift detection must see
        // that value, not the stale global one. CFPreferences searches ByHost
        // before the main .GlobalPreferences.plist, so currentHost wins.
        let snapshot = SpacingSnapshot(
            spacing: [.global: 16, .currentHost: 8],
            padding: [.global: 16, .currentHost: 8]
        )
        #expect(snapshot.effectiveSpacing == 8)
        #expect(snapshot.effectivePadding == 8)

        // Reverse: if only global is set, it's used.
        let snapshot2 = SpacingSnapshot(
            spacing: [.global: 12, .currentHost: nil],
            padding: [.global: 12, .currentHost: nil]
        )
        #expect(snapshot2.effectiveSpacing == 12)
        #expect(snapshot2.effectivePadding == 12)
    }
}

@Suite("UserDefaultsDesiredStore")
struct DesiredStoreTests {
    @Test("round-trips through a scratch suite, never real keys")
    func roundTrip() throws {
        let suite = "ch.ravana.gapbar.tests.desired.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let store = UserDefaultsDesiredStore(defaults: defaults)
        #expect(store.load() == nil)
        store.save(.compact)
        #expect(store.load() == .compact)
        store.save(SpacingValues(spacing: 30, padding: 20))
        #expect(store.load() == SpacingValues(spacing: 30, padding: 20))
        store.clear()
        #expect(store.load() == nil)
    }
}

@Suite("ApplyCoordinator")
struct ApplyCoordinatorTests {
    @Test("verified write persists desired, reports guidance, and drift check agrees")
    func happyPath() throws {
        let backend = MockSpacingBackend(capability: TestCapabilities.supported27)
        let store = MockDesiredStore()
        let report = try ApplyCoordinator(backend: backend, desiredStore: store).apply(.compact)
        #expect(report.result == .appliedVerified)
        #expect(report.desiredStored)
        #expect(store.load() == .compact)
        #expect(backend.writeCount == 1)
        #expect(report.snapshotAfter?.effectiveSpacing == 8)
        #expect(!report.guidance.isEmpty)
        #expect(report.guidance.contains { $0.contains("relaunch") })
        let drift = DriftDetector(backend: backend, desiredStore: store).check()
        #expect(drift == .inSync(desired: .compact))
    }

    @Test("unsupported OS: refuse, write nothing, store nothing")
    func refusal() throws {
        let backend = MockSpacingBackend(capability: TestCapabilities.unsupported)
        let store = MockDesiredStore()
        let report = try ApplyCoordinator(backend: backend, desiredStore: store).apply(.tight)
        guard case .failed = report.result else {
            Issue.record("expected failed, got \(report.result)")
            return
        }
        #expect(backend.writeCount == 0)
        #expect(store.load() == nil)
        #expect(!report.desiredStored)
    }
}

@Suite("ProcessRestarter")
struct ProcessRestarterTests {
    @Test("candidate list excludes com.apple.* and sorts")
    func candidates() {
        let session = MockAppSession(running: ["com.apple.dock", "com.example.thirdparty", "ch.ravana.other"])
        #expect(ProcessRestarter(session: session).thirdPartyRunningBundleIdentifiers()
            == ["ch.ravana.other", "com.example.thirdparty"])
    }

    @Test("system app refused, running app relaunched, not-running app skipped")
    func outcomes() {
        let session = MockAppSession(running: ["com.apple.dock", "ch.ravana.other"])
        let outcomes = ProcessRestarter(session: session).relaunch([
            "com.apple.dock", "ch.ravana.other", "com.example.gone",
        ])
        #expect(outcomes["com.apple.dock"] == .refusedSystemApp)
        #expect(outcomes["ch.ravana.other"] == .relaunched)
        #expect(outcomes["com.example.gone"] == .notRunning)
        #expect(session.terminated == ["ch.ravana.other"])
        // launched is now [(bundleID: String, url: URL?)], so check the bundleID field.
        #expect(session.launched.map(\.bundleID) == ["ch.ravana.other"])
        #expect(session.running.contains("com.apple.dock"))
    }
}