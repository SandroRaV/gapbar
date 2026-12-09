import Foundation

/// Maps OS version → backend capability. The single place a macOS change lands:
/// unverified versions get `supported: false` plus an explanatory note, and the
/// UI/CLI refuses blind writes for them.
public enum BackendSelector {
    public static func capability(for os: OSInfo) -> BackendCapability {
        switch os.major {
        case 26:
            return BackendCapability(
                supported: true,
                domainsToWrite: [.global, .currentHost],
                workingApplyMethods: [.perAppRelaunch, .logout],
                needsRelaunchWorkaround: true,
                note: "macOS 26: proven path; the Tahoe bug may require relaunching third-party apps to re-render"
            )
        case 27:
            return BackendCapability(
                supported: true,
                domainsToWrite: [.global, .currentHost],
                workingApplyMethods: [.perAppRelaunch, .logout],
                needsRelaunchWorkaround: true,
                note: "macOS 27: M0 verdict 2026-12-09 — keys alive; reader is each app's own AppKit at NSStatusItem creation; process restarts do not re-space"
            )
        default:
            return BackendCapability(
                supported: false,
                domainsToWrite: [],
                workingApplyMethods: [],
                needsRelaunchWorkaround: false,
                note: "macOS \(os.major): spacing keys not verified on this version — refusing blind writes"
            )
        }
    }

    public static func backend(for os: OSInfo = .current()) -> KeysBackend {
        KeysBackend(capability: capability(for: os))
    }
}