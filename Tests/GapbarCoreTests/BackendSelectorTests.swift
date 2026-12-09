import Testing
import GapbarCore

@Suite("BackendSelector capability table")
struct BackendSelectorTests {
    @Test("macOS 26 is supported with both domains and both apply methods")
    func macOS26() {
        let cap = BackendSelector.capability(for: OSInfo(major: 26, minor: 0, patch: 0))
        #expect(cap.supported)
        #expect(Set(cap.domainsToWrite) == Set(PrefDomain.allCases))
        #expect(cap.workingApplyMethods.count == 2)
        #expect(cap.needsRelaunchWorkaround)
    }

    @Test("macOS 27 carries the M0 verdict note")
    func macOS27() {
        let cap = BackendSelector.capability(for: OSInfo(major: 27, minor: 2, patch: 1))
        #expect(cap.supported)
        #expect(cap.note?.contains("M0 verdict") == true)
    }

    @Test("unverified OS versions refuse blind writes")
    func unverifiedVersions() {
        for major in [25, 28, 99] {
            let cap = BackendSelector.capability(for: OSInfo(major: major, minor: 0, patch: 0))
            #expect(!cap.supported, "macOS \(major) must be unsupported")
            #expect(cap.domainsToWrite.isEmpty, "macOS \(major) must write nothing")
            #expect(cap.note?.contains("refusing blind writes") == true, "macOS \(major) note must explain refusal")
        }
    }

    @Test("exactly two apply methods: relaunch + logout")
    func applyMethods() {
        #expect(ApplyMethod.allCases.count == 2)
        #expect(Set(ApplyMethod.allCases) == Set([ApplyMethod.perAppRelaunch, ApplyMethod.logout]))
    }
}