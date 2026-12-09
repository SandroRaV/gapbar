import Foundation

/// The two preference domains the spacing keys live in (names as the `defaults` CLI
/// reports them; M0 verified both are honored by client AppKit on macOS 27.2.1).
public enum PrefDomain: String, CaseIterable, Sendable, Codable {
    /// Plain global domain: `~/Library/Preferences/.GlobalPreferences.plist` (`defaults read -g`)
    case global
    /// Per-host domain: `~/Library/Preferences/ByHost/…` (`defaults -currentHost read -g`)
    case currentHost
}

/// Apply methods that provably re-space items on macOS 27 (M0 verdict, 2026-12-09).
///
/// Both are user-mediated: Gapbar cannot force another app to relaunch or force a
/// logout, so "Apply now" means "write the keys, then tell the user how to re-space".
/// Process restarts (MenuBarAgent / ControlCenter / SystemUIServer) are deliberately
/// absent from this enum — M0 tests A and C proved they never re-space running items.
public enum ApplyMethod: String, CaseIterable, Sendable, Codable {
    case perAppRelaunch
    case logout
}

/// Per-OS entry in the capability table. This struct is the single place a future
/// macOS change lands: unknown/newer OS versions get `supported: false` and an
/// explanatory note, never blind writes.
public struct BackendCapability: Equatable, Sendable {
    public let supported: Bool
    public let domainsToWrite: [PrefDomain]
    public let workingApplyMethods: [ApplyMethod]
    public let needsRelaunchWorkaround: Bool
    public let note: String?

    public init(
        supported: Bool,
        domainsToWrite: [PrefDomain],
        workingApplyMethods: [ApplyMethod],
        needsRelaunchWorkaround: Bool,
        note: String? = nil
    ) {
        self.supported = supported
        self.domainsToWrite = domainsToWrite
        self.workingApplyMethods = workingApplyMethods
        self.needsRelaunchWorkaround = needsRelaunchWorkaround
        self.note = note
    }
}

/// Key values observed per domain. `nil` means the key is absent in that domain
/// (which renders as Apple's default 16 — AppKit distinguishes absent from 0).
public struct SpacingSnapshot: Equatable, Sendable {
    public let spacing: [PrefDomain: Int?]
    public let padding: [PrefDomain: Int?]

    public init(spacing: [PrefDomain: Int?], padding: [PrefDomain: Int?]) {
        self.spacing = spacing
        self.padding = padding
    }

    /// The value a freshly launched client app would most likely read: currentHost
    /// preferred, global as fallback. (A throwaway-key test on macOS 27.2.1 showed
    /// CFPreferences searches the ByHost/currentHost domain before the main
    /// .GlobalPreferences.plist, so currentHost wins when both are set. Preferring
    /// currentHost keeps drift detection honest when another tool writes only that
    /// domain.)
    public var effectiveSpacing: Int? { Self.firstPresent(spacing[.currentHost] ?? nil, spacing[.global] ?? nil) }
    public var effectivePadding: Int? { Self.firstPresent(padding[.currentHost] ?? nil, padding[.global] ?? nil) }

    private static func firstPresent(_ a: Int?, _ b: Int?) -> Int? { a ?? b }
}

public protocol SpacingBackend: Sendable {
    var capability: BackendCapability { get }
    func read() throws -> SpacingSnapshot
    @discardableResult
    func write(_ values: SpacingValues) throws -> ApplyResult
    func resetToDefaults() throws
}

public enum ApplyResult: Equatable, Sendable {
    /// Keys written and re-read through the same path (never report unverified success).
    case appliedVerified
    case writtenUnverified(reason: String)
    case failed(reason: String)
}