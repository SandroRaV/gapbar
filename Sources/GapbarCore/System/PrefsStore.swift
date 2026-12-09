import Foundation

/// Thin, testable wrapper over the system preferences for the two domains the
/// spacing keys live in.
///
/// Engine: `/usr/bin/defaults` invoked with a fixed argument vector (no shell).
/// The approved plan preferred CFPreferences; we ship the `defaults` engine for
/// v1 because its invocations are exactly the ones M0 verified against the real
/// plists (`defaults read -g`, `defaults -currentHost read -g`, …), while the
/// CFPreferences domain-mapping was left as an M0 open item. `PrefsStore` is the
/// seam: swapping the engine behind this protocol later touches one file.
///
/// Unit tests use `.scratch(appIdentifier:)` so they never touch real system keys.
public struct PrefsStore: Sendable {
    public enum Scope: Sendable {
        case system
        case scratch(appIdentifier: String)
    }

    public enum PrefsStoreError: Error, CustomStringConvertible {
        case commandFailed(String)
        public var description: String { "defaults command failed: \(commandDescription)" }
        var commandDescription: String {
            switch self {
            case .commandFailed(let description): description
            }
        }
    }

    public let scope: Scope

    public init(scope: Scope = .system) {
        self.scope = scope
    }

    /// Returns nil when the key is absent in the domain.
    public func readInteger(_ key: String, in domain: PrefDomain) -> Int? {
        let (status, out, _) = run(arguments(for: .read(key), domain)) ?? (-1, "", "")
        guard status == 0 else { return nil }
        return Int(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func writeInteger(_ value: Int, key: String, in domain: PrefDomain) throws {
        let args = arguments(for: .write(value, key), domain)
        let (status, _, _) = run(args) ?? (-1, "", "")
        guard status == 0 else { throw PrefsStoreError.commandFailed(args.joined(separator: " ")) }
    }

    /// Idempotent: `defaults delete` exits 1 with "Could not find key" /
    /// "Domain ... not found" when the key is already absent, which is the
    /// desired end state for a reset — treat only that as success so genuine
    /// failures (permissions etc.) still throw.
    public func remove(_ key: String, in domain: PrefDomain) throws {
        let args = arguments(for: .remove(key), domain)
        let (status, _, stderr) = run(args) ?? (-1, "", "")
        if status == 0 { return }
        let alreadyAbsent = stderr.contains("Could not find") || stderr.contains("not found")
        guard !alreadyAbsent else { return }
        throw PrefsStoreError.commandFailed(args.joined(separator: " "))
    }

    // MARK: - Argument vectors

    private enum Op {
        case read(String)
        case write(Int, String)
        case remove(String)
    }

    private func arguments(for op: Op, _ domain: PrefDomain) -> [String] {
        switch (scope, op, domain) {
        case (.system, .read(let key), .global):
            return ["read", "-g", key]
        case (.system, .read(let key), .currentHost):
            return ["-currentHost", "read", "-g", key]
        case (.system, .write(let value, let key), .global):
            return ["write", "-g", key, "-int", String(value)]
        case (.system, .write(let value, let key), .currentHost):
            return ["-currentHost", "write", "-globalDomain", key, "-int", String(value)]
        case (.system, .remove(let key), .global):
            return ["delete", "-g", key]
        case (.system, .remove(let key), .currentHost):
            return ["-currentHost", "delete", "-globalDomain", key]
        case (.scratch(let app), .read(let key), _):
            return ["read", app, key]
        case (.scratch(let app), .write(let value, let key), _):
            return ["write", app, key, "-int", String(value)]
        case (.scratch(let app), .remove(let key), _):
            return ["delete", app, key]
        }
    }

    private func run(_ arguments: [String]) -> (status: Int32, stdout: String, stderr: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            process.terminationStatus,
            String(data: out, encoding: .utf8) ?? "",
            String(data: err, encoding: .utf8) ?? ""
        )
    }
}