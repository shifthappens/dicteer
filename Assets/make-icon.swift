import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let bounds = NSRect(x: 34, y: 34, width: 956, height: 956)
let path = NSBezierPath(roundedRect: bounds, xRadius: 214, yRadius: 214)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.12, green: 0.34, blue: 0.90, alpha: 1),
    NSColor(calibratedRed: 0.05, green: 0.68, blue: 0.83, alpha: 1),
])!
gradient.draw(in: path, angle: -55)

let base = NSImage.SymbolConfiguration(pointSize: 470, weight: .semibold)
let palette = NSImage.SymbolConfiguration(paletteColors: [.white])
if let symbol = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(base.applying(palette)) {
    let s = symbol.size
    let scale = min(470 / s.width, 540 / s.height)
    let w = s.width * scale
    let h = s.height * scale
    let r = NSRect(x: (size - w) / 2, y: (size - h) / 2 + 12, width: w, height: h)
    symbol.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1.0)
}

image.unlockFocus()
guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("kon PNG niet maken")
}
try png.write(to: URL(fileURLWithPath: output))
