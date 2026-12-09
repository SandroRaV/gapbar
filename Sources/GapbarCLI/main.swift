import Foundation
import GapbarCore
import AppKit

// gapbar read | set N [--padding M] | reset | doctor
// Diagnostics-first CLI: `doctor` output is the artifact to attach to GitHub issues.

func usage() -> Never {
    let text = """
    gapbar — menu bar spacing helper (M0-verified mechanism)

    usage:
      gapbar read                print current key values per domain
      gapbar set N [--padding M] write spacing (and padding) to every capability domain, verify
      gapbar reset               remove both keys from every domain (back to Apple defaults)
      gapbar doctor              OS, domains, key values, capability verdict, Bartender check

    """
    print(text)
    exit(2)
}

func die(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { usage() }
let backend = BackendSelector.backend()
let os = OSInfo.current()
let capability = backend.capability

func printSnapshot(_ snapshot: SpacingSnapshot) {
    for domain in PrefDomain.allCases {
        let spacing = snapshot.spacing[domain] ?? nil
        let padding = snapshot.padding[domain] ?? nil
        let s = spacing.map(String.init) ?? "absent"
        let p = padding.map(String.init) ?? "absent"
        print("  \(domain.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0)) spacing=\(s) padding=\(p)")
    }
    let effS = snapshot.effectiveSpacing.map(String.init) ?? "absent (renders 16)"
    let effP = snapshot.effectivePadding.map(String.init) ?? "absent (renders 16)"
    print("  effective   spacing=\(effS) padding=\(effP)")
}

switch command {
case "read":
    print("macOS \(os.shortString) — capability: \(capability.supported ? "supported" : "NOT supported")")
    do {
        printSnapshot(try backend.read())
    } catch {
        die("read failed: \(error)")
    }

case "set":
    guard capability.supported else {
        die("refusing to write: \(capability.note ?? "backend unsupported on this OS")")
    }
    guard arguments.count >= 2, let spacing = Int(arguments[1]) else {
        die("usage: gapbar set N [--padding M]")
    }
    var padding = SpacingValues.appleDefaultPadding
    if let idx = arguments.firstIndex(of: "--padding"), idx + 1 < arguments.count, let p = Int(arguments[idx + 1]) {
        padding = p
    } else {
        // Preserve the current padding unless explicitly overridden.
        padding = (try? backend.read())?.effectivePadding ?? SpacingValues.appleDefaultPadding
    }
    let values = SpacingValues(spacing: spacing, padding: padding)
    do {
        let result = try backend.write(values)
        switch result {
        case .appliedVerified:
            print("wrote spacing=\(values.spacing) padding=\(values.padding) to \(capability.domainsToWrite.map(\.rawValue).joined(separator: " + ")) — verified by re-read")
            print("apply: relaunch the affected apps or log out to re-space running items.")
            print("note: restarting MenuBarAgent/ControlCenter/SystemUIServer does NOT re-space on macOS 27 (M0 verdict).")
            // Keep the app's desired store in sync so it doesn't report drift after a
            // CLI write (the app reads desired values from this domain).
            if let appDefaults = UserDefaults(suiteName: UserDefaultsDesiredStore.appDomain) {
                UserDefaultsDesiredStore(defaults: appDefaults).save(values)
            }
        case .writtenUnverified(let reason):
            die("written but NOT verified: \(reason)")
        case .failed(let reason):
            die("write failed: \(reason)")
        }
    } catch {
        die("write failed: \(error)")
    }

case "reset":
    guard capability.supported else {
        die("refusing to write: \(capability.note ?? "backend unsupported on this OS")")
    }
    do {
        try backend.resetToDefaults()
        // Clear the app's desired store too, so it doesn't report drift against
        // the now-absent keys.
        if let appDefaults = UserDefaults(suiteName: UserDefaultsDesiredStore.appDomain) {
            UserDefaultsDesiredStore(defaults: appDefaults).clear()
        }
        let snapshot = try backend.read()
        let allAbsent = PrefDomain.allCases.allSatisfy { (snapshot.spacing[$0] ?? nil) == nil && (snapshot.padding[$0] ?? nil) == nil }
        if allAbsent {
            print("both keys removed from all domains — Apple defaults (16/16) will render at next app relaunch / login")
        } else {
            printSnapshot(snapshot)
            die("reset incomplete — keys still present")
        }
    } catch {
        die("reset failed: \(error)")
    }

case "doctor":
    print("gapbar doctor — macOS \(os.shortString)")
    print("capability: supported=\(capability.supported)")
    print("  domainsToWrite: \(capability.domainsToWrite.map(\.rawValue).joined(separator: ", "))")
    print("  workingApplyMethods: \(capability.workingApplyMethods.map(\.rawValue).joined(separator: ", "))")
    print("  needsRelaunchWorkaround: \(capability.needsRelaunchWorkaround)")
    if let note = capability.note { print("  note: \(note)") }
    do {
        print("keys:")
        printSnapshot(try backend.read())
    } catch {
        print("keys: read failed: \(error)")
    }
    let bartenderRunning = NSWorkspace.shared.runningApplications.contains {
        $0.bundleIdentifier == "com.surteesstudios.Bartender"
    }
    print("Bartender 7 running: \(bartenderRunning ? "YES — same keys, run one tool not both" : "no")")
    print("reminder: after manual `defaults` writes, `killall -9 cfprefsd` or fresh processes read stale values")

default:
    usage()
}