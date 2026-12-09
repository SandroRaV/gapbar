import Testing
import GapbarCore

@Suite("SpacingValues")
struct SpacingValuesTests {
    @Test("values clamp to safe ranges at construction")
    func clamping() {
        #expect(SpacingValues(spacing: -5, padding: 8).spacing == 0)
        #expect(SpacingValues(spacing: 8, padding: -3).padding == 0)
        #expect(SpacingValues(spacing: 99, padding: 5).spacing == SpacingValues.spacingRange.upperBound)
        #expect(SpacingValues(spacing: 5, padding: 99).padding == SpacingValues.paddingRange.upperBound)
    }

    @Test("presets and Apple-default detection")
    func presets() {
        #expect(SpacingValues(spacing: 16, padding: 16).isAppleDefault)
        #expect(!SpacingValues(spacing: 8, padding: 8).isAppleDefault)
        #expect(SpacingValues.appleDefault.spacing == 16)
        #expect(SpacingValues.appleDefault.padding == 16)
        #expect(SpacingValues.compact.spacing == 8)
        #expect(SpacingValues.tight.padding == 4)
    }

    @Test("OSInfo.current() returns a sane version")
    func osInfo() {
        let current = OSInfo.current()
        #expect(current.major >= 25)
    }
}