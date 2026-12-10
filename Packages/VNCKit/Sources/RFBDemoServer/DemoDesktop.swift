import CoreGraphics
import CoreText
import Foundation
import RFB

/// A small, deterministic fake desktop rendered with Core Graphics.
///
/// It contains a sign-up form, buttons, a checkbox and a dock, and reacts to pointer
/// and keyboard input. It is used by tests, by the in-app demo connection and to
/// exercise the AI agent end to end.
public final class DemoDesktop: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [UInt32]

    // Scene state.
    public private(set) var name = ""
    public private(set) var email = ""
    public private(set) var subscribed = false
    public private(set) var status: String?
    public private(set) var statusIsError = false
    public private(set) var focusedField: Field?
    public private(set) var clipboard = ""
    public private(set) var lastPointer: (x: Int, y: Int) = (0, 0)
    public private(set) var openedApp: String?
    public private(set) var accountCreated = false

    public enum Field: String, Sendable { case name, email }

    /// Value snapshot of the scene state.
    public struct State: Sendable, Equatable {
        public var name: String
        public var email: String
        public var subscribed: Bool
        public var status: String?
        public var statusIsError: Bool
        public var focusedField: Field?
        public var openedApp: String?
        public var accountCreated: Bool
    }

    public var state: State {
        State(name: name, email: email, subscribed: subscribed, status: status, statusIsError: statusIsError,
              focusedField: focusedField, openedApp: openedApp, accountCreated: accountCreated)
    }

    private var dirty: RFBRect?
    private var previousButtons: PointerButtons = []
    private var shiftDown = false
    private var heldShortcutModifiers: Set<UInt32> = []
    private var lastClick: (point: CGPoint, time: Date, count: Int)?
    /// The focused field's text is selected; typing replaces it.
    private var selectionActive = false

    // Layout (top-left origin).
    let window = CGRect(x: 240, y: 110, width: 800, height: 520)
    var nameField: CGRect { CGRect(x: window.minX + 200, y: window.minY + 150, width: 440, height: 40) }
    var emailField: CGRect { CGRect(x: window.minX + 200, y: window.minY + 220, width: 440, height: 40) }
    var checkbox: CGRect { CGRect(x: window.minX + 200, y: window.minY + 290, width: 24, height: 24) }
    var cancelButton: CGRect { CGRect(x: window.minX + 360, y: window.minY + 360, width: 120, height: 44) }
    var createButton: CGRect { CGRect(x: window.minX + 490, y: window.minY + 360, width: 150, height: 44) }
    let dockApps = ["Finder", "Notes", "Safari", "Terminal"]
    func dockItem(_ index: Int) -> CGRect {
        let itemWidth = 120.0, gap = 16.0
        let total = Double(dockApps.count) * itemWidth + Double(dockApps.count - 1) * gap
        let startX = (Double(width) - total) / 2
        return CGRect(x: startX + Double(index) * (itemWidth + gap), y: Double(height) - 70, width: itemWidth, height: 52)
    }

    public init(width: Int = 1280, height: Int = 800) {
        self.width = width
        self.height = height
        self.pixels = Array(repeating: 0, count: width * height)
        render()
        dirty = RFBRect(x: 0, y: 0, width: width, height: height)
    }

    public var bounds: RFBRect { RFBRect(x: 0, y: 0, width: width, height: height) }

    /// Returns and clears the region changed since the last call.
    public func takeDirtyRect() -> RFBRect? {
        defer { dirty = nil }
        return dirty
    }

    public var hasChanges: Bool { dirty != nil }

    // MARK: - Input

    public func handlePointer(x: Int, y: Int, buttons: PointerButtons) {
        lastPointer = (x, y)
        let pressed = buttons.contains(.left) && !previousButtons.contains(.left)
        previousButtons = buttons
        guard pressed else { return }
        let point = CGPoint(x: x, y: y)
        // Track multi-clicks: a triple click selects the field's text.
        let now = Date()
        var clickCount = 1
        if let last = lastClick, now.timeIntervalSince(last.time) < 0.5, hypot(last.point.x - point.x, last.point.y - point.y) < 6 {
            clickCount = last.count + 1
        }
        lastClick = (point, now, clickCount)
        mutate {
            selectionActive = false
            defer { if clickCount >= 3, focusedField != nil { selectionActive = true } }
            // Clicking a field or its label focuses the field.
            if nameField.contains(point) || label(for: nameField).contains(point) {
                focusedField = .name
            } else if emailField.contains(point) || label(for: emailField).contains(point) {
                focusedField = .email
            } else if checkbox.insetBy(dx: -6, dy: -6).contains(point)
                        || CGRect(x: checkbox.maxX, y: checkbox.minY, width: 260, height: checkbox.height).contains(point) {
                subscribed.toggle()
            } else if createButton.contains(point) {
                submit()
            } else if cancelButton.contains(point) {
                name = ""
                email = ""
                subscribed = false
                focusedField = nil
                accountCreated = false
                status = "Form cleared."
                statusIsError = false
            } else if let index = (0..<dockApps.count).first(where: { dockItem($0).contains(point) }) {
                openedApp = dockApps[index]
                status = "\(dockApps[index]) is not available in the demo."
                statusIsError = false
            } else if window.contains(point) {
                focusedField = nil
            }
        }
    }

    public func handleKey(keysym: UInt32, down: Bool) {
        if keysym == KeySym.shiftLeft || keysym == KeySym.shiftRight {
            shiftDown = down
            return
        }
        let shortcutModifiers = [KeySym.controlLeft, KeySym.controlRight, KeySym.superLeft, KeySym.superRight,
                                 KeySym.metaLeft, KeySym.metaRight]
        if shortcutModifiers.contains(keysym) {
            if down { heldShortcutModifiers.insert(keysym) } else { heldShortcutModifiers.remove(keysym) }
            return
        }
        guard down else { return }
        if !heldShortcutModifiers.isEmpty {
            // Only select-all is supported as a shortcut.
            if keysym == UInt32(UInt8(ascii: "a")), focusedField != nil { selectionActive = true }
            return
        }
        mutate {
            let navigation = [KeySym.tab, KeySym.returnKey, KeySym.escape, KeySym.left, KeySym.right,
                              KeySym.up, KeySym.down, KeySym.home, KeySym.end]
            if selectionActive, !navigation.contains(keysym) {
                editFocused { $0 = "" }
            }
            selectionActive = false
            switch keysym {
            case KeySym.tab:
                focusedField = focusedField == .name ? .email : .name
            case KeySym.returnKey:
                submit()
            case KeySym.backSpace:
                editFocused { if !$0.isEmpty { $0.removeLast() } }
            case KeySym.escape:
                focusedField = nil
            default:
                guard let scalar = Self.scalar(for: keysym) else { return }
                var character = String(scalar)
                if shiftDown { character = character.uppercased() }
                editFocused { $0.append(character) }
            }
        }
    }

    public func setClipboard(_ text: String) {
        clipboard = text
    }

    /// Area of the text label left of a field.
    func label(for field: CGRect) -> CGRect {
        CGRect(x: window.minX + 40, y: field.minY, width: field.minX - window.minX - 50, height: field.height)
    }

    static func scalar(for keysym: UInt32) -> Unicode.Scalar? {
        switch keysym {
        case 0x20...0x7E, 0xA0...0xFF: return Unicode.Scalar(keysym)
        case 0x0100_0000...0x0110_FFFF: return Unicode.Scalar(keysym & 0x00FF_FFFF)
        default: return nil
        }
    }

    private func editFocused(_ edit: (inout String) -> Void) {
        switch focusedField {
        case .name: edit(&name)
        case .email: edit(&email)
        case nil: break
        }
    }

    private func submit() {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            status = "Please enter your name."
            statusIsError = true
            accountCreated = false
        } else {
            status = "Welcome, \(name)! Your account has been created."
            statusIsError = false
            accountCreated = true
        }
    }

    private func mutate(_ change: () -> Void) {
        change()
        let before = pixels
        render()
        if let changed = Self.diff(before, pixels, width: width, height: height) {
            dirty = dirty.map { union($0, changed) } ?? changed
        }
    }

    private func union(_ a: RFBRect, _ b: RFBRect) -> RFBRect {
        let x = min(a.x, b.x), y = min(a.y, b.y)
        return RFBRect(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
    }

    static func diff(_ a: [UInt32], _ b: [UInt32], width: Int, height: Int) -> RFBRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                let rowBytes = width * MemoryLayout<UInt32>.size
                for row in 0..<height {
                    let base = row * width
                    // Fast path: identical rows are skipped with memcmp.
                    guard memcmp(pa.baseAddress! + base, pb.baseAddress! + base, rowBytes) != 0 else { continue }
                    var col = 0
                    while col < width, pa[base + col] == pb[base + col] { col += 1 }
                    var end = width - 1
                    while end > col, pa[base + end] == pb[base + end] { end -= 1 }
                    minY = min(minY, row)
                    maxY = row
                    minX = min(minX, col)
                    maxX = max(maxX, end)
                }
            }
        }
        guard maxX >= 0 else { return nil }
        return RFBRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    // MARK: - Rendering

    func render() {
        let width = self.width, height = self.height
        pixels.withUnsafeMutableBytes { raw in
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue
            ) else { return }
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            draw(in: ctx)
        }
    }

    private func draw(in ctx: CGContext) {
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        // Desktop wallpaper.
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [color(0.33, 0.52, 0.80), color(0.62, 0.45, 0.82)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: full.maxX, y: full.maxY), options: [])

        // Menu bar.
        ctx.setFillColor(color(0.97, 0.97, 0.98))
        ctx.fill(CGRect(x: 0, y: 0, width: full.width, height: 28))
        drawText("Demo", at: CGPoint(x: 16, y: 20), size: 14, weight: .bold)
        for (i, item) in ["File", "Edit", "View", "Help"].enumerated() {
            drawText(item, at: CGPoint(x: 80 + i * 60, y: 20), size: 14)
        }
        drawText("VNCChat Demo Server", at: CGPoint(x: width - 180, y: 20), size: 13, color: color(0.35, 0.35, 0.4))

        // Window.
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: color(0, 0, 0, 0.35))
        roundedRect(window, radius: 14, fill: color(0.98, 0.98, 0.99))
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(color(0.92, 0.92, 0.94))
        ctx.fill(CGRect(x: window.minX, y: window.minY + 14, width: window.width, height: 30))
        roundedRect(CGRect(x: window.minX, y: window.minY, width: window.width, height: 44), radius: 14, fill: color(0.92, 0.92, 0.94))
        for (i, c) in [color(1, 0.37, 0.34), color(1, 0.74, 0.18), color(0.16, 0.79, 0.25)].enumerated() {
            ctx.setFillColor(c)
            ctx.fillEllipse(in: CGRect(x: window.minX + 18 + Double(i) * 22, y: window.minY + 15, width: 14, height: 14))
        }
        drawText("Sign Up", at: CGPoint(x: Int(window.midX) - 28, y: Int(window.minY) + 28), size: 14, weight: .semibold)

        drawText("Create your account", at: CGPoint(x: Int(window.minX) + 60, y: Int(window.minY) + 110), size: 28, weight: .bold)

        drawLabel("Name", field: nameField)
        drawField(nameField, text: name, placeholder: "Your full name", focused: focusedField == .name)
        drawLabel("Email", field: emailField)
        drawField(emailField, text: email, placeholder: "name@example.com", focused: focusedField == .email)

        // Checkbox.
        roundedRect(checkbox, radius: 5, fill: subscribed ? color(0.16, 0.47, 0.96) : color(1, 1, 1), stroke: color(0.6, 0.6, 0.65))
        if subscribed {
            ctx.setStrokeColor(color(1, 1, 1))
            ctx.setLineWidth(3)
            ctx.move(to: CGPoint(x: checkbox.minX + 5, y: checkbox.midY))
            ctx.addLine(to: CGPoint(x: checkbox.minX + 10, y: checkbox.maxY - 6))
            ctx.addLine(to: CGPoint(x: checkbox.maxX - 5, y: checkbox.minY + 6))
            ctx.strokePath()
        }
        drawText("Subscribe to newsletter", at: CGPoint(x: Int(checkbox.maxX) + 12, y: Int(checkbox.minY) + 18), size: 16)

        // Buttons.
        roundedRect(cancelButton, radius: 10, fill: color(0.9, 0.9, 0.92))
        drawCentered("Cancel", in: cancelButton, size: 16, color: color(0.15, 0.15, 0.2))
        roundedRect(createButton, radius: 10, fill: color(0.16, 0.47, 0.96))
        drawCentered("Create Account", in: createButton, size: 16, color: color(1, 1, 1), weight: .semibold)

        if let status {
            let statusColor = statusIsError ? color(0.85, 0.2, 0.2) : color(0.1, 0.55, 0.25)
            drawText(status, at: CGPoint(x: Int(window.minX) + 60, y: Int(window.minY) + 460), size: 18, color: statusColor, weight: .medium)
        }

        // Dock.
        let dockFrame = CGRect(x: dockItem(0).minX - 16, y: dockItem(0).minY - 8,
                               width: dockItem(dockApps.count - 1).maxX - dockItem(0).minX + 32, height: 68)
        roundedRect(dockFrame, radius: 20, fill: color(1, 1, 1, 0.55))
        for (i, app) in dockApps.enumerated() {
            let frame = dockItem(i)
            roundedRect(frame, radius: 12, fill: openedApp == app ? color(1, 1, 1, 0.95) : color(1, 1, 1, 0.75))
            drawCentered(app, in: frame, size: 15, color: color(0.15, 0.15, 0.2))
        }

        func drawLabel(_ text: String, field: CGRect) {
            drawText(text, at: CGPoint(x: Int(window.minX) + 60, y: Int(field.midY) + 6), size: 17, weight: .medium)
        }

        func drawField(_ rect: CGRect, text: String, placeholder: String, focused: Bool) {
            roundedRect(rect, radius: 8, fill: color(1, 1, 1),
                        stroke: focused ? color(0.16, 0.47, 0.96) : color(0.75, 0.75, 0.8), lineWidth: focused ? 3 : 1)
            let baseline = Int(rect.midY) + 6
            if text.isEmpty {
                drawText(placeholder, at: CGPoint(x: Int(rect.minX) + 12, y: baseline), size: 16, color: color(0.6, 0.6, 0.65))
            } else {
                drawText(text, at: CGPoint(x: Int(rect.minX) + 12, y: baseline), size: 16)
            }
            if focused {
                let textWidth = text.isEmpty ? 0 : measure(text, size: 16)
                ctx.setFillColor(color(0.16, 0.47, 0.96))
                ctx.fill(CGRect(x: rect.minX + 13 + textWidth, y: rect.minY + 9, width: 2, height: rect.height - 18))
            }
        }

        func roundedRect(_ rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil, lineWidth: CGFloat = 1) {
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(fill)
            ctx.fillPath()
            if let stroke {
                ctx.addPath(path)
                ctx.setStrokeColor(stroke)
                ctx.setLineWidth(lineWidth)
                ctx.strokePath()
            }
        }

        func drawCentered(_ text: String, in rect: CGRect, size: CGFloat, color: CGColor, weight: FontWeight = .regular) {
            let w = measure(text, size: size, weight: weight)
            drawText(text, at: CGPoint(x: Int(rect.midX - w / 2), y: Int(rect.midY + size * 0.35)), size: size, color: color, weight: weight)
        }

        func drawText(_ text: String, at point: CGPoint, size: CGFloat, color textColor: CGColor? = nil, weight: FontWeight = .regular) {
            let line = makeLine(text, size: size, color: textColor ?? color(0.1, 0.1, 0.13), weight: weight)
            ctx.textPosition = point
            CTLineDraw(line, ctx)
        }
    }

    enum FontWeight { case regular, medium, semibold, bold }

    private func font(size: CGFloat, weight: FontWeight) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(weight == .regular ? .system : .emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        return base
    }

    private func makeLine(_ text: String, size: CGFloat, color: CGColor, weight: FontWeight) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: size, weight: weight),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    private func measure(_ text: String, size: CGFloat, weight: FontWeight = .regular) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(makeLine(text, size: size, color: color(0, 0, 0), weight: weight), nil, nil, nil))
    }

    private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

private extension CGPoint {
    init(x: Int, y: Int) { self.init(x: CGFloat(x), y: CGFloat(y)) }
}
