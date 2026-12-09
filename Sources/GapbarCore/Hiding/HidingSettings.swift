import Foundation

/// User preferences for menu bar hiding, persisted in the app's UserDefaults.
/// Hiding is OFF by default: it moves the whole menu bar through undocumented
/// overflow behaviour, so it has to be an explicit opt-in.
public struct HidingSettings: Equatable, Sendable {
    /// Master switch for the overflow-pusher mechanism.
    public var enabled: Bool
    /// Idle seconds after an expansion before it collapses again.
    public var autoCollapseDelay: TimeInterval
    /// Expand on hover near the arrow item (global mouse monitor, no
    /// Accessibility permission needed).
    public var hoverToExpand: Bool

    public static let defaultAutoCollapseDelay: TimeInterval = 10
    public static let autoCollapseDelayRange: ClosedRange<TimeInterval> = 5...60

    /// Delays outside the range are clamped rather than rejected: a garbage
    /// persisted value must not produce an unusable setting.
    public init(enabled: Bool = false,
                autoCollapseDelay: TimeInterval = HidingSettings.defaultAutoCollapseDelay,
                hoverToExpand: Bool = true) {
        self.enabled = enabled
        self.autoCollapseDelay = min(max(autoCollapseDelay,
                                         HidingSettings.autoCollapseDelayRange.lowerBound),
                                     HidingSettings.autoCollapseDelayRange.upperBound)
        self.hoverToExpand = hoverToExpand
    }

    private enum Key {
        static let enabled = "GapbarHidingEnabled"
        static let delay = "GapbarHidingAutoCollapseDelay"
        static let hover = "GapbarHidingHoverToExpand"
    }

    public static func load(from defaults: UserDefaults = .standard) -> HidingSettings {
        // A stored 0 for the delay means "never set" (bool/double default),
        // so fall back to the default instead of letting init clamp 0 → 5.
        let storedDelay = defaults.double(forKey: Key.delay)
        return HidingSettings(
            enabled: defaults.bool(forKey: Key.enabled),
            autoCollapseDelay: storedDelay == 0 ? defaultAutoCollapseDelay : storedDelay,
            hoverToExpand: defaults.object(forKey: Key.hover) == nil
                ? true
                : defaults.bool(forKey: Key.hover)
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: Key.enabled)
        defaults.set(autoCollapseDelay, forKey: Key.delay)
        defaults.set(hoverToExpand, forKey: Key.hover)
    }
}