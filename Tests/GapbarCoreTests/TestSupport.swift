import Foundation
import GapbarCore

// Shared fakes for the reconciliation / apply / relaunch suites. None of
// these touch real system keys or real applications.

/// In-memory `SpacingBackend` whose stored values the test controls directly.
final class MockSpacingBackend: SpacingBackend, @unchecked Sendable {
    let capability: BackendCapability
    var spacing: [PrefDomain: Int?]
    var padding: [PrefDomain: Int?]
    var writeCount = 0

    init(
        capability: BackendCapability,
        spacing: [PrefDomain: Int?] = [:],
        padding: [PrefDomain: Int?] = [:]
    ) {
        self.capability = capability
        self.spacing = spacing
        self.padding = padding
    }

    func read() throws -> SpacingSnapshot { SpacingSnapshot(spacing: spacing, padding: padding) }

    func write(_ values: SpacingValues) throws -> ApplyResult {
        writeCount += 1
        for domain in capability.domainsToWrite {
            spacing[domain] = values.spacing
            padding[domain] = values.padding
        }
        return .appliedVerified
    }

    func resetToDefaults() throws {
        for domain in capability.domainsToWrite {
            spacing[domain] = nil
            padding[domain] = nil
        }
    }
}

final class MockDesiredStore: DesiredStore, @unchecked Sendable {
    var stored: SpacingValues?
    func load() -> SpacingValues? { stored }
    func save(_ values: SpacingValues) { stored = values }
    func clear() { stored = nil }
}

final class MockAppSession: ProcessRestarter.AppSession, @unchecked Sendable {
    var running: Set<String>
    var terminated: [String] = []
    var launched: [(bundleID: String, url: URL?)] = []
    var bundleURLs: [String: URL] = [:]

    init(running: Set<String>) { self.running = running }

    func runningBundleIdentifiers() -> Set<String> { running }

    func bundleURL(_ bundleIdentifier: String) -> URL? {
        bundleURLs[bundleIdentifier]
    }

    @discardableResult
    func terminate(_ bundleIdentifier: String) -> Bool {
        guard running.contains(bundleIdentifier) else { return false }
        terminated.append(bundleIdentifier)
        running.remove(bundleIdentifier)
        return true
    }

    @discardableResult
    func launch(_ bundleIdentifier: String, at url: URL?) -> Bool {
        launched.append((bundleID: bundleIdentifier, url: url))
        return true
    }
}

enum TestCapabilities {
    static let supported27 = BackendSelector.capability(for: OSInfo(major: 27, minor: 2, patch: 1))
    static let unsupported = BackendCapability(
        supported: false, domainsToWrite: [], workingApplyMethods: [], needsRelaunchWorkaround: false
    )
}