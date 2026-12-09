// M3/v2 spike: LIVE assessment-mode assertion experiment.
//
// Question: does activating an MBAssessmentModeAssertion with an empty
// allow-list collapse the menu bar on this build, and does `invalidate`
// restore it? (The de facto-standard hiding mechanism — Stash/MenuBarHider.)
//
// Modes:
//   inspect            print the configuration's property encodings (zero risk)
//   activate [secs]    activate an empty allow-list, hold, then invalidate
//                      (default 8 s). Expected: bar goes empty, then returns.
//
// Safety: the assertion is ALWAYS invalidated — finally-path timer, SIGINT and
// SIGTERM handlers, and process death drops the XPC connection. If the bar
// ever stays collapsed after this exits: `killall MenuBarAgent` (M0-proven
// safe) or log out.
//
// Run: swift /path/to/gapbar/tools/probe-assessment-mode.swift <mode>
import Foundation
import Darwin
import ObjectiveC

// Unbuffered: a crash inside the framework must not swallow the progress prints.
setbuf(stdout, nil)
setbuf(stderr, nil)

let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "inspect"
let holdSeconds = (CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) : nil) ?? 8.0

let fwPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
guard dlopen(fwPath, RTLD_NOW) != nil else {
    print("dlopen FAILED: \(String(cString: dlerror()))")
    exit(1)
}
guard let assertionCls = NSClassFromString("MBAssessmentModeAssertion"),
      let configCls = NSClassFromString("MBAssessmentModeConfiguration") else {
    print("assessment classes NOT FOUND after dlopen")
    exit(1)
}
print("framework + classes OK")

if mode == "inspect" {
    for pname in ["allowedSystemItems", "allowedBundleIdentifiers"] {
        if let prop = class_getProperty(configCls, pname) {
            let attrs = property_getAttributes(prop).map { String(cString: $0) } ?? "?"
            print("\(pname) @encoding: \(attrs)")
        } else {
            print("\(pname): property not found")
        }
    }
    exit(0)
}

guard mode == "activate" else {
    print("usage: probe-assessment-mode.swift inspect | activate [seconds]")
    exit(2)
}

// MARK: - activate

// Empty allow-list: no system items, no third-party bundle IDs.
// `inspect` proved both properties are NSArray (T@"NSArray",N,R) — the
// system-items "bitmask" is an array of item identifiers, not a UInt64.
typealias InitAllowed = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> AnyObject?
let initSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
guard let initImp = class_getMethodImplementation(configCls, initSel) else {
    print("initWithAllowedSystemItems:allowedBundleIdentifiers: not found")
    exit(1)
}
let initAllowed = unsafeBitCast(initImp, to: InitAllowed.self)
// alloc FIRST, then init — calling init on the class object writes instance
// state into the class and segfaults inside the framework (learned the hard way).
print("allocating configuration …")
guard let configAlloced = (configCls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else {
    print("configuration alloc failed")
    exit(1)
}
print("calling initWithAllowedSystemItems:allowedBundleIdentifiers: …")
guard let config = initAllowed(configAlloced, initSel, NSArray(), NSArray()) else {
    print("configuration init returned nil")
    exit(1)
}
print("configuration created (allowedSystemItems=0, allowedBundleIdentifiers=[])")

print("allocating + creating assertion …")
guard let assertionAlloced = (assertionCls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else {
    print("assertion alloc failed")
    exit(1)
}
guard let assertion = (assertionAlloced as AnyObject).perform(NSSelectorFromString("init"))?.takeUnretainedValue() as? AnyObject else {
    print("assertion init failed")
    exit(1)
}
print("assertion created")

// Keep a global reference so signal handlers can invalidate.
nonisolated(unsafe) var globalAssertion: AnyObject? = assertion

func cleanupAndExit(_ reason: String) -> Never {
    _ = globalAssertion?.perform(NSSelectorFromString("invalidate"))
    globalAssertion = nil
    print("assertion invalidated (\(reason)) — bar should be restored")
    exit(0)
}

// The completion handler is optional in practice; nil means fire-and-forget.
typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?) -> Void
let actSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
guard let actImp = class_getMethodImplementation(assertionCls, actSel) else {
    cleanupAndExit("activate selector missing")
}
let activate = unsafeBitCast(actImp, to: ActivateFn.self)
print("calling activateWithConfiguration:completionHandler: (handler=nil) …")
activate(assertion, actSel, config, nil)
print("activate returned — ASSERTION ACTIVATED, bar should be collapsing (hold \(holdSeconds)s)")

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler { cleanupAndExit("SIGINT") }
sigint.resume()
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { cleanupAndExit("SIGTERM") }
sigterm.resume()

Timer.scheduledTimer(withTimeInterval: holdSeconds, repeats: false) { _ in
    cleanupAndExit("timer")
}
RunLoop.main.run()