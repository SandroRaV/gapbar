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