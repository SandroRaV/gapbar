import Testing
import Foundation
import GapbarCore

@Suite("PrefsStore + KeysBackend scratch round-trips")
struct PrefsStoreTests {
    /// Each test gets a unique scratch app domain — never touches real
    /// system keys, never interferes with other tests.
    private func scratchBackend() -> KeysBackend {
        let app = "ch.ravana.gapbar.tests.\(UUID().uuidString)"
        return KeysBackend(
            capability: TestCapabilities.supported27,
            store: PrefsStore(scope: .scratch(appIdentifier: app))
        )
    }

    @Test("read reports absent keys in a fresh scratch domain")
    func readAbsent() throws {
        let snapshot = try scratchBackend().read()
        for domain in PrefDomain.allCases {
            #expect(snapshot.spacing[domain] ?? nil == nil)
            #expect(snapshot.padding[domain] ?? nil == nil)
        }
    }

    @Test("write sticks and verifies by re-read")
    func writeVerify() throws {
        let backend = scratchBackend()
        let result = try backend.write(SpacingValues(spacing: 10, padding: 12))
        #expect(result == .appliedVerified)
        let after = try backend.read()
        for domain in PrefDomain.allCases {
            #expect(after.spacing[domain] ?? nil == 10)
            #expect(after.padding[domain] ?? nil == 12)
        }
    }

    @Test("reset removes both keys; delete of an absent key is idempotent")
    func resetIdempotent() throws {
        let backend = scratchBackend()
        try backend.write(SpacingValues(spacing: 10, padding: 12))
        // In the scratch scope both preference domains map to the same app
        // domain, so the reset loop deletes each key twice — the second
        // `defaults delete` exits 1 ("Could not find key") and must not throw.
        try backend.resetToDefaults()
        try backend.resetToDefaults() // second reset on an already-clean domain
        let reset = try backend.read()
        let allAbsent = PrefDomain.allCases.allSatisfy {
            (reset.spacing[$0] ?? nil) == nil && (reset.padding[$0] ?? nil) == nil
        }
        #expect(allAbsent)
    }
}