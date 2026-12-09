import Foundation

/// Where Gapbar's *desired* values live — the app's own preference domain,
/// separate from the system keys Gapbar writes (source of truth #1 in the
/// plan's reconciliation model; #2 is the live system keys, #3 is the believed
/// rendered state, which only a human screenshot can truly confirm).
public protocol DesiredStore: Sendable {
    /// nil until the user has applied something through Gapbar.
    func load() -> SpacingValues?
    func save(_ values: SpacingValues)
    func clear()
}

/// `UserDefaults`-backed desired store. Keys live in the app's own domain —
/// never in the system spacing keys.
///
/// `UserDefaults` is documented thread-safe but not marked `Sendable`;
/// `@unchecked` is safe here.
public struct UserDefaultsDesiredStore: DesiredStore, @unchecked Sendable {
    /// The app's preference domain (matches CFBundleIdentifier in App/make-app.sh).
    /// The CLI writes desired values here via `UserDefaults(suiteName:)` so the
    /// app and CLI share one store; the bundled app's `.standard` is the same domain.
    public static let appDomain = "ch.ravana.gapbar"

    private static let spacingKey = "gapbar.desiredSpacing"
    private static let paddingKey = "gapbar.desiredPadding"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> SpacingValues? {
        guard defaults.object(forKey: Self.spacingKey) != nil else { return nil }
        let spacing = defaults.integer(forKey: Self.spacingKey)
        let padding = defaults.integer(forKey: Self.paddingKey)
        return SpacingValues(spacing: spacing, padding: padding)
    }

    public func save(_ values: SpacingValues) {
        defaults.set(values.spacing, forKey: Self.spacingKey)
        defaults.set(values.padding, forKey: Self.paddingKey)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.spacingKey)
        defaults.removeObject(forKey: Self.paddingKey)
    }
}

/// Comparison of desired (app settings) vs actual (system keys) — source of
/// drift: OS updates clobbering keys, Bartender 7 fighting over the same keys,
/// or a manual `defaults write` behind Gapbar's back.
///
/// The app wires this to a 30–60 s timer plus sleep/wake and launch re-checks
/// (NSWorkspace notifications); the core type is pure so tests drive it
/// directly. Rendering note from M0: an *absent* key renders as Apple's
/// default 16, so "keys absent" only counts as in-sync when desired is 16/16.
public struct DriftDetector: Sendable {
    public enum DriftStatus: Equatable, Sendable {
        /// Nothing applied through Gapbar yet — first-run flow decides.
        case notYetApplied
        /// Rendered values match the desired ones.
        case inSync(desired: SpacingValues)
        /// System keys no longer match what Gapbar last applied.
        case externallyChanged(actual: SpacingSnapshot, desired: SpacingValues)
        /// The keys could not be read at all (cfprefsd hiccup, etc.).
        case unreadable(reason: String)
    }

    private let backend: any SpacingBackend
    private let desiredStore: any DesiredStore

    public init(backend: any SpacingBackend, desiredStore: any DesiredStore) {
        self.backend = backend
        self.desiredStore = desiredStore
    }

    public func check() -> DriftStatus {
        guard let desired = desiredStore.load() else {
            return .notYetApplied
        }
        do {
            let snapshot = try backend.read()
            // Absent keys render as Apple's default 16 (M0-verified).
            let renderedSpacing = snapshot.effectiveSpacing ?? SpacingValues.appleDefaultSpacing
            let renderedPadding = snapshot.effectivePadding ?? SpacingValues.appleDefaultPadding
            if renderedSpacing == desired.spacing && renderedPadding == desired.padding {
                return .inSync(desired: desired)
            }
            return .externallyChanged(actual: snapshot, desired: desired)
        } catch {
            // A read failure is drift the user must hear about, not silence.
            return .unreadable(reason: "\(error)")
        }
    }
}