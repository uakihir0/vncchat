import Foundation

/// X11 keysym values used by RFB `KeyEvent` messages.
public enum KeySym {
    public static let backSpace: UInt32 = 0xFF08
    public static let tab: UInt32 = 0xFF09
    public static let returnKey: UInt32 = 0xFF0D
    public static let escape: UInt32 = 0xFF1B
    public static let delete: UInt32 = 0xFFFF
    public static let home: UInt32 = 0xFF50
    public static let left: UInt32 = 0xFF51
    public static let up: UInt32 = 0xFF52
    public static let right: UInt32 = 0xFF53
    public static let down: UInt32 = 0xFF54
    public static let pageUp: UInt32 = 0xFF55
    public static let pageDown: UInt32 = 0xFF56
    public static let end: UInt32 = 0xFF57
    public static let insert: UInt32 = 0xFF63
    public static let shiftLeft: UInt32 = 0xFFE1
    public static let shiftRight: UInt32 = 0xFFE2
    public static let controlLeft: UInt32 = 0xFFE3
    public static let controlRight: UInt32 = 0xFFE4
    public static let capsLock: UInt32 = 0xFFE5
    public static let metaLeft: UInt32 = 0xFFE7
    public static let metaRight: UInt32 = 0xFFE8
    public static let altLeft: UInt32 = 0xFFE9
    public static let altRight: UInt32 = 0xFFEA
    public static let superLeft: UInt32 = 0xFFEB
    public static let superRight: UInt32 = 0xFFEC
    public static let space: UInt32 = 0x0020

    /// F1 ... F24.
    public static func function(_ number: Int) -> UInt32 {
        0xFFBE + UInt32(min(max(number, 1), 24) - 1)
    }

    /// Keysym for a printable character.
    public static func character(_ scalar: Unicode.Scalar) -> UInt32 {
        switch scalar.value {
        case 0x0A, 0x0D: return returnKey
        case 0x09: return tab
        case 0x08: return backSpace
        case 0x1B: return escape
        case 0x7F: return delete
        case 0x20...0x7E, 0xA0...0xFF: return scalar.value
        default: return 0x0100_0000 | scalar.value
        }
    }

    /// Whether typing `scalar` on a US layout requires Shift.
    public static func requiresShift(_ scalar: Unicode.Scalar) -> Bool {
        if ("A"..."Z").contains(scalar) { return true }
        return "~!@#$%^&*()_+{}|:\"<>?".unicodeScalars.contains(scalar)
    }
}

/// Modifier keys that can be combined into shortcuts.
public enum KeyModifier: String, Sendable, CaseIterable, Codable, Hashable {
    case shift, control, option, command

    public var keysym: UInt32 {
        switch self {
        case .shift: KeySym.shiftLeft
        case .control: KeySym.controlLeft
        case .option: KeySym.altLeft
        // macOS and most Linux servers treat Super as the Command / Windows key.
        case .command: KeySym.superLeft
        }
    }
}

/// Named keys understood by the AI agent and the on-screen key bar.
public enum NamedKey: String, Sendable, CaseIterable, Codable, Hashable {
    case returnKey = "return", tab, escape, backspace, delete, space
    case up, down, left, right, home, end, pageUp = "pageup", pageDown = "pagedown"
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12

    public var keysym: UInt32 {
        switch self {
        case .returnKey: KeySym.returnKey
        case .tab: KeySym.tab
        case .escape: KeySym.escape
        case .backspace: KeySym.backSpace
        case .delete: KeySym.delete
        case .space: KeySym.space
        case .up: KeySym.up
        case .down: KeySym.down
        case .left: KeySym.left
        case .right: KeySym.right
        case .home: KeySym.home
        case .end: KeySym.end
        case .pageUp: KeySym.pageUp
        case .pageDown: KeySym.pageDown
        case .f1: KeySym.function(1)
        case .f2: KeySym.function(2)
        case .f3: KeySym.function(3)
        case .f4: KeySym.function(4)
        case .f5: KeySym.function(5)
        case .f6: KeySym.function(6)
        case .f7: KeySym.function(7)
        case .f8: KeySym.function(8)
        case .f9: KeySym.function(9)
        case .f10: KeySym.function(10)
        case .f11: KeySym.function(11)
        case .f12: KeySym.function(12)
        }
    }

    /// Parses names such as "Enter", "ESC", "PageDown", "F5".
    public init?(name: String) {
        let normalized = name.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")
        switch normalized {
        case "enter", "return", "ret": self = .returnKey
        case "esc", "escape": self = .escape
        case "backspace", "bksp": self = .backspace
        case "del", "delete", "forwarddelete": self = .delete
        case "spacebar", "space": self = .space
        case "arrowup", "up", "uparrow": self = .up
        case "arrowdown", "down", "downarrow": self = .down
        case "arrowleft", "left", "leftarrow": self = .left
        case "arrowright", "right", "rightarrow": self = .right
        case "pgup", "pageup": self = .pageUp
        case "pgdn", "pagedown": self = .pageDown
        default:
            guard let key = NamedKey(rawValue: normalized) else { return nil }
            self = key
        }
    }
}

extension KeyModifier {
    /// Parses names such as "cmd", "ctrl", "alt", "⌘".
    public init?(name: String) {
        switch name.lowercased().trimmingCharacters(in: .whitespaces) {
        case "shift", "⇧": self = .shift
        case "ctrl", "control", "⌃": self = .control
        case "alt", "option", "opt", "⌥": self = .option
        case "cmd", "command", "meta", "super", "win", "windows", "⌘": self = .command
        default: return nil
        }
    }
}
