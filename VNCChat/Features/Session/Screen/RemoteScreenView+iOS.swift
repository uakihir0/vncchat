#if os(iOS)
import RFB
import SwiftUI
import UIKit

/// Receives input produced by `RemoteScreenUIView`, in framebuffer coordinates.
@MainActor
protocol RemoteScreenInputHandler: AnyObject {
    func screenPointer(_ point: CGPoint, buttons: PointerButtons)
    func screenClick(_ point: CGPoint, button: PointerButtons)
    func screenScroll(_ point: CGPoint, vertical: Int, horizontal: Int)
    func screenKey(_ keysym: UInt32, down: Bool)
    func screenType(_ text: String)
}

/// UIKit view that draws the remote framebuffer and turns touches, pointer and keyboard
/// events into RFB input.
final class RemoteScreenUIView: UIView, UIGestureRecognizerDelegate {
    weak var inputHandler: RemoteScreenInputHandler?
    /// Called whenever the drawn screen rectangle changes (resize, zoom, pan).
    var onContentRectChange: ((CGRect) -> Void)?
    var touchMode: TouchInputMode = .direct
    var naturalScrolling = true
    var showsRemoteCursor = true { didSet { updateCursorLayer() } }

    private let contentLayer = CALayer()
    private let cursorLayer = CALayer()
    private let highlightLayer = CAShapeLayer()
    private(set) var geometry = ScreenGeometry()
    private var cursorHotspot = CGPoint.zero
    /// Pointer position in framebuffer pixels.
    private(set) var pointer = CGPoint(x: 100, y: 100)
    private var dragActive = false
    private var scrollRemainder = CGPoint.zero
    private var lastPinchCentroid: CGPoint?
    private var heldKeys: [UIKeyboardHIDUsage: UInt32] = [:]
    private var onePan: UIPanGestureRecognizer?
    private var pinch: UIPinchGestureRecognizer?
    /// Called when the software keyboard is dismissed by the system.
    var onSoftwareKeyboardDismissed: (() -> Void)?

    /// Hidden responder that brings up the software keyboard.
    let keyboardProxy = KeyboardProxyView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        contentLayer.magnificationFilter = .linear
        contentLayer.minificationFilter = .trilinear
        contentLayer.contentsGravity = .resize
        layer.addSublayer(contentLayer)
        cursorLayer.contentsGravity = .resize
        cursorLayer.zPosition = 10
        layer.addSublayer(cursorLayer)
        highlightLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.25).cgColor
        highlightLayer.strokeColor = UIColor.systemBlue.cgColor
        highlightLayer.lineWidth = 3
        highlightLayer.opacity = 0
        highlightLayer.zPosition = 11
        layer.addSublayer(highlightLayer)
        keyboardProxy.owner = self
        addSubview(keyboardProxy)
        installGestures()
        addInteraction(UIPointerInteraction(delegate: self))
        NotificationCenter.default.addObserver(self, selector: #selector(releaseHeldKeys),
                                               name: UIScene.willDeactivateNotification, object: nil)
        isAccessibilityElement = true
        accessibilityTraits = [.allowsDirectInteraction]
        accessibilityLabel = "Remote screen"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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
        cursorLayer.contents = cursor?.image
        if let cursor, let image = cursor.image {
            cursorHotspot = CGPoint(x: cursor.hotspotX, y: cursor.hotspotY)
            cursorLayer.bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        }
        updateCursorLayer()
    }

    /// Flashes a ring where the AI agent is about to act.
    func highlight(framebufferPoint point: CGPoint?) {
        guard let point else {
            highlightLayer.removeAllAnimations()
            highlightLayer.opacity = 0
            return
        }
        let center = geometry.viewPoint(for: point)
        let radius: CGFloat = 22
        highlightLayer.path = UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).cgPath
        highlightLayer.opacity = 1
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.3
        pulse.duration = 0.6
        pulse.autoreverses = true
        pulse.repeatCount = 3
        highlightLayer.add(pulse, forKey: "pulse")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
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
        updateCursorLayer()
    }

    private func updateCursorLayer() {
        let visible = showsRemoteCursor && cursorLayer.contents != nil && geometry.framebufferSize != .zero
        cursorLayer.isHidden = !visible
        guard visible else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = max(geometry.pointsPerPixel, 0.5)
        cursorLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        let tip = geometry.viewPoint(for: pointer)
        cursorLayer.anchorPoint = CGPoint(x: cursorHotspot.x / max(cursorLayer.bounds.width, 1),
                                          y: cursorHotspot.y / max(cursorLayer.bounds.height, 1))
        cursorLayer.position = tip
        CATransaction.commit()
    }

    func resetZoom() {
        geometry.reset()
        applyGeometry()
    }

    // MARK: Gestures

    private func installGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(twoFingerTap)

        let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap(_:)))
        secondaryClick.buttonMaskRequired = .secondary
        // Button masks only apply to mice / trackpads; without this, finger taps match too.
        secondaryClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        addGestureRecognizer(secondaryClick)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(longPress)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        onePan = pan

        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.delegate = self
        addGestureRecognizer(twoFingerPan)

        // Trackpad / mouse wheel scrolling (no touches).
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        self.pinch = pinch

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        let doubleTapTwoFingers = UITapGestureRecognizer(target: self, action: #selector(handleResetZoom))
        doubleTapTwoFingers.numberOfTouchesRequired = 2
        doubleTapTwoFingers.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTapTwoFingers)
        twoFingerTap.require(toFail: doubleTapTwoFingers)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // The pinch handles its own panning, so it must not run together with the two-finger pan.
        (g === pinch && other === onePan) || (g === onePan && other === pinch)
    }

    private func framebufferPoint(_ recognizer: UIGestureRecognizer) -> CGPoint {
        geometry.framebufferPoint(for: recognizer.location(in: self))
    }

    private func isIndirect(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer.numberOfTouches > 0 ? false : true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        becomeFirstResponderIfNeeded()
        if touchMode == .direct || recognizer.buttonMask != [] {
            pointer = framebufferPoint(recognizer)
        }
        updateCursorLayer()
        inputHandler?.screenClick(pointer, button: .left)
    }

    @objc private func handleSecondaryTap(_ recognizer: UITapGestureRecognizer) {
        if touchMode == .direct || recognizer.buttonMask == .secondary {
            pointer = framebufferPoint(recognizer)
        }
        updateCursorLayer()
        inputHandler?.screenClick(pointer, button: .right)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if touchMode == .direct { pointer = framebufferPoint(recognizer) }
        updateCursorLayer()
        inputHandler?.screenClick(pointer, button: .right)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        if touchMode == .trackpad, recognizer.buttonMask == [] {
            // Relative pointer movement, accelerated slightly.
            let delta = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            let scale = 1.6 / max(geometry.pointsPerPixel, 0.1)
            movePointer(by: CGPoint(x: delta.x * scale, y: delta.y * scale), buttons: [])
            return
        }
        if recognizer.state == .began {
            // Press where the finger landed, not where the pan was recognised.
            let location = recognizer.location(in: self)
            let translation = recognizer.translation(in: self)
            pointer = geometry.framebufferPoint(for: CGPoint(x: location.x - translation.x, y: location.y - translation.y))
        } else {
            pointer = framebufferPoint(recognizer)
        }
        updateCursorLayer()
        switch recognizer.state {
        case .began:
            dragActive = true
            inputHandler?.screenPointer(pointer, buttons: [])
            inputHandler?.screenPointer(pointer, buttons: .left)
        case .changed:
            inputHandler?.screenPointer(pointer, buttons: .left)
        default:
            if dragActive { inputHandler?.screenPointer(pointer, buttons: []) }
            dragActive = false
        }
    }

    private func movePointer(by delta: CGPoint, buttons: PointerButtons) {
        let size = geometry.framebufferSize
        pointer = CGPoint(x: min(max(pointer.x + delta.x, 0), max(size.width - 1, 0)),
                          y: min(max(pointer.y + delta.y, 0), max(size.height - 1, 0)))
        updateCursorLayer()
        inputHandler?.screenPointer(pointer, buttons: buttons)
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        if let pinch, pinch.state == .began || pinch.state == .changed { return }
        let delta = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        if geometry.zoom > 1.01 {
            geometry.pan(by: delta)
            applyGeometry()
        } else {
            scroll(by: delta, at: framebufferPoint(recognizer), stepSize: 24)
        }
        if recognizer.state == .ended { scrollRemainder = .zero }
    }

    @objc private func handleIndirectScroll(_ recognizer: UIPanGestureRecognizer) {
        let delta = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        scroll(by: delta, at: pointer, stepSize: 14)
        if recognizer.state == .ended { scrollRemainder = .zero }
    }

    private func scroll(by delta: CGPoint, at point: CGPoint, stepSize: CGFloat) {
        // Content follows the fingers with natural scrolling: dragging up scrolls down.
        let direction: CGFloat = naturalScrolling ? -1 : 1
        scrollRemainder.x += delta.x * direction
        scrollRemainder.y += delta.y * direction
        let vertical = Int(scrollRemainder.y / stepSize)
        let horizontal = Int(scrollRemainder.x / stepSize)
        scrollRemainder.y -= CGFloat(vertical) * stepSize
        scrollRemainder.x -= CGFloat(horizontal) * stepSize
        if vertical != 0 || horizontal != 0 {
            inputHandler?.screenScroll(point, vertical: vertical, horizontal: horizontal)
        }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        let centroid = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            lastPinchCentroid = centroid
        case .changed:
            if let last = lastPinchCentroid {
                geometry.pan(by: CGPoint(x: centroid.x - last.x, y: centroid.y - last.y))
            }
            geometry.zoom(by: recognizer.scale, around: centroid)
            recognizer.scale = 1
            lastPinchCentroid = centroid
            applyGeometry()
        default:
            lastPinchCentroid = nil
        }
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .changed || recognizer.state == .began else { return }
        pointer = framebufferPoint(recognizer)
        updateCursorLayer()
        inputHandler?.screenPointer(pointer, buttons: [])
    }

    @objc private func handleResetZoom() {
        resetZoom()
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { true }

    private func becomeFirstResponderIfNeeded() {
        if !isFirstResponder, !keyboardProxy.isFirstResponder { becomeFirstResponder() }
    }

    /// Releases every key still held on the server (e.g. when the app is backgrounded).
    @objc func releaseHeldKeys() {
        for keysym in heldKeys.values { inputHandler?.screenKey(keysym, down: false) }
        heldKeys.removeAll()
    }

    func setSoftwareKeyboardVisible(_ visible: Bool) {
        if visible {
            keyboardProxy.becomeFirstResponder()
        } else if keyboardProxy.isFirstResponder {
            becomeFirstResponder()
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: false) { super.pressesCancelled(presses, with: event) }
    }

    /// Sends hardware keyboard presses. Returns whether all presses were handled.
    @discardableResult
    func handle(_ presses: Set<UIPress>, down: Bool) -> Bool {
        var handled = true
        for press in presses {
            guard let key = press.key else { handled = false; continue }
            if down {
                guard let keysym = Self.keysym(for: key) else { handled = false; continue }
                heldKeys[key.keyCode] = keysym
                inputHandler?.screenKey(keysym, down: true)
            } else if let keysym = heldKeys.removeValue(forKey: key.keyCode) {
                inputHandler?.screenKey(keysym, down: false)
            }
        }
        return handled
    }

    static func keysym(for key: UIKey) -> UInt32? {
        switch key.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter: return KeySym.returnKey
        case .keyboardEscape: return KeySym.escape
        case .keyboardDeleteOrBackspace: return KeySym.backSpace
        case .keyboardDeleteForward: return KeySym.delete
        case .keyboardTab: return KeySym.tab
        case .keyboardSpacebar: return KeySym.space
        case .keyboardLeftArrow: return KeySym.left
        case .keyboardRightArrow: return KeySym.right
        case .keyboardUpArrow: return KeySym.up
        case .keyboardDownArrow: return KeySym.down
        case .keyboardHome: return KeySym.home
        case .keyboardEnd: return KeySym.end
        case .keyboardPageUp: return KeySym.pageUp
        case .keyboardPageDown: return KeySym.pageDown
        case .keyboardInsert: return KeySym.insert
        case .keyboardLeftShift: return KeySym.shiftLeft
        case .keyboardRightShift: return KeySym.shiftRight
        case .keyboardLeftControl: return KeySym.controlLeft
        case .keyboardRightControl: return KeySym.controlRight
        case .keyboardLeftAlt: return KeySym.altLeft
        case .keyboardRightAlt: return KeySym.altRight
        case .keyboardLeftGUI: return KeySym.superLeft
        case .keyboardRightGUI: return KeySym.superRight
        case .keyboardCapsLock: return KeySym.capsLock
        default: break
        }
        let raw = key.keyCode.rawValue
        if raw >= UIKeyboardHIDUsage.keyboardF1.rawValue, raw <= UIKeyboardHIDUsage.keyboardF12.rawValue {
            return KeySym.function(raw - UIKeyboardHIDUsage.keyboardF1.rawValue + 1)
        }
        // With Command / Control / Option held, send the base character so shortcuts work.
        let useBase = !key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty
        let text = useBase ? key.charactersIgnoringModifiers.lowercased() : key.characters
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
        return KeySym.character(scalar)
    }
}

extension RemoteScreenUIView: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        // The remote cursor is drawn by the view, so hide the system pointer.
        showsRemoteCursor ? .hidden() : nil
    }
}

/// Invisible text input that shows the software keyboard and forwards typing.
final class KeyboardProxyView: UIView, UIKeyInput {
    weak var owner: RemoteScreenUIView?

    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable

    override var canBecomeFirstResponder: Bool { true }

    func insertText(_ text: String) {
        owner?.inputHandler?.screenType(text)
    }

    func deleteBackward() {
        owner?.inputHandler?.screenKey(KeySym.backSpace, down: true)
        owner?.inputHandler?.screenKey(KeySym.backSpace, down: false)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if owner?.handle(presses, down: true) != true { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if owner?.handle(presses, down: false) != true { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if owner?.handle(presses, down: false) != true { super.pressesCancelled(presses, with: event) }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { owner?.onSoftwareKeyboardDismissed?() }
        return resigned
    }
}
#endif
