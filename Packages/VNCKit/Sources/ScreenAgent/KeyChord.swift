import Foundation
import RFB

/// A key with modifiers, parsed from strings such as "cmd+space", "Ctrl+Shift+T" or "return".
public struct KeyChord: Sendable, Equatable, CustomStringConvertible {
    public var modifiers: [KeyModifier]
    public var keysym: UInt32
    public var keyName: String

    public init(modifiers: [KeyModifier], keysym: UInt32, keyName: String) {
        self.modifiers = modifiers
        self.keysym = keysym
        self.keyName = keyName
    }

    public init?(parsing text: String) {
        let parts = text
            .replacingOccurrences(of: " ", with: "")
            .split(whereSeparator: { $0 == "+" || $0 == "-" })
            .map(String.init)
        guard let last = parts.last, !last.isEmpty else { return nil }
        var modifiers: [KeyModifier] = []
        for part in parts.dropLast() {
            guard let modifier = KeyModifier(name: part) else { return nil }
            if !modifiers.contains(modifier) { modifiers.append(modifier) }
        }
        if let named = NamedKey(name: last) {
            self.init(modifiers: modifiers, keysym: named.keysym, keyName: named.rawValue)
        } else if last.unicodeScalars.count == 1, let scalar = last.lowercased().unicodeScalars.first {
            self.init(modifiers: modifiers, keysym: KeySym.character(scalar), keyName: last.lowercased())
        } else {
            return nil
        }
    }

    public var description: String {
        (modifiers.map(\.rawValue) + [keyName]).joined(separator: "+")
    }
}
