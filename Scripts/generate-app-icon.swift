// Renders the VNCChat app icon (1024x1024) using SF Symbols.
// Usage: swift Scripts/generate-app-icon.swift <output.png>
import AppKit

let size = 1024.0
let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Background gradient.
// Quiet graphite background with a faint top light.
let colors = [
    NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.22, green: 0.24, blue: 0.27, alpha: 1).cgColor,
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size), options: [])

func drawSymbol(_ name: String, pointSize: CGFloat, rect: CGRect, color: NSColor) {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        .applying(.init(paletteColors: [color]))
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let s = symbol.size
    let scale = min(rect.width / s.width, rect.height / s.height)
    let drawn = CGSize(width: s.width * scale, height: s.height * scale)
    symbol.draw(in: CGRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                           width: drawn.width, height: drawn.height))
}

drawSymbol("display", pointSize: 400, rect: CGRect(x: 192, y: 250, width: 640, height: 540),
           color: NSColor(white: 0.93, alpha: 1))
drawSymbol("sparkle", pointSize: 160, rect: CGRect(x: 432, y: 430, width: 160, height: 160),
           color: NSColor(calibratedRed: 0.78, green: 0.72, blue: 0.58, alpha: 1))

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
