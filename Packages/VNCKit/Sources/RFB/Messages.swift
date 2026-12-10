import Foundation

/// RFB security types (RFC 6143 §7.2 and IANA registry).
public enum SecurityType: UInt8, Sendable, CaseIterable {
    case invalid = 0
    case none = 1
    case vncAuthentication = 2
    case appleRemoteDesktop = 30
}

/// RFB encoding and pseudo-encoding identifiers.
public struct RFBEncoding: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public var rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }

    public static let raw = RFBEncoding(rawValue: 0)
    public static let copyRect = RFBEncoding(rawValue: 1)
    public static let rre = RFBEncoding(rawValue: 2)
    public static let hextile = RFBEncoding(rawValue: 5)
    public static let zlib = RFBEncoding(rawValue: 6)
    public static let tight = RFBEncoding(rawValue: 7)
    public static let zrle = RFBEncoding(rawValue: 16)

    // Pseudo-encodings
    public static let cursor = RFBEncoding(rawValue: -239)
    public static let desktopSize = RFBEncoding(rawValue: -223)
    public static let lastRect = RFBEncoding(rawValue: -224)
    public static let extendedDesktopSize = RFBEncoding(rawValue: -308)

    /// Tight JPEG quality hint, 0 (worst) ... 9 (best).
    public static func jpegQuality(_ level: Int) -> RFBEncoding {
        RFBEncoding(rawValue: -32 + Int32(min(max(level, 0), 9)))
    }

    /// zlib compression level hint, 0 (fast) ... 9 (best).
    public static func compressionLevel(_ level: Int) -> RFBEncoding {
        RFBEncoding(rawValue: -256 + Int32(min(max(level, 0), 9)))
    }

    public var description: String {
        switch self {
        case .raw: "Raw"
        case .copyRect: "CopyRect"
        case .rre: "RRE"
        case .hextile: "Hextile"
        case .zlib: "Zlib"
        case .tight: "Tight"
        case .zrle: "ZRLE"
        case .cursor: "Cursor"
        case .desktopSize: "DesktopSize"
        case .lastRect: "LastRect"
        case .extendedDesktopSize: "ExtendedDesktopSize"
        default: "Encoding(\(rawValue))"
        }
    }
}

/// Mouse button bit mask used by `PointerEvent`.
public struct PointerButtons: OptionSet, Sendable, Hashable {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let left = PointerButtons(rawValue: 1 << 0)
    public static let middle = PointerButtons(rawValue: 1 << 1)
    public static let right = PointerButtons(rawValue: 1 << 2)
    public static let wheelUp = PointerButtons(rawValue: 1 << 3)
    public static let wheelDown = PointerButtons(rawValue: 1 << 4)
    public static let wheelLeft = PointerButtons(rawValue: 1 << 5)
    public static let wheelRight = PointerButtons(rawValue: 1 << 6)
}

/// Builders for client-to-server messages (RFC 6143 §7.5).
public enum ClientMessage {
    public static func setPixelFormat(_ format: PixelFormat) -> Data {
        var w = ByteWriter()
        w.u8(0)
        w.zeros(3)
        w.append(format.encoded)
        return w.data
    }

    public static func setEncodings(_ encodings: [RFBEncoding]) -> Data {
        var w = ByteWriter(capacity: 4 + encodings.count * 4)
        w.u8(2)
        w.zeros(1)
        w.u16(UInt16(encodings.count))
        for encoding in encodings { w.s32(encoding.rawValue) }
        return w.data
    }

    public static func framebufferUpdateRequest(incremental: Bool, rect: RFBRect) -> Data {
        var w = ByteWriter()
        w.u8(3)
        w.u8(incremental ? 1 : 0)
        w.u16(UInt16(clamping: rect.x))
        w.u16(UInt16(clamping: rect.y))
        w.u16(UInt16(clamping: rect.width))
        w.u16(UInt16(clamping: rect.height))
        return w.data
    }

    public static func keyEvent(keysym: UInt32, down: Bool) -> Data {
        var w = ByteWriter()
        w.u8(4)
        w.u8(down ? 1 : 0)
        w.zeros(2)
        w.u32(keysym)
        return w.data
    }

    public static func pointerEvent(x: Int, y: Int, buttons: PointerButtons) -> Data {
        var w = ByteWriter()
        w.u8(5)
        w.u8(buttons.rawValue)
        w.u16(UInt16(clamping: x))
        w.u16(UInt16(clamping: y))
        return w.data
    }

    public static func clientCutText(_ text: String) -> Data {
        // The classic message carries ISO 8859-1; unrepresentable characters become "?".
        let latin1 = text.unicodeScalars.map { $0.value <= 0xFF ? UInt8($0.value) : UInt8(ascii: "?") }
        var w = ByteWriter(capacity: 8 + latin1.count)
        w.u8(6)
        w.zeros(3)
        w.u32(UInt32(latin1.count))
        w.append(latin1)
        return w.data
    }
}

/// Image quality / bandwidth trade-off for a session.
public enum StreamQuality: String, Sendable, CaseIterable, Codable, Identifiable {
    /// Pixel-exact encodings only (ZRLE, Hextile ...). Best on a LAN.
    case lossless
    /// Prefers Tight with high-quality JPEG for photographic content.
    case balanced
    /// Aggressive JPEG and compression for slow networks.
    case lowBandwidth

    public var id: String { rawValue }
}
