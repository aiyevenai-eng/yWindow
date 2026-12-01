import AppKit

let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let bounds = NSRect(x: 0, y: 0, width: size, height: size)
NSColor.clear.setFill()
bounds.fill()
let plate = NSBezierPath(roundedRect: bounds.insetBy(dx: 48, dy: 48), xRadius: 210, yRadius: 210)
NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.93, alpha: 1).setFill()
plate.fill()
NSColor(calibratedRed: 0.98, green: 0.62, blue: 0.24, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 118, y: 250, width: 42, height: 524), xRadius: 16, yRadius: 16).fill()
NSColor.white.withAlphaComponent(0.94).setFill()
NSBezierPath(roundedRect: NSRect(x: 196, y: 270, width: 300, height: 484), xRadius: 42, yRadius: 42).fill()
NSColor.white.withAlphaComponent(0.72).setFill()
NSBezierPath(roundedRect: NSRect(x: 528, y: 270, width: 300, height: 484), xRadius: 42, yRadius: 42).fill()
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("could not encode icon\n", stderr)
    exit(1)
}
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
try png.write(to: URL(fileURLWithPath: out))
