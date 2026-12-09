import Foundation
import ServiceManagement

/// Launch at login via `SMAppService` — the modern replacement for the
/// deprecated `SMLoginItemSetEnabled` helper-bundle pattern. The main app
/// registers itself as a login item; no helper, no entitlement, no separate
/// bundle. The package targets macOS 26+, so the API (13+) needs no
/// availability dance.
///
/// Caveat for dev bundles: the login item points at the bundle's current
/// path. A bundle rebuilt in place keeps working; a moved or deleted bundle
/// leaves a dangling item that macOS silently skips. Release installs live
/// in /Applications (Homebrew cask), where this is a non-issue.
public enum LaunchAtLogin {
    /// Whether the app is currently registered as a login item.
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Register or unregister. Throws the underlying `SMAppService` error —
    /// e.g. when the item exists but the user must approve it under System
    /// Settings → General → Login Items first.
    public static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            guard SMAppService.mainApp.status != .enabled else { return }
            try SMAppService.mainApp.register()
        } else {
            guard SMAppService.mainApp.status == .enabled else { return }
            try SMAppService.mainApp.unregister()
        }
    }
}