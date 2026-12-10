import Foundation

/// Synchronous cursor over decompressed bytes.
struct ByteCursor {
    let bytes: [UInt8]
    var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var remaining: Int { bytes.count - offset }

    mutating func u8() throws -> UInt8 {
        guard offset < bytes.count else { throw RFBError.protocolViolation("truncated encoded data") }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func require(_ count: Int) throws {
        guard count >= 0, remaining >= count else { throw RFBError.protocolViolation("truncated encoded data") }
    }

    /// ZRLE CPIXEL for the BGRX format: the three least significant bytes, little endian (B, G, R).
    mutating func cpixel() throws -> UInt32 {
        try require(3)
        defer { offset += 3 }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16
    }

    /// Tight TPIXEL: always R, G, B.
    mutating func tpixel() throws -> UInt32 {
        try require(3)
        defer { offset += 3 }
        return UInt32(bytes[offset]) << 16 | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2])
    }

    /// Full 32-bit little endian pixel.
    mutating func pixel32() throws -> UInt32 {
        try require(4)
        defer { offset += 4 }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}
