import Testing
import Foundation
@testable import GapbarCore

/// The pusher mechanism's on-device behaviour is verified by hand (the lab
/// spike, M3/v2 step 3); what unit tests pin down is the arithmetic that
/// keeps us clear of the drop cliff and the settings persistence that keeps
/// hiding opt-in and sane after restarts.
@Suite("Hiding settings + shove arithmetic")
struct HidingSettingsTests {
    @Test("shove length stays a clear margin under the half-width cliff")
    func shoveLength() {
        // Measured: 10000 dropped without pushing, 730 not-drawn-but-pushing,
        // 500 drawn with a weak push — the formula keeps the 20 pt margin.
        #expect(HidingController.shoveLength(narrowestDisplayWidth: 1512) == 736)
        #expect(HidingController.shoveLength(narrowestDisplayWidth: 756) == 358)
    }

    @Test("hiding defaults to off with a 10 s auto-collapse")
    func defaults() {
        let suite = "HidingSettingsTests.defaults"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let loaded = HidingSettings.load(from: defaults)
        #expect(loaded.enabled == false)
        #expect(loaded.autoCollapseDelay == HidingSettings.defaultAutoCollapseDelay)
        #expect(loaded.hoverToExpand == true)
        #expect(loaded.collapsed == false)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("saved settings round-trip; out-of-range delays clamp, not fail")
    func roundTrip() {
        let suite = "HidingSettingsTests.roundTrip"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        var saved = HidingSettings()
        saved.enabled = true
        saved.autoCollapseDelay = 99
        saved.hoverToExpand = false
        // The collapsed flag is what survives a restart: it must persist.
        saved.collapsed = true
        saved.save(to: defaults)
        let loaded = HidingSettings.load(from: defaults)
        #expect(loaded == HidingSettings(enabled: true, autoCollapseDelay: 60,
                                         hoverToExpand: false, collapsed: true))
        defaults.removePersistentDomain(forName: suite)
    }
}