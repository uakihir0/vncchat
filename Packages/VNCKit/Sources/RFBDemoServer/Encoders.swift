import Foundation
import RFB

/// Server-side rectangle encoders for the demo server. They intentionally exercise
/// several sub-encodings so the client decoders get covered by round-trip tests.
final class RectangleEncoder {
    private var zrleStream: ZlibDeflater?
    private var zlibStream: ZlibDeflater?
    private var tightStreams: [ZlibDeflater?] = [nil, nil, nil, nil]

    /// Encodings this server can produce, in its own preference order.
    static let supported: [RFBEncoding] = [.tight, .zrle, .hextile, .zlib, .rre, .raw]

    /// Picks the client's most preferred encoding that the server supports.
    static func choose(from clientEncodings: [RFBEncoding]) -> RFBEncoding {
        clientEncodings.first(where: { supported.contains($0) }) ?? .raw
    }

    func encode(_ pixels: [UInt32], rect: RFBRect, encoding: RFBEncoding) throws -> [UInt8] {
        switch encoding {
        case .zrle: return try zrle(pixels, rect: rect)
        case .hextile: return hextile(pixels, rect: rect)
        case .rre: return rre(pixels, rect: rect)
        case .zlib: return try zlib(pixels, rect: rect)
        case .tight: return try tight(pixels, rect: rect)
        default: return raw(pixels)
        }
    }

    // MARK: Raw

    func raw(_ pixels: [UInt32]) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(pixels.count * 4)
        for p in pixels { appendPixel32(p, to: &out) }
        return out
    }

    // MARK: RRE

    func rre(_ pixels: [UInt32], rect: RFBRect) -> [UInt8] {
        let background = mostCommon(pixels)
        var subrects: [(UInt32, Int, Int, Int)] = [] // pixel, x, y, width
        for row in 0..<rect.height {
            var col = 0
            while col < rect.width {
                let p = pixels[row * rect.width + col]
                guard p != background else { col += 1; continue }
                var end = col + 1
                while end < rect.width, pixels[row * rect.width + end] == p { end += 1 }
                subrects.append((p, col, row, end - col))
                col = end
            }
        }
        var w = ByteWriter()
        w.u32(UInt32(subrects.count))
        var out = w.bytes
        appendPixel32(background, to: &out)
        for (p, x, y, width) in subrects {
            appendPixel32(p, to: &out)
            var s = ByteWriter()
            s.u16(UInt16(x)); s.u16(UInt16(y)); s.u16(UInt16(width)); s.u16(1)
            out += s.bytes
        }
        return out
    }

    // MARK: Hextile

    func hextile(_ pixels: [UInt32], rect: RFBRect) -> [UInt8] {
        var out = [UInt8]()
        var lastBackground: UInt32?
        var ty = 0
        while ty < rect.height {
            let th = min(16, rect.height - ty)
            var tx = 0
            while tx < rect.width {
                let tw = min(16, rect.width - tx)
                var tile = [UInt32]()
                for row in ty..<(ty + th) { tile += pixels[(row * rect.width + tx)..<(row * rect.width + tx + tw)] }
                let background = mostCommon(tile)
                var runs: [(UInt32, Int, Int, Int)] = []
                for row in 0..<th {
                    var col = 0
                    while col < tw {
                        let p = tile[row * tw + col]
                        guard p != background else { col += 1; continue }
                        var end = col + 1
                        while end < tw, tile[row * tw + end] == p { end += 1 }
                        runs.append((p, col, row, end - col))
                        col = end
                    }
                }
                let colours = Set(runs.map(\.0))
                if runs.count > 40 {
                    out.append(0x01)
                    for p in tile { appendPixel32(p, to: &out) }
                    lastBackground = nil // Raw tiles invalidate the background per spec usage.
                } else {
                    var mask: UInt8 = 0
                    if background != lastBackground { mask |= 0x02 }
                    if !runs.isEmpty {
                        mask |= 0x08
                        mask |= colours.count == 1 ? 0x04 : 0x10
                    }
                    out.append(mask)
                    if mask & 0x02 != 0 { appendPixel32(background, to: &out) }
                    if mask & 0x04 != 0 { appendPixel32(colours.first!, to: &out) }
                    if mask & 0x08 != 0 {
                        out.append(UInt8(runs.count))
                        for (p, x, y, width) in runs {
                            if mask & 0x10 != 0 { appendPixel32(p, to: &out) }
                            out.append(UInt8(x << 4 | y))
                            out.append(UInt8((width - 1) << 4))
                        }
                    }
                    lastBackground = background
                }
                tx += 16
            }
            ty += 16
        }
        return out
    }

    // MARK: Zlib

    func zlib(_ pixels: [UInt32], rect: RFBRect) throws -> [UInt8] {
        if zlibStream == nil { zlibStream = try ZlibDeflater() }
        let compressed = try zlibStream!.deflate(raw(pixels))
        var w = ByteWriter()
        w.u32(UInt32(compressed.count))
        return w.bytes + compressed
    }

    // MARK: ZRLE

    func zrle(_ pixels: [UInt32], rect: RFBRect) throws -> [UInt8] {
        var data = [UInt8]()
        var ty = 0
        var variant = 0
        while ty < rect.height {
            let th = min(64, rect.height - ty)
            var tx = 0
            while tx < rect.width {
                let tw = min(64, rect.width - tx)
                var tile = [UInt32]()
                for row in ty..<(ty + th) { tile += pixels[(row * rect.width + tx)..<(row * rect.width + tx + tw)] }
                zrleTile(tile, width: tw, height: th, variant: variant, into: &data)
                variant += 1
                tx += 64
            }
            ty += 64
        }
        if zrleStream == nil { zrleStream = try ZlibDeflater() }
        let compressed = try zrleStream!.deflate(data)
        var w = ByteWriter()
        w.u32(UInt32(compressed.count))
        return w.bytes + compressed
    }

    private func zrleTile(_ tile: [UInt32], width: Int, height: Int, variant: Int, into out: inout [UInt8]) {
        var palette: [UInt32] = []
        for p in tile where !palette.contains(p) {
            palette.append(p)
            if palette.count > 127 { break }
        }
        if palette.count == 1 {
            out.append(1)
            appendCPixel(palette[0], to: &out)
        } else if palette.count <= 16, variant % 2 == 0 {
            // Packed palette.
            out.append(UInt8(palette.count))
            for p in palette { appendCPixel(p, to: &out) }
            let bits = palette.count == 2 ? 1 : (palette.count <= 4 ? 2 : 4)
            for row in 0..<height {
                var byte = 0, used = 0
                for col in 0..<width {
                    byte = byte << bits | palette.firstIndex(of: tile[row * width + col])!
                    used += bits
                    if used == 8 {
                        out.append(UInt8(byte))
                        byte = 0
                        used = 0
                    }
                }
                if used > 0 { out.append(UInt8(byte << (8 - used))) }
            }
        } else if palette.count <= 127, variant % 3 != 2 {
            // Palette RLE.
            out.append(UInt8(128 + palette.count))
            for p in palette { appendCPixel(p, to: &out) }
            forEachRun(tile) { p, length in
                let index = palette.firstIndex(of: p)!
                if length == 1 {
                    out.append(UInt8(index))
                } else {
                    out.append(UInt8(index | 0x80))
                    appendRunLength(length, to: &out)
                }
            }
        } else if variant % 2 == 0 {
            // Plain RLE.
            out.append(128)
            forEachRun(tile) { p, length in
                appendCPixel(p, to: &out)
                appendRunLength(length, to: &out)
            }
        } else {
            out.append(0)
            for p in tile { appendCPixel(p, to: &out) }
        }
    }

    // MARK: Tight

    func tight(_ pixels: [UInt32], rect: RFBRect) throws -> [UInt8] {
        var palette: [UInt32] = []
        for p in pixels where !palette.contains(p) {
            palette.append(p)
            if palette.count > 256 { break }
        }
        if palette.count == 1 {
            return [0x80] + tightPixel(palette[0])
        }
        var out = [UInt8]()
        let data: [UInt8]
        let streamID: Int
        if palette.count <= 256 {
            streamID = 1
            out.append(UInt8(0x40 | streamID << 4)) // explicit filter on stream 1
            out.append(1) // palette filter
            out.append(UInt8(palette.count - 1))
            for p in palette { out += tightPixel(p) }
            if palette.count == 2 {
                let rowBytes = (rect.width + 7) / 8
                var bits = [UInt8](repeating: 0, count: rowBytes * rect.height)
                for row in 0..<rect.height {
                    for col in 0..<rect.width where pixels[row * rect.width + col] == palette[1] {
                        bits[row * rowBytes + col / 8] |= 0x80 >> UInt8(col % 8)
                    }
                }
                data = bits
            } else {
                data = pixels.map { UInt8(palette.firstIndex(of: $0)!) }
            }
        } else {
            streamID = 0
            out.append(UInt8(streamID << 4)) // copy filter, stream 0
            data = pixels.flatMap(tightPixel)
        }
        if data.count < 12 {
            out += data
        } else {
            if tightStreams[streamID] == nil { tightStreams[streamID] = try ZlibDeflater() }
            let compressed = try tightStreams[streamID]!.deflate(data)
            out += compactLength(compressed.count) + compressed
        }
        return out
    }

    // MARK: Helpers

    private func tightPixel(_ p: UInt32) -> [UInt8] {
        [UInt8((p >> 16) & 0xFF), UInt8((p >> 8) & 0xFF), UInt8(p & 0xFF)]
    }

    private func compactLength(_ length: Int) -> [UInt8] {
        if length < 0x80 { return [UInt8(length)] }
        if length < 0x4000 { return [UInt8(length & 0x7F | 0x80), UInt8(length >> 7)] }
        return [UInt8(length & 0x7F | 0x80), UInt8((length >> 7) & 0x7F | 0x80), UInt8(length >> 14)]
    }

    private func appendPixel32(_ p: UInt32, to out: inout [UInt8]) {
        out += [UInt8(p & 0xFF), UInt8((p >> 8) & 0xFF), UInt8((p >> 16) & 0xFF), 0]
    }

    private func appendCPixel(_ p: UInt32, to out: inout [UInt8]) {
        out += [UInt8(p & 0xFF), UInt8((p >> 8) & 0xFF), UInt8((p >> 16) & 0xFF)]
    }

    private func appendRunLength(_ length: Int, to out: inout [UInt8]) {
        var remaining = length - 1
        while remaining >= 255 {
            out.append(255)
            remaining -= 255
        }
        out.append(UInt8(remaining))
    }

    private func forEachRun(_ pixels: [UInt32], _ body: (UInt32, Int) -> Void) {
        var i = 0
        while i < pixels.count {
            var j = i + 1
            while j < pixels.count, pixels[j] == pixels[i] { j += 1 }
            body(pixels[i], j - i)
            i = j
        }
    }

    private func mostCommon(_ pixels: [UInt32]) -> UInt32 {
        var counts: [UInt32: Int] = [:]
        for p in pixels { counts[p, default: 0] += 1 }
        return counts.max(by: { $0.value < $1.value })?.key ?? 0
    }
}
