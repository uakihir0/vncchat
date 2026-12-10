import Foundation

/// Decoders for the stream-oriented encodings.
extension RFBClient {
    func decodeRRE(_ rect: RFBRect) async throws {
        let count = Int(try await readU32())
        guard count <= rect.area else { throw RFBError.protocolViolation("too many RRE subrectangles") }
        let background = try await readPixel32()
        framebuffer.fill(rect, with: background)
        // Decode in bounded chunks so a huge subrectangle count never needs a huge buffer.
        var remaining = count
        while remaining > 0 {
            let batch = min(remaining, 4096)
            remaining -= batch
            var c = ByteCursor(try await readBytes(batch * 12))
            for _ in 0..<batch {
                let pixel = try c.pixel32()
                let x = Int(try c.u8()) << 8 | Int(try c.u8())
                let y = Int(try c.u8()) << 8 | Int(try c.u8())
                let w = Int(try c.u8()) << 8 | Int(try c.u8())
                let h = Int(try c.u8()) << 8 | Int(try c.u8())
                framebuffer.fill(RFBRect(x: rect.x + x, y: rect.y + y, width: w, height: h).intersection(rect), with: pixel)
            }
        }
    }

    func decodeHextile(_ rect: RFBRect) async throws {
        var background: UInt32 = 0
        var foreground: UInt32 = 0
        var ty = rect.y
        while ty < rect.maxY {
            let th = min(16, rect.maxY - ty)
            var tx = rect.x
            while tx < rect.maxX {
                let tw = min(16, rect.maxX - tx)
                let tile = RFBRect(x: tx, y: ty, width: tw, height: th)
                let mask = try await readU8()
                if mask & 0x01 != 0 {
                    try await decodeRawPixels(tile)
                } else {
                    if mask & 0x02 != 0 { background = try await readPixel32() }
                    framebuffer.fill(tile, with: background)
                    if mask & 0x04 != 0 { foreground = try await readPixel32() }
                    if mask & 0x08 != 0 {
                        let count = Int(try await readU8())
                        let coloured = mask & 0x10 != 0
                        let length = count * (coloured ? 6 : 2)
                        try await fill(length)
                        var c = ByteCursor(Array(buffer[cursor..<(cursor + length)]))
                        cursor += length
                        for _ in 0..<count {
                            let pixel = coloured ? try c.pixel32() : foreground
                            let xy = Int(try c.u8()), wh = Int(try c.u8())
                            let sub = RFBRect(x: tx + (xy >> 4), y: ty + (xy & 0x0F),
                                              width: (wh >> 4) + 1, height: (wh & 0x0F) + 1)
                            framebuffer.fill(sub.intersection(tile), with: pixel)
                        }
                    }
                }
                tx += 16
            }
            ty += 16
        }
    }

    func decodeZlib(_ rect: RFBRect) async throws {
        let length = Int(try await readU32())
        guard length <= rect.area * 8 + 1024 else { throw RFBError.protocolViolation("zlib rectangle too large") }
        let compressed = try await readBytes(length)
        if zlibInflater == nil { zlibInflater = try ZlibInflater() }
        let raw = try zlibInflater!.inflate(compressed, limit: rect.area * 4)
        guard raw.count == rect.area * 4 else { throw RFBError.protocolViolation("short zlib rectangle") }
        raw.withUnsafeBytes { framebuffer.write(rect, bgrx: $0) }
    }

    func decodeZRLE(_ rect: RFBRect) async throws {
        let length = Int(try await readU32())
        guard length <= rect.area * 8 + 4096 else { throw RFBError.protocolViolation("ZRLE rectangle too large") }
        let compressed = try await readBytes(length)
        if zrleInflater == nil { zrleInflater = try ZlibInflater() }
        let tiles = ((rect.width + 63) / 64) * ((rect.height + 63) / 64)
        let data = try zrleInflater!.inflate(compressed, limit: rect.area * 4 + tiles * (1 + 128 * 3))
        try ZRLEDecoder.decode(data, rect: rect, into: framebuffer)
    }

    func decodeTight(_ rect: RFBRect) async throws {
        let control = try await readU8()
        for stream in 0..<4 where control & (1 << stream) != 0 {
            tightInflaters[stream] = nil
        }
        let type = control >> 4
        switch type {
        case 0x08: // Fill
            let rgb = try await readBytes(3)
            framebuffer.fill(rect, with: .rgb(rgb[0], rgb[1], rgb[2]))
        case 0x09: // JPEG
            let length = try await readCompactLength()
            guard length <= rect.area * 4 + 4096 else { throw RFBError.protocolViolation("Tight JPEG too large") }
            let jpeg = try await readBytes(length)
            guard !rect.isEmpty else { return }
            framebuffer.write(rect, pixels: try TightDecoder.jpegPixels(jpeg, width: rect.width, height: rect.height))
        case 0x00...0x07: // Basic compression
            let streamID = Int(type & 0x03)
            var filter = TightDecoder.Filter.copy
            if type & 0x04 != 0 {
                let id = try await readU8()
                guard let explicit = TightDecoder.Filter(rawValue: id) else {
                    throw RFBError.protocolViolation("unknown Tight filter \(id)")
                }
                filter = explicit
            }
            var palette: [UInt32] = []
            if filter == .palette {
                let colours = Int(try await readU8()) + 1
                let bytes = try await readBytes(colours * 3)
                palette = (0..<colours).map { .rgb(bytes[$0 * 3], bytes[$0 * 3 + 1], bytes[$0 * 3 + 2]) }
            }
            let size = TightDecoder.dataSize(width: rect.width, height: rect.height, filter: filter, paletteSize: palette.count)
            let data: [UInt8]
            if size < 12 {
                data = try await readBytes(size)
            } else {
                let length = try await readCompactLength()
                guard length <= size * 2 + 1024 else { throw RFBError.protocolViolation("Tight data too large") }
                let compressed = try await readBytes(length)
                if tightInflaters[streamID] == nil { tightInflaters[streamID] = try ZlibInflater() }
                data = try tightInflaters[streamID]!.inflate(compressed, limit: size)
            }
            guard data.count == size else { throw RFBError.protocolViolation("short Tight data") }
            framebuffer.write(rect, pixels: try TightDecoder.pixels(
                from: data, width: rect.width, height: rect.height, filter: filter, palette: palette
            ))
        default:
            throw RFBError.protocolViolation("invalid Tight compression control \(control)")
        }
    }

    func decodeRawPixels(_ rect: RFBRect) async throws {
        let length = rect.area * 4
        try await fill(length)
        let start = cursor
        buffer.withUnsafeBytes { raw in
            framebuffer.write(rect, bgrx: UnsafeRawBufferPointer(rebasing: raw[start..<(start + length)]))
        }
        cursor += length
    }

    private func readPixel32() async throws -> UInt32 {
        try await fill(4)
        defer { cursor += 4 }
        return UInt32(buffer[cursor]) | UInt32(buffer[cursor + 1]) << 8
            | UInt32(buffer[cursor + 2]) << 16 | UInt32(buffer[cursor + 3]) << 24
    }

    /// Tight "compact length": 1 to 3 bytes, 7 bits each, little endian.
    private func readCompactLength() async throws -> Int {
        let b0 = Int(try await readU8())
        var length = b0 & 0x7F
        if b0 & 0x80 != 0 {
            let b1 = Int(try await readU8())
            length |= (b1 & 0x7F) << 7
            if b1 & 0x80 != 0 {
                length |= Int(try await readU8()) << 14
            }
        }
        return length
    }
}
