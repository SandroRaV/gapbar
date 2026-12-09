import AppKit
let pb = NSPasteboard.general
if let data = pb.data(forType: .png) {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    try! data.write(to: url)
    print("saved \(data.count) bytes")
} else {
    print("no png on clipboard")
}
