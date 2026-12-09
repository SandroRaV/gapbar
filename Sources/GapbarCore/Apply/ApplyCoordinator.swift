import Foundation

/// What an apply attempt produced — everything the UI needs to render the
/// result and the next step, nothing it has to re-derive.
public struct ApplyReport: Equatable, Sendable {
    public let result: ApplyResult
    /// The (defensively re-clamped) values that were attempted.
    public let desired: SpacingValues
    /// Whether the desired values were persisted after a *verified* write.
    public let desiredStored: Bool
    /// User-facing next steps, derived from the capability table.
    public let guidance: [String]
    /// System keys as they stand after the write (nil if the re-read failed).
    public let snapshotAfter: SpacingSnapshot?

    public init(
        result: ApplyResult,
        desired: SpacingValues,
        desiredStored: Bool,
        guidance: [String],
        snapshotAfter: SpacingSnapshot?
    ) {
        self.result = result
        self.desired = desired
        self.desiredStored = desiredStored
        self.guidance = guidance
        self.snapshotAfter = snapshotAfter
    }
}

/// write → verify → persist desired → report, with apply guidance from the
/// capability table. Deliberately does NOT relaunch anything automatically:
/// the only verified apply methods (M0 verdict) are disruptive and user-mediated
/// — per-app relaunch and logout. `ProcessRestarter` exists for when the user
/// picks apps in the UI.
public struct ApplyCoordinator: Sendable {
    private let backend: any SpacingBackend
    private let desiredStore: any DesiredStore

    public init(backend: any SpacingBackend, desiredStore: any DesiredStore) {
        self.backend = backend
        self.desiredStore = desiredStore
    }

    public func apply(_ values: SpacingValues) throws -> ApplyReport {
        // Defensive re-clamp: SpacingValues clamps at init, but the apply path
        // stays safe if a future caller ever bypasses the type.
        let safe = SpacingValues(spacing: values.spacing, padding: values.padding)
        let guidance = Self.guidance(for: backend.capability)

        guard backend.capability.supported else {
            return ApplyReport(
                result: .failed(reason: backend.capability.note ?? "backend unsupported on this OS"),
                desired: safe,
                desiredStored: false,
                guidance: guidance,
                snapshotAfter: try? backend.read()
            )
        }

        let result = try backend.write(safe)
        var desiredStored = false
        if case .appliedVerified = result {
            // Only a verified write becomes the new "desired" — otherwise the
            // drift detector would compare against values the system never took.
            desiredStore.save(safe)
            desiredStored = true
        }
        return ApplyReport(
            result: result,
            desired: safe,
            desiredStored: desiredStored,
            guidance: guidance,
            snapshotAfter: try? backend.read()
        )
    }

    /// Next steps for the user, from the capability table alone — no OS
    /// branching outside `BackendSelector`.
    public static func guidance(for capability: BackendCapability) -> [String] {
        var lines: [String] = []
        if capability.workingApplyMethods.contains(.perAppRelaunch) {
            lines.append("To re-space now: relaunch the apps whose menu bar icons should move — Gapbar can relaunch third-party apps for you.")
        }
        if capability.workingApplyMethods.contains(.logout) {
            lines.append("Or log out and back in: every status item re-reads the keys at login.")
        }
        if capability.needsRelaunchWorkaround {
            lines.append("Note: restarting MenuBarAgent / ControlCenter / SystemUIServer does NOT re-space running items; some items render stale until relaunched.")
        }
        return lines
    }
}