#!/usr/bin/env swift
// Generates Gapbar's brand assets from code (reproducible, no design tools):
//   App/Resources/Gapbar.icns          — app icon (Dock / Sparkle / About)
//   App/Resources/menubar.png (+@2x)   — template status-bar glyph
//
// Design: the product in one glyph — two menu bar "icons" (the eyes) with
// the double-headed arrow (the spacing Gapbar adjusts) sagging between them
// into a rounded smile; the arrowheads still land on the items the arrow
// connects. A smiley that is also the product story.
// App icon: slate gradient squircle, white items, amber smile.
// Menu bar: monochrome version (template image — macOS tints it for
// light/dark menu bars).
//
// Run: swift /path/to/gapbar/tools/make-brand-assets.swift
import AppKit
import Foundation

// Derived from this file's own compile-time path (tools/ → repo root) — no
// hardcoded maintainer paths in public source.
let REPO = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
let RESOURCES = "\(REPO)/App/Resources"

// MARK: - Drawing

let slateTop = NSColor(calibratedRed: 0.23, green: 0.27, blue: 0.33, alpha: 1)
let slateBottom = NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.15, alpha: 1)
let itemWhite = NSColor(calibratedWhite: 0.96, alpha: 1)
let arrowAmber = NSColor(calibratedRed: 1.00, green: 0.62, blue: 0.04, alpha: 1)

/// Draws the glyph: [item] ⌣ [item] centred in `box` — the two items sit
/// above centre and the arrow between them sags into a rounded smile whose
/// arrowheads still connect the items.
/// `monochrome` renders everything in one colour for the template image.
func drawGlyph(in box: NSRect, monochrome: Bool) {
    let itemColor = monochrome ? NSColor.black : itemWhite
    let arrowColor = monochrome ? NSColor.black : arrowAmber

    let s = box.width * 0.20                    // item side ("eye")
    let itemY = box.midY + box.height * 0.05    // items sit above centre
    let leftX = box.minX + box.width * 0.10
    let rightX = box.maxX - box.width * 0.10 - s
    let itemRadius = s * 0.28

    // Two rounded-square "menu bar icons".
    for x in [leftX, rightX] {
        let path = NSBezierPath(roundedRect: NSRect(x: x, y: itemY, width: s, height: s),
                                xRadius: itemRadius, yRadius: itemRadius)
        itemColor.setFill()
        path.fill()
    }

    // The smile: the double-headed arrow sags between the items and rounds
    // into a mouth. Its ends stop short of the items — a clear gap, so the
    // arrowheads point at the eyes without touching them.
    let mouthY = itemY - box.height * 0.07
    let p0 = NSPoint(x: leftX + s / 2, y: mouthY)
    let p2 = NSPoint(x: rightX + s / 2, y: mouthY)
    let control = NSPoint(x: (p0.x + p2.x) / 2, y: mouthY - box.height * 0.40)
    let smile = NSBezierPath()
    smile.move(to: p0)
    smile.curve(to: p2, controlPoint: control)
    smile.lineWidth = box.width * 0.035
    smile.lineCapStyle = .round
    arrowColor.setStroke()
    smile.stroke()

    // Arrowheads at both ends, pointing into the items they connect; the
    // wings trail back along the curve.
    let head = box.width * 0.075
    for (tip, toward) in [(p0, control), (p2, control)] {
        var dx = toward.x - tip.x
        var dy = toward.y - tip.y
        let len = max((dx * dx + dy * dy).squareRoot(), 0.0001)
        dx /= len
        dy /= len
        let baseX = tip.x + dx * head
        let baseY = tip.y + dy * head
        let headPath = NSBezierPath()
        headPath.move(to: tip)
        headPath.line(to: NSPoint(x: baseX - dy * head * 0.75, y: baseY + dx * head * 0.75))
        headPath.line(to: NSPoint(x: baseX + dy * head * 0.75, y: baseY - dx * head * 0.75))
        headPath.close()
        arrowColor.setFill()
        headPath.fill()
    }
}

/// Full app-icon tile: gradient squircle + glyph.
func drawIconTile(size: CGFloat) {
    let box = NSRect(x: 0, y: 0, width: size, height: size)
    // Squircle-ish rounded background.
    let bg = NSBezierPath(roundedRect: box, xRadius: size * 0.2237, yRadius: size * 0.2237)
    bg.addClip()
    let gradient = NSGradient(starting: slateTop, ending: slateBottom)!
    gradient.draw(in: box, angle: -90)
    // Glyph in the central 70% of the tile.
    let g = box.insetBy(dx: size * 0.15, dy: size * 0.15)
    drawGlyph(in: g, monochrome: false)
}

// MARK: - PNG writing

func png(size: NSSize, _ draw: @escaping () -> Void) -> Data {
    let image = NSImage(size: size, flipped: false) { _ in
        draw()
        return true
    }
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    return data
}

// MARK: - App icon (.iconset → .icns)

let iconset = "\(RESOURCES)/Gapbar.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

let iconSizes: [(name: String, px: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for entry in iconSizes {
    let s = CGFloat(entry.px)
    let data = png(size: NSSize(width: s, height: s)) { drawIconTile(size: s) }
    try data.write(to: URL(fileURLWithPath: "\(iconset)/\(entry.name).png"))
}

let icns = "\(RESOURCES)/Gapbar.icns"
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset, "-o", icns]
try task.run()
task.waitUntilExit()
guard task.terminationStatus == 0 else { fatalError("iconutil failed") }

// MARK: - Menu bar template image (18 pt @1x / 36 px @2x)

for (name, h) in [("menubar.png", 18), ("menubar@2x.png", 36)] {
    let w = h * 2
    let data = png(size: NSSize(width: CGFloat(w), height: CGFloat(h))) {
        drawGlyph(in: NSRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)), monochrome: true)
    }
    try data.write(to: URL(fileURLWithPath: "\(RESOURCES)/\(name)"))
}

print("wrote \(icns) + menubar.png/@2x into \(RESOURCES)")