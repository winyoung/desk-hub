import Cocoa
import Foundation

struct GuiAppInfo: Encodable {
    let pid: Int32
    let id: String
    let name: String
    let bundlePath: String
}

let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "list"

if mode == "icon", args.count > 2 {
    let path = args[2]
    let icon = NSWorkspace.shared.icon(forFile: path)
    let size = NSSize(width: 44, height: 44)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width),
        pixelsHigh: Int(size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    if let rep = rep {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        if let png = rep.representation(using: .png, properties: [:]) {
            FileHandle.standardOutput.write(png)
            exit(0)
        }
    }
    exit(1)
} else {
    var seen = Set<String>()
    var results: [GuiAppInfo] = []
    for app in NSWorkspace.shared.runningApplications {
        guard app.activationPolicy == .regular else { continue }
        guard let bundleURL = app.bundleURL else { continue }
        let path = bundleURL.path
        if seen.contains(path) { continue }
        seen.insert(path)
        let id = app.bundleIdentifier ?? path
        let name = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
        results.append(GuiAppInfo(pid: app.processIdentifier, id: id, name: name, bundlePath: path))
    }
    let encoder = JSONEncoder()
    if let data = try? encoder.encode(results) {
        FileHandle.standardOutput.write(data)
    } else {
        print("[]")
    }
}
