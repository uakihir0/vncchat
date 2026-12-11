import CoreGraphics
import Foundation
import RFB

/// User input entry points. Clicks, scrolling and keys count as human input, which lets the AI
/// agent yield immediately (human takeover); merely moving the pointer does not.
extension SessionModel {
    private var acceptsInput: Bool { isConnected && !viewOnly }

    func userPointer(_ point: CGPoint, buttons: PointerButtons) {
        // Releases always go through so nothing stays pressed after switching to view only.
        guard acceptsInput || (isConnected && buttons.isEmpty), let client else { return }
        if buttons.isEmpty, !pointerButtonsHeld {
            // Hovering doesn't take over from the agent – only a click does. Moves aren't even sent
            // while it drives, so the remote pointer stays where the agent put it.
            guard !isAgentDriving() else { return }
        } else {
            noteHumanInput()
        }
        pointerButtonsHeld = !buttons.isEmpty
        pointerLocation = point
        client.movePointer(x: Int(point.x), y: Int(point.y), buttons: buttons)
    }

    func userClick(_ point: CGPoint, button: PointerButtons = .left, count: Int = 1) {
        guard acceptsInput, let client else { return }
        noteHumanInput()
        pointerLocation = point
        let modifiers = consumeStickyModifiers()
        modifiers.forEach { client.key($0.keysym, down: true) }
        client.click(x: Int(point.x), y: Int(point.y), button: button, count: count)
        modifiers.reversed().forEach { client.key($0.keysym, down: false) }
    }

    func userScroll(at point: CGPoint, vertical: Int, horizontal: Int = 0) {
        guard acceptsInput, let client, vertical != 0 || horizontal != 0 else { return }
        noteHumanInput()
        client.scroll(x: Int(point.x), y: Int(point.y), verticalSteps: vertical, horizontalSteps: horizontal)
    }

    func userKey(_ keysym: UInt32, down: Bool) {
        guard acceptsInput || (isConnected && !down), let client else { return }
        noteHumanInput()
        client.key(keysym, down: down)
    }

    /// Text from the software keyboard. Sticky modifiers turn the first character into a shortcut.
    func userType(_ text: String) {
        guard acceptsInput, let client, !text.isEmpty else { return }
        noteHumanInput()
        let modifiers = consumeStickyModifiers()
        if !modifiers.isEmpty, let scalar = text.unicodeScalars.first {
            client.press(KeySym.character(Unicode.Scalar(scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar)), modifiers: modifiers)
            let rest = String(text.unicodeScalars.dropFirst())
            if !rest.isEmpty { client.type(rest) }
        } else {
            client.type(text)
        }
    }

    func userPress(_ keysym: UInt32, modifiers: [KeyModifier] = []) {
        guard acceptsInput, let client else { return }
        noteHumanInput()
        let combined = Array(Set(modifiers).union(consumeStickyModifiers()))
        client.press(keysym, modifiers: KeyModifier.allCases.filter(combined.contains))
    }

    /// Types the local clipboard on the remote machine (handy for passwords and long text).
    func typeLocalClipboard() {
        guard let text = Platform.pasteboardString, !text.isEmpty else { return }
        userType(text)
    }

    func toggleSticky(_ modifier: KeyModifier) {
        if stickyModifiers.contains(modifier) {
            stickyModifiers.remove(modifier)
        } else {
            stickyModifiers.insert(modifier)
        }
    }

    private func consumeStickyModifiers() -> [KeyModifier] {
        defer { stickyModifiers.removeAll() }
        return KeyModifier.allCases.filter(stickyModifiers.contains)
    }

    private func noteHumanInput() {
        lastHumanInputAt = Date()
        onHumanInput?()
    }
}
