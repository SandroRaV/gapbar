import Foundation

/// The v1 backend: the two hidden `NSStatusItem*` preference keys.
public struct KeysBackend: SpacingBackend {
    public static let spacingKey = "NSStatusItemSpacing"
    public static let paddingKey = "NSStatusItemSelectionPadding"

    public let capability: BackendCapability
    private let store: PrefsStore

    public init(capability: BackendCapability, store: PrefsStore = PrefsStore()) {
        self.capability = capability
        self.store = store
    }

    public func read() throws -> SpacingSnapshot {
        var spacing: [PrefDomain: Int?] = [:]
        var padding: [PrefDomain: Int?] = [:]
        for domain in PrefDomain.allCases {
            spacing[domain] = store.readInteger(KeysBackend.spacingKey, in: domain)
            padding[domain] = store.readInteger(KeysBackend.paddingKey, in: domain)
        }
        return SpacingSnapshot(spacing: spacing, padding: padding)
    }

    @discardableResult
    public func write(_ values: SpacingValues) throws -> ApplyResult {
        // Defensive re-clamp: SpacingValues already clamps at init, but the write
        // path stays safe if a future caller ever bypasses the type.
        let safe = SpacingValues(spacing: values.spacing, padding: values.padding)
        do {
            for domain in capability.domainsToWrite {
                try store.writeInteger(safe.spacing, key: KeysBackend.spacingKey, in: domain)
                try store.writeInteger(safe.padding, key: KeysBackend.paddingKey, in: domain)
            }
        } catch {
            return .failed(reason: "\(error)")
        }
        // Write-verify: re-read through the same path before claiming success.
        let snapshot = try read()
        for domain in capability.domainsToWrite {
            if (snapshot.spacing[domain] ?? nil) != safe.spacing {
                return .writtenUnverified(reason: "\(domain.rawValue) spacing did not stick")
            }
            if (snapshot.padding[domain] ?? nil) != safe.padding {
                return .writtenUnverified(reason: "\(domain.rawValue) padding did not stick")
            }
        }
        return .appliedVerified
    }

    public func resetToDefaults() throws {
        for domain in capability.domainsToWrite {
            try store.remove(KeysBackend.spacingKey, in: domain)
            try store.remove(KeysBackend.paddingKey, in: domain)
        }
    }
}