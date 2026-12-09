import ApplicationServices
import AppKit
import CoreGraphics

// Dump all menu bar extras (status items) with their frames, sorted by x position.
// Usage: swift axdump.swift
// Exit codes: 2 = Accessibility API disabled (no permission), 3 = no extras found

var entries: [(x: Double, w: Double, title: String, bid: String)] = []
var apiDisabled = false

for app in NSWorkspace.shared.runningApplications {
    let pid = app.processIdentifier
    let axApp = AXUIElementCreateApplication(pid)
    var extrasRef: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &extrasRef)
    if err == .apiDisabled {
        apiDisabled = true
        continue
    }
    guard err == .success, let extras = extrasRef else { continue }
    var childrenRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(extras as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
          let children = childrenRef as? [AXUIElement] else { continue }
    for child in children {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        var titleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef)
        AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleRef)
        var pos = CGPoint.zero
        var size = CGSize.zero
        if let p = posRef { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
        if let s = sizeRef { AXValueGetValue(s as! AXValue, .cgSize, &size) }
        let title = (titleRef as? String) ?? ""
        entries.append((pos.x, size.width, title, app.bundleIdentifier ?? app.localizedName ?? "?"))
    }
}

if apiDisabled {
    print("AX_API_DISABLED: Accessibility permission not granted to host app")
    exit(2)
}
if entries.isEmpty {
    print("NO_EXTRAS_FOUND")
    exit(3)
}
print("x\twidth\title\tbundleID")
for e in entries.sorted(by: { $0.x < $1.x }) {
    print("\(Int(e.x))\t\(Int(e.w))\t\(e.title)\t\(e.bid)")
}