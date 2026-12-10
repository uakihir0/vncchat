import Foundation

/// High-level input helpers used by the UI and the AI agent.
extension RFBClient {
    public nonisolated func movePointer(x: Int, y: Int, buttons: PointerButtons = []) {
        send(.pointer(x: x, y: y, buttons: buttons))
    }

    /// Clicks `button` at a position `count` times (2 = double click).
    public nonisolated func click(x: Int, y: Int, button: PointerButtons = .left, count: Int = 1) {
        send(.pointer(x: x, y: y, buttons: []))
        for _ in 0..<max(1, count) {
            send(.pointer(x: x, y: y, buttons: button))
            send(.pointer(x: x, y: y, buttons: []))
        }
    }

    /// Scrolls by `steps` wheel notches (positive = down / right).
    public nonisolated func scroll(x: Int, y: Int, verticalSteps: Int = 0, horizontalSteps: Int = 0) {
        let vertical: PointerButtons = verticalSteps > 0 ? .wheelDown : .wheelUp
        for _ in 0..<abs(verticalSteps) {
            send(.pointer(x: x, y: y, buttons: vertical))
            send(.pointer(x: x, y: y, buttons: []))
        }
        let horizontal: PointerButtons = horizontalSteps > 0 ? .wheelRight : .wheelLeft
        for _ in 0..<abs(horizontalSteps) {
            send(.pointer(x: x, y: y, buttons: horizontal))
            send(.pointer(x: x, y: y, buttons: []))
        }
    }

    /// Drags with the left button from one point to another.
    public nonisolated func drag(fromX: Int, fromY: Int, toX: Int, toY: Int, steps: Int = 12) {
        send(.pointer(x: fromX, y: fromY, buttons: []))
        send(.pointer(x: fromX, y: fromY, buttons: .left))
        let n = max(1, steps)
        for i in 1...n {
            let x = fromX + (toX - fromX) * i / n
            let y = fromY + (toY - fromY) * i / n
            send(.pointer(x: x, y: y, buttons: .left))
        }
        send(.pointer(x: toX, y: toY, buttons: []))
    }

    public nonisolated func key(_ keysym: UInt32, down: Bool) {
        send(.key(keysym: keysym, down: down))
    }

    /// Presses and releases a key, optionally while holding modifiers.
    public nonisolated func press(_ keysym: UInt32, modifiers: [KeyModifier] = []) {
        for modifier in modifiers { send(.key(keysym: modifier.keysym, down: true)) }
        send(.key(keysym: keysym, down: true))
        send(.key(keysym: keysym, down: false))
        for modifier in modifiers.reversed() { send(.key(keysym: modifier.keysym, down: false)) }
    }

    /// Types text by sending a key press per character.
    ///
    /// Characters that need Shift on a US layout are wrapped in Shift down/up, because
    /// some servers (notably Apple Screen Sharing) map keysyms to physical keys.
    public nonisolated func type(_ text: String) {
        for character in text {
            if character.isNewline {
                // "\r\n" is a single Character; always produce exactly one Return.
                press(KeySym.returnKey)
                continue
            }
            for scalar in character.unicodeScalars {
                press(KeySym.character(scalar), modifiers: KeySym.requiresShift(scalar) ? [.shift] : [])
            }
        }
    }

    public nonisolated func sendClipboard(_ text: String) {
        send(.clipboard(text))
    }

    /// Requests a full (non-incremental) framebuffer update.
    public nonisolated func refresh() {
        send(.refresh)
    }
}
