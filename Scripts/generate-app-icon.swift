// Renders the VNCChat app icon (1024x1024) using SF Symbols.
// Usage: swift Scripts/generate-app-icon.swift <output.png>
import AppKit

let size = 1024.0
let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Background gradient.
let colors = [
    NSColor(calibratedRed: 0.10, green: 0.18, blue: 0.45, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.18, green: 0.55, blue: 0.95, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.55, green: 0.40, blue: 0.98, alpha: 1).cgColor,
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.6, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size, y: size), options: [])

// Soft glass highlight.
ctx.setFillColor(NSColor(white: 1, alpha: 0.10).cgColor)
ctx.fillEllipse(in: CGRect(x: -200, y: size * 0.45, width: size * 1.4, height: size * 0.9))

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

drawSymbol("display", pointSize: 400, rect: CGRect(x: 140, y: 230, width: 640, height: 560), color: .white)
drawSymbol("sparkles", pointSize: 200, rect: CGRect(x: 560, y: 110, width: 330, height: 330),
           color: NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.45, alpha: 1))

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
