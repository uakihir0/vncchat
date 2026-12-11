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

/// One part of a `pressKeys` request: a chord to press or plain text to type.
public enum KeyStep: Sendable, Equatable {
    case chord(KeyChord)
    case text(String)

    /// Parses lenient key sequences such as "cmd+space, brave, return" or "cmd+l then return".
    /// In a sequence that presses at least one chord, plain words are typed as text. Returns `nil`
    /// when there is nothing to do or a part looks like a chord that can't be pressed ("fn+f11",
    /// or a lone "win"), so nothing is ever typed by accident.
    public static func parseSequence(_ text: String) -> [KeyStep]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A lone separator is the key itself.
        if trimmed.count == 1, let chord = KeyChord(parsing: trimmed) { return [.chord(chord)] }
        var parts: [String] = []
        var current = ""
        for character in text.replacingOccurrences(of: " then ", with: ",", options: .caseInsensitive) {
            // A separator right after "+" is the key itself, as in "cmd+," (Settings on macOS).
            if ",;→、".contains(character), !current.trimmingCharacters(in: .whitespaces).hasSuffix("+") {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        var steps: [KeyStep] = []
        for part in parts {
            if let chord = KeyChord(parsing: part) {
                steps.append(.chord(chord))
            } else if part.contains("+") {
                return nil
            } else {
                // Models sometimes quote what should be typed: `"brave"`.
                let text = part.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”「」`"))
                guard !text.isEmpty else { return nil }
                steps.append(.text(text))
            }
        }
        guard steps.contains(where: { if case .chord = $0 { true } else { false } }) else { return nil }
        return steps
    }
}
