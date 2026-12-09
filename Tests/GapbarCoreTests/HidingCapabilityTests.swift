import Testing
@testable import GapbarCore

@Suite("Hiding capability table")
struct HidingCapabilityTests {
    @Test func overflowPusherGatedOnOSAndArch() {
        #if arch(arm64)
        let modern = HidingCapability.capability(for: .overflowPusher, os: OSInfo(major: 27, minor: 2, patch: 1))
        #expect(modern.supported)
        #expect(modern.note != nil)

        let boundary = HidingCapability.capability(for: .overflowPusher, os: OSInfo(major: 26, minor: 0, patch: 0))
        #expect(boundary.supported)

        let older = HidingCapability.capability(for: .overflowPusher, os: OSInfo(major: 25, minor: 6, patch: 0))
        #expect(!older.supported)
        #expect(older.note != nil)
        #endif
    }

    @Test func assessmentModeIsNeverBlindlyEnabled() {
        // Private API: the table must refuse on every OS until the scratch
        // prototype (spike step 4) and a per-OS gate land.
        for major in [25, 26, 27, 28] {
            let cap = HidingCapability.capability(for: .assessmentMode, os: OSInfo(major: major, minor: 0, patch: 0))
            #expect(!cap.supported, "assessmentMode must not be supported on macOS \(major) yet")
            #expect(cap.note != nil)
        }
    }
}