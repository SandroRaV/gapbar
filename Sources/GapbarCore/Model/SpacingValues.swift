import Foundation

/// Desired spacing/padding values, clamped to safe bounds at construction.
///
/// Safeguard from the approved plan ("menu bar must never become unusable"):
/// an out-of-range `SpacingValues` cannot exist, so no write path can produce
/// negative or absurd gaps. `KeysBackend` re-clamps defensively anyway.
public struct SpacingValues: Equatable, Sendable, Codable {
    public static let spacingRange: ClosedRange<Int> = 0...30
    public static let paddingRange: ClosedRange<Int> = 0...20

    public static let appleDefaultSpacing = 16
    public static let appleDefaultPadding = 16

    public let spacing: Int
    public let padding: Int

    public init(spacing: Int, padding: Int) {
        self.spacing = min(max(spacing, Self.spacingRange.lowerBound), Self.spacingRange.upperBound)
        self.padding = min(max(padding, Self.paddingRange.lowerBound), Self.paddingRange.upperBound)
    }

    public static let appleDefault = SpacingValues(spacing: 16, padding: 16)
    public static let compact = SpacingValues(spacing: 8, padding: 8)
    public static let tight = SpacingValues(spacing: 4, padding: 4)

    public var isAppleDefault: Bool { self == .appleDefault }
}