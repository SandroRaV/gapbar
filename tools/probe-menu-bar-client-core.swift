// M3/v2 spike step 4 probe: does MenuBarClientCore.framework load on this
// build, and does the assessment-mode API surface exist?
//
// READ-ONLY: dlopen + class/method/property introspection only. No assertion
// is created — creating one would collapse the menu bar, which is a separate,
// coordinated experiment (it needs the human's eyes, M0 protocol).
//
// Run: swift /path/to/gapbar/tools/probe-menu-bar-client-core.swift
import Foundation
import Darwin
import ObjectiveC

let frameworks = [
    "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore",
    "/System/Library/PrivateFrameworks/MenuBarClient.framework/MenuBarClient",
]

for path in frameworks {
    print("=== \(path)")
    guard let handle = dlopen(path, RTLD_NOW) else {
        print("dlopen FAILED: \(String(cString: dlerror()))")
        continue
    }
    print("dlopen OK (handle \(handle))")

    // Full discovered surface: every loaded class mentioning MenuBar/Assessment/MB.
    var count: UInt32 = 0
    if let all = objc_copyClassList(&count) {
        let names = UnsafeBufferPointer(start: all, count: Int(count))
            .map { String(cString: class_getName($0)) }
            .filter { $0.hasPrefix("MB") || $0.contains("MenuBar") || $0.contains("Assessment") }
            .sorted()
        print("candidate classes (\(names.count)):")
        for n in names { print("  \(n)") }
    }

    // Detail the two types Stash/MenuBarHider reference.
    for name in ["MBAssessmentModeAssertion", "MBAssessmentModeConfiguration"] {
        guard let cls = objc_getClass(name) as? AnyClass else {
            print("\(name): NOT FOUND")
            continue
        }
        print("\(name): FOUND (superclass: \(String(describing: class_getSuperclass(cls))))")
        var mcount: UInt32 = 0
        if let methods = class_copyMethodList(cls, &mcount) {
            let sels = UnsafeBufferPointer(start: methods, count: Int(mcount))
                .map { String(cString: sel_getName(method_getName($0))) }
                .sorted()
            print("  instance methods (\(mcount)): \(sels.joined(separator: ", "))")
            free(methods)
        }
        var pcount: UInt32 = 0
        if let props = class_copyPropertyList(cls, &pcount) {
            let names = UnsafeBufferPointer(start: props, count: Int(pcount))
                .map { String(cString: property_getName($0)) }
                .sorted()
            print("  properties (\(pcount)): \(names.joined(separator: ", "))")
            free(props)
        }
    }
}