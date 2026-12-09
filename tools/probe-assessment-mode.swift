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
// Prefer tools/make-probe-app.sh (compiled bundle — the interpreted run
// crashed in a BoardServices XPC reply block after activate returned).
import Foundation
import Darwin
import ObjectiveC
import AppKit

// Unbuffered: a crash inside the framework must not swallow the progress prints.
setbuf(stdout, nil)
setbuf(stderr, nil)

// The observation channel: a floating countdown banner (the runner is not
// staring at a terminal) plus a timestamped log that reconstructs the run
// afterwards, crash or not.
let logPath = "/tmp/gapbar-assessment.log"
func log(_ msg: String) {
    let line = "[\(Date().ISO8601Format())] \(msg)\n"
    print(line, terminator: "")
    if let data = line.data(using: .utf8) {
        if let fh = FileHandle(forWritingAtPath: logPath) {
            fh.seekToEndOfFile()
            fh.write(data)
            fh.closeFile()
        } else {
            try? data.write(to: URL(fileURLWithPath: logPath))
        }
    }
}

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

// Floating countdown banner: makes the observation window unmissable and
// self-scheduling — the runner only has to be at the machine when the banner
// says "watch now", not glued to the terminal.
let banner = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 110),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
banner.title = "Gapbar assessment-mode probe"
banner.level = .floating
banner.isReleasedWhenClosed = false
let bannerLabel = NSTextField(labelWithString: "Activating…")
bannerLabel.frame = NSRect(x: 20, y: 28, width: 440, height: 64)
bannerLabel.font = .boldSystemFont(ofSize: 17)
bannerLabel.alignment = .center
bannerLabel.maximumNumberOfLines = 2
banner.contentView?.addSubview(bannerLabel)
banner.center()
banner.orderFront(nil)
NSApp.activate(ignoringOtherApps: true)

let deadline = Date().addingTimeInterval(holdSeconds)
Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { tick in
    let remaining = deadline.timeIntervalSinceNow
    if remaining > 0 {
        bannerLabel.stringValue = "WATCH THE MENU BAR — status icons should be GONE\n(\(Int(remaining.rounded(.up))) s left)"
    } else {
        tick.invalidate()
        bannerLabel.stringValue = "Hold over — the bar should be back."
    }
}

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
log("configuration created (allowedSystemItems=0, allowedBundleIdentifiers=[])")

print("allocating + creating assertion …")
guard let assertionAlloced = (assertionCls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else {
    print("assertion alloc failed")
    exit(1)
}
guard let assertion = (assertionAlloced as AnyObject).perform(NSSelectorFromString("init"))?.takeUnretainedValue() as? AnyObject else {
    print("assertion init failed")
    exit(1)
}
log("assertion created")

// Keep a global reference so signal handlers can invalidate.
nonisolated(unsafe) var globalAssertion: AnyObject? = assertion

func cleanupAndExit(_ reason: String) -> Never {
    _ = globalAssertion?.perform(NSSelectorFromString("invalidate"))
    globalAssertion = nil
    log("assertion invalidated (\(reason)) — bar should be restored")
    exit(0)
}

// The completion handler is optional in practice; nil means fire-and-forget.
typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?) -> Void
let actSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
guard let actImp = class_getMethodImplementation(assertionCls, actSel) else {
    cleanupAndExit("activate selector missing")
}
let activate = unsafeBitCast(actImp, to: ActivateFn.self)
log("calling activateWithConfiguration:completionHandler: (handler=nil) …")
activate(assertion, actSel, config, nil)
log("activate returned — ASSERTION ACTIVATED; hold \(holdSeconds)s, banner counting down")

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