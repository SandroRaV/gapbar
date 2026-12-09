import Foundation

/// v2 hiding mechanisms (docs/RESEARCH.md, "v2 (hiding) research").
///
/// Same discipline as `BackendCapability`: an unverified or unknown system
/// gets `supported: false` and an explanatory note — never a blind attempt.
public enum HidingMechanism: String, CaseIterable, Sendable, Codable {
    /// CleanMenuBar-style overflow exploit, public API only. macOS 27 drops a
    /// status item once its length reaches half the display width — and drops
    /// everything to its left with it. A "pusher" item inflated to just under
    /// that cliff is therefore not drawn anywhere, but the icons to its left
    /// disappear; a visible "arrow" item created to the pusher's right survives
    /// and toggles the state.
    case overflowPusher
    /// MenuBarClientCore assessment-mode assertion (`MBAssessmentModeAssertion`
    /// / `MBAssessmentModeConfiguration`): private API, de facto standard among
    /// hiders (Stash, MenuBarHider, Fire, Pelmet). Swapping the assertion's
    /// allow-list collapses/expands the bar.
    case assessmentMode
}

public struct HidingCapability: Equatable, Sendable {
    public let mechanism: HidingMechanism
    public let supported: Bool
    public let note: String?

    public init(mechanism: HidingMechanism, supported: Bool, note: String? = nil) {
        self.mechanism = mechanism
        self.supported = supported
        self.note = note
    }

    public static func capability(
        for mechanism: HidingMechanism,
        os: OSInfo = .current()
    ) -> HidingCapability {
        switch mechanism {
        case .overflowPusher:
            #if arch(arm64)
            if os.major >= 26 {
                return HidingCapability(
                    mechanism: mechanism,
                    supported: true,
                    note: "Drop-at-half-width behaviour measured on macOS 27.0–27.2.1 "
                        + "(cliff = half the narrowest display width); CleanMenuBar "
                        + "reports macOS 26+ / arm64. On macOS 26 the classic reflow "
                        + "technique is reported to work instead — unverified here."
                )
            }
            return HidingCapability(
                mechanism: mechanism,
                supported: false,
                note: "Requires macOS 26+ (arm64)."
            )
            #else
            return HidingCapability(
                mechanism: mechanism,
                supported: false,
                note: "arm64 only (CleanMenuBar constraint; Intel unverified)."
            )
            #endif
        case .assessmentMode:
            return HidingCapability(
                mechanism: mechanism,
                supported: false,
                note: "Private API (MenuBarClientCore assessment-mode assertion). "
                    + "Open-source implementations prove it works on macOS 26/27, "
                    + "but Gapbar prototypes it in a scratch package first (M3/v2 "
                    + "spike step 4) and gates it per-OS before enabling."
            )
        }
    }
}