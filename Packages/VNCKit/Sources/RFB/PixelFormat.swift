import Foundation

/// RFB pixel format description (RFC 6143 §7.4).
public struct PixelFormat: Sendable, Equatable {
    public var bitsPerPixel: UInt8
    public var depth: UInt8
    public var bigEndian: Bool
    public var trueColor: Bool
    public var redMax: UInt16
    public var greenMax: UInt16
    public var blueMax: UInt16
    public var redShift: UInt8
    public var greenShift: UInt8
    public var blueShift: UInt8

    public init(
        bitsPerPixel: UInt8, depth: UInt8, bigEndian: Bool, trueColor: Bool,
        redMax: UInt16, greenMax: UInt16, blueMax: UInt16,
        redShift: UInt8, greenShift: UInt8, blueShift: UInt8
    ) {
        self.bitsPerPixel = bitsPerPixel
        self.depth = depth
        self.bigEndian = bigEndian
        self.trueColor = trueColor
        self.redMax = redMax
        self.greenMax = greenMax
        self.blueMax = blueMax
        self.redShift = redShift
        self.greenShift = greenShift
        self.blueShift = blueShift
    }

    /// The format the client always requests: 32bpp little endian `0x00RRGGBB`,
    /// i.e. `B, G, R, X` in memory, which maps directly onto a BGRX `CGImage`.
    public static let bgrx32 = PixelFormat(
        bitsPerPixel: 32, depth: 24, bigEndian: false, trueColor: true,
        redMax: 255, greenMax: 255, blueMax: 255,
        redShift: 16, greenShift: 8, blueShift: 0
    )

    public var bytesPerPixel: Int { Int(bitsPerPixel) / 8 }

    /// Bytes per "compressed pixel" (CPIXEL / TPIXEL) used by ZRLE and Tight.
    public var bytesPerCompressedPixel: Int {
        if trueColor, bitsPerPixel == 32, depth <= 24,
           redMax <= 255, greenMax <= 255, blueMax <= 255 {
            return 3
        }
        return bytesPerPixel
    }

    /// Wire representation (16 bytes).
    public var encoded: [UInt8] {
        var w = ByteWriter()
        w.u8(bitsPerPixel)
        w.u8(depth)
        w.u8(bigEndian ? 1 : 0)
        w.u8(trueColor ? 1 : 0)
        w.u16(redMax)
        w.u16(greenMax)
        w.u16(blueMax)
        w.u8(redShift)
        w.u8(greenShift)
        w.u8(blueShift)
        w.zeros(3)
        return w.bytes
    }

    public init(decoding bytes: some Collection<UInt8>) throws {
        let b = Array(bytes)
        guard b.count >= 16 else { throw RFBError.protocolViolation("short pixel format") }
        self.init(
            bitsPerPixel: b[0], depth: b[1], bigEndian: b[2] != 0, trueColor: b[3] != 0,
            redMax: UInt16(b[4]) << 8 | UInt16(b[5]),
            greenMax: UInt16(b[6]) << 8 | UInt16(b[7]),
            blueMax: UInt16(b[8]) << 8 | UInt16(b[9]),
            redShift: b[10], greenShift: b[11], blueShift: b[12]
        )
    }
}
