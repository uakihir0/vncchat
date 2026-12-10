import Foundation

/// Decoder for ZRLE (encoding 16) tile data after zlib decompression.
enum ZRLEDecoder {
    static let tileSize = 64

    static func decode(_ data: [UInt8], rect: RFBRect, into framebuffer: Framebuffer) throws {
        var c = ByteCursor(data)
        var tile = [UInt32](repeating: 0, count: tileSize * tileSize)
        var palette = [UInt32](repeating: 0, count: 128)
        var ty = rect.y
        while ty < rect.maxY {
            let th = min(tileSize, rect.maxY - ty)
            var tx = rect.x
            while tx < rect.maxX {
                let tw = min(tileSize, rect.maxX - tx)
                let count = tw * th
                let subencoding = Int(try c.u8())
                switch subencoding {
                case 0:
                    for i in 0..<count { tile[i] = try c.cpixel() }
                case 1:
                    let pixel = try c.cpixel()
                    for i in 0..<count { tile[i] = pixel }
                case 2...16:
                    let size = subencoding
                    for i in 0..<size { palette[i] = try c.cpixel() }
                    let bits = size == 2 ? 1 : (size <= 4 ? 2 : 4)
                    let mask = (1 << bits) - 1
                    for row in 0..<th {
                        var byte = 0, available = 0
                        for col in 0..<tw {
                            if available == 0 {
                                byte = Int(try c.u8())
                                available = 8
                            }
                            available -= bits
                            let index = (byte >> available) & mask
                            guard index < size else { throw RFBError.protocolViolation("ZRLE palette index out of range") }
                            tile[row * tw + col] = palette[index]
                        }
                    }
                case 128:
                    var i = 0
                    while i < count {
                        let pixel = try c.cpixel()
                        let length = try runLength(&c)
                        guard i + length <= count else { throw RFBError.protocolViolation("ZRLE run overflows tile") }
                        for k in i..<(i + length) { tile[k] = pixel }
                        i += length
                    }
                case 130...255:
                    let size = subencoding - 128
                    for i in 0..<size { palette[i] = try c.cpixel() }
                    var i = 0
                    while i < count {
                        let byte = Int(try c.u8())
                        let index = byte & 0x7F
                        guard index < size else { throw RFBError.protocolViolation("ZRLE palette index out of range") }
                        let length = byte & 0x80 != 0 ? try runLength(&c) : 1
                        guard i + length <= count else { throw RFBError.protocolViolation("ZRLE run overflows tile") }
                        for k in i..<(i + length) { tile[k] = palette[index] }
                        i += length
                    }
                default:
                    throw RFBError.protocolViolation("invalid ZRLE subencoding \(subencoding)")
                }
                framebuffer.write(RFBRect(x: tx, y: ty, width: tw, height: th), pixels: tile)
                tx += tileSize
            }
            ty += tileSize
        }
    }

    private static func runLength(_ c: inout ByteCursor) throws -> Int {
        var length = 1
        var byte: UInt8
        repeat {
            byte = try c.u8()
            length += Int(byte)
        } while byte == 255
        return length
    }
}
