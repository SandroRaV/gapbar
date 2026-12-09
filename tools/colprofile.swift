import AppKit
import CoreGraphics

// Column profiler for menu bar screenshots.
// Usage: swift colprofile.swift <png> [threshold]
// Finds "content" columns (darker than threshold) in the image, groups them
// into runs (icons/text blocks), prints runs and the gaps between them.

let args = CommandLine.arguments
guard args.count >= 2 else { print("usage: colprofile.swift <png> [threshold]"); exit(1) }
let threshold: UInt8 = args.count > 2 ? UInt8(args[2]) ?? 120 : 120

guard let img = NSImage(contentsOfFile: args[1]),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("LOAD_FAIL"); exit(1)
}
let w = cg.width, h = cg.height
print("image: \(w)x\(h), threshold=\(threshold)")

// Crop top strip = menu bar (assume image is already the menu bar strip; cap at 60px)
let stripH = min(h, 60)
guard let cropped = cg.cropping(to: CGRect(x: 0, y: 0, width: w, height: stripH)) else {
    print("CROP_FAIL"); exit(1)
}

var data = [UInt8](repeating: 0, count: w * stripH * 4)
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: &data, width: w, height: stripH, bitsPerComponent: 8,
                          bytesPerRow: w * 4, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    print("CTX_FAIL"); exit(1)
}
ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: stripH))

// For each column: min luminance across rows
var colContent = [Bool](repeating: false, count: w)
var darkest = [UInt8](repeating: 255, count: w)
for x in 0..<w {
    var minLum: UInt8 = 255
    for y in 0..<stripH {
        let i = (y * w + x) * 4
        let r = Int(data[i]), g = Int(data[i+1]), b = Int(data[i+2])
        let lum = UInt8((r * 29 + g * 150 + b * 77) >> 8) // integer luma
        if lum < minLum { minLum = lum }
    }
    darkest[x] = minLum
    colContent[x] = minLum < threshold
}

// Group into runs: a run breaks at >= 3 consecutive empty columns
var runs: [(x0: Int, x1: Int)] = []
var runStart: Int? = nil
var emptyCount = 0
for x in 0..<w {
    if colContent[x] {
        if runStart == nil { runStart = x }
        emptyCount = 0
    } else {
        emptyCount += 1
        if runStart != nil && emptyCount >= 3 {
            runs.append((runStart!, x - emptyCount))
            runStart = nil
        }
    }
}
if let s = runStart { runs.append((s, w - 1)) }

print("runs (\(runs.count)):")
for (i, r) in runs.enumerated() {
    print("run[\(i)] x=\(r.x0)-\(r.x1) width=\(r.x1 - r.x0 + 1)")
}
print("gaps between consecutive runs:")
for i in 1..<runs.count {
    let gap = runs[i].x0 - runs[i-1].x1 - 1
    print("gap[\(i-1)->\(i)] = \(gap) px (x \(runs[i-1].x1) -> \(runs[i].x0))")
}