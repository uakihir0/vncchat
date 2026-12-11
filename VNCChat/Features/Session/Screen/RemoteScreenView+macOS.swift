#if os(macOS)
import AppKit
import Carbon.HIToolbox
import RFB

/// Receives input produced by `RemoteScreenNSView`, in framebuffer coordinates.
@MainActor
protocol RemoteScreenInputHandler: AnyObject {
    func screenPointer(_ point: CGPoint, buttons: PointerButtons)
    func screenClick(_ point: CGPoint, button: PointerButtons)
    func screenScroll(_ point: CGPoint, vertical: Int, horizontal: Int)
    func screenKey(_ keysym: UInt32, down: Bool)
    func screenType(_ text: String)
}

/// AppKit view that draws the remote framebuffer and forwards mouse and keyboard input.
final class RemoteScreenNSView: NSView {
    weak var inputHandler: RemoteScreenInputHandler?
    /// Called whenever the drawn screen rectangle changes (resize, zoom, pan).
    var onContentRectChange: ((CGRect) -> Void)?
    var naturalScrolling = true
    var showsRemoteCursor = true { didSet { window?.invalidateCursorRects(for: self) } }

    private let contentLayer = CALayer()
    private let highlightLayer = CAShapeLayer()
    private(set) var geometry = ScreenGeometry()
    private var buttons: PointerButtons = []
    private var modifierFlags: NSEvent.ModifierFlags = []
    private var heldKeys: [UInt16: UInt32] = [:]
    private var scrollRemainder = CGPoint.zero
    private var remoteCursor: NSCursor?
    private var trackingArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        contentLayer.contentsGravity = .resize
        contentLayer.magnificationFilter = .linear
        contentLayer.minificationFilter = .trilinear
        layer?.addSublayer(contentLayer)
        highlightLayer.fillColor = NSColor.systemBlue.withAlphaComponent(0.25).cgColor
        highlightLayer.strokeColor = NSColor.systemBlue.cgColor
        highlightLayer.lineWidth = 3
        highlightLayer.opacity = 0
        layer?.addSublayer(highlightLayer)
        setAccessibilityLabel("Remote screen")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Content

    func update(image: CGImage?, framebufferSize: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.contents = image
        CATransaction.commit()
        if geometry.framebufferSize != framebufferSize {
            geometry.framebufferSize = framebufferSize
            geometry.bounds = bounds
            geometry.reset()
            applyGeometry()
        }
    }

    func update(cursor: RemoteCursor?) {
        if let cursor, let image = cursor.image {
            let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            remoteCursor = NSCursor(image: nsImage, hotSpot: NSPoint(x: cursor.hotspotX, y: cursor.hotspotY))
        } else {
            remoteCursor = nil
        }
        window?.invalidateCursorRects(for: self)
    }

    func highlight(framebufferPoint point: CGPoint?) {
        guard let point else {
            highlightLayer.removeAllAnimations()
            highlightLayer.opacity = 0
            return
        }
        let center = geometry.viewPoint(for: point)
        let radius: CGFloat = 22
        highlightLayer.path = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        highlightLayer.opacity = 1
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.3
        pulse.duration = 0.6
        pulse.autoreverses = true
        pulse.repeatCount = 3
        highlightLayer.add(pulse, forKey: "pulse")
    }

    override func layout() {
        super.layout()
        guard geometry.bounds != bounds else { return }
        let wasZoomed = geometry.zoom > 1.01
        geometry.bounds = bounds
        if wasZoomed { geometry.clamp() } else { geometry.reset() }
        applyGeometry()
    }

    private func applyGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = geometry.contentRect
        CATransaction.commit()
        onContentRectChange?(geometry.contentRect)
        window?.invalidateCursorRects(for: self)
    }

    func resetZoom() {
        geometry.reset()
        applyGeometry()
    }

    override func resetCursorRects() {
        guard showsRemoteCursor else { return }
        addCursorRect(geometry.contentRect.intersection(bounds), cursor: remoteCursor ?? .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: Mouse

    private func point(_ event: NSEvent) -> CGPoint {
        geometry.framebufferPoint(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) { inputHandler?.screenPointer(point(event), buttons: buttons) }
    override func mouseDragged(with event: NSEvent) { inputHandler?.screenPointer(point(event), buttons: buttons) }
    override func rightMouseDragged(with event: NSEvent) { inputHandler?.screenPointer(point(event), buttons: buttons) }
    override func otherMouseDragged(with event: NSEvent) { inputHandler?.screenPointer(point(event), buttons: buttons) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // Control-click acts as a right click, as on macOS.
        press(event.modifierFlags.contains(.control) ? .right : .left, event)
    }
    override func mouseUp(with event: NSEvent) { release([.left, .right], event) }
    override func rightMouseDown(with event: NSEvent) { press(.right, event) }
    override func rightMouseUp(with event: NSEvent) { release(.right, event) }
    override func otherMouseDown(with event: NSEvent) { press(.middle, event) }
    override func otherMouseUp(with event: NSEvent) { release(.middle, event) }

    private func press(_ button: PointerButtons, _ event: NSEvent) {
        buttons.insert(button)
        inputHandler?.screenPointer(point(event), buttons: buttons)
    }

    private func release(_ button: PointerButtons, _ event: NSEvent) {
        buttons.subtract(button)
        inputHandler?.screenPointer(point(event), buttons: buttons)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(releaseAllInput),
                                               name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseAllInput),
                                               name: NSApplication.didResignActiveNotification, object: nil)
    }

    /// Releases held keys and modifiers so nothing stays pressed on the server.
    @objc func releaseAllInput() {
        for keysym in heldKeys.values { inputHandler?.screenKey(keysym, down: false) }
        heldKeys.removeAll()
        let modifiers: [(NSEvent.ModifierFlags, UInt32)] = [
            (.shift, KeySym.shiftLeft), (.control, KeySym.controlLeft),
            (.option, KeySym.altLeft), (.command, KeySym.superLeft),
        ]
        for (flag, keysym) in modifiers where modifierFlags.contains(flag) {
            inputHandler?.screenKey(keysym, down: false)
        }
        modifierFlags = []
    }

    override func scrollWheel(with event: NSEvent) {
        // While zoomed in, scrolling pans the view; hold Option to scroll the remote instead.
        if geometry.zoom > 1.01, !event.modifierFlags.contains(.option) {
            geometry.pan(by: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
            applyGeometry()
            return
        }
        var dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas { dx *= 12; dy *= 12 }
        // AppKit deltas already include the user's natural scrolling preference; undo it when disabled here.
        if event.isDirectionInvertedFromDevice != naturalScrolling { dx = -dx; dy = -dy }
        let step: CGFloat = 12
        scrollRemainder.x -= dx
        scrollRemainder.y -= dy
        let vertical = Int(scrollRemainder.y / step), horizontal = Int(scrollRemainder.x / step)
        scrollRemainder.y -= CGFloat(vertical) * step
        scrollRemainder.x -= CGFloat(horizontal) * step
        if event.phase == .ended || event.momentumPhase == .ended { scrollRemainder = .zero }
        if vertical != 0 || horizontal != 0 {
            inputHandler?.screenScroll(point(event), vertical: vertical, horizontal: horizontal)
        }
    }

    override func magnify(with event: NSEvent) {
        geometry.zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
        applyGeometry()
    }

    override func smartMagnify(with event: NSEvent) {
        if geometry.zoom > 1.01 {
            resetZoom()
        } else {
            geometry.zoom(by: 2, around: convert(event.locationInWindow, from: nil))
            applyGeometry()
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        guard let keysym = Self.keysym(for: event) else { return }
        heldKeys[event.keyCode] = keysym
        inputHandler?.screenKey(keysym, down: true)
    }

    override func keyUp(with event: NSEvent) {
        guard let keysym = heldKeys.removeValue(forKey: event.keyCode) else { return }
        inputHandler?.screenKey(keysym, down: false)
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let pairs: [(NSEvent.ModifierFlags, UInt32)] = [
            (.shift, KeySym.shiftLeft), (.control, KeySym.controlLeft),
            (.option, KeySym.altLeft), (.command, KeySym.superLeft),
        ]
        for (flag, keysym) in pairs where flags.contains(flag) != modifierFlags.contains(flag) {
            inputHandler?.screenKey(keysym, down: flags.contains(flag))
        }
        modifierFlags = flags
    }

    /// Sends shortcuts to the remote machine instead of the local menu bar,
    /// except ⌘Q (quit) and ⇧⌘W (disconnect).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags.contains(.command), key == "q" { return false }
        if flags.contains([.command, .shift]), key == "w" { return false }
        // AppKit sends no keyUp for keys pressed with Command held, so press and release now.
        guard let keysym = Self.keysym(for: event) else { return false }
        inputHandler?.screenKey(keysym, down: true)
        inputHandler?.screenKey(keysym, down: false)
        return true
    }

    override func resignFirstResponder() -> Bool {
        releaseAllInput()
        return super.resignFirstResponder()
    }

    static func keysym(for event: NSEvent) -> UInt32? {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: return KeySym.returnKey
        case kVK_Tab: return KeySym.tab
        case kVK_Space: return KeySym.space
        case kVK_Delete: return KeySym.backSpace
        case kVK_ForwardDelete: return KeySym.delete
        case kVK_Escape: return KeySym.escape
        case kVK_LeftArrow: return KeySym.left
        case kVK_RightArrow: return KeySym.right
        case kVK_UpArrow: return KeySym.up
        case kVK_DownArrow: return KeySym.down
        case kVK_Home: return KeySym.home
        case kVK_End: return KeySym.end
        case kVK_PageUp: return KeySym.pageUp
        case kVK_PageDown: return KeySym.pageDown
        case kVK_Help: return KeySym.insert
        case kVK_F1: return KeySym.function(1)
        case kVK_F2: return KeySym.function(2)
        case kVK_F3: return KeySym.function(3)
        case kVK_F4: return KeySym.function(4)
        case kVK_F5: return KeySym.function(5)
        case kVK_F6: return KeySym.function(6)
        case kVK_F7: return KeySym.function(7)
        case kVK_F8: return KeySym.function(8)
        case kVK_F9: return KeySym.function(9)
        case kVK_F10: return KeySym.function(10)
        case kVK_F11: return KeySym.function(11)
        case kVK_F12: return KeySym.function(12)
        default: break
        }
        let useBase = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let text = (useBase ? event.charactersIgnoringModifiers?.lowercased() : event.characters) ?? ""
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
        return KeySym.character(scalar)
    }
}
#endif
