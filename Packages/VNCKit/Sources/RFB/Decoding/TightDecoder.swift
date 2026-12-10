import CoreGraphics
import Foundation
import ImageIO

/// Pure helpers for the Tight encoding (encoding 7).
enum TightDecoder {
    enum Filter: UInt8 { case copy = 0, palette = 1, gradient = 2 }

    /// Size of the uncompressed data for a basic-compression rectangle.
    static func dataSize(width: Int, height: Int, filter: Filter, paletteSize: Int) -> Int {
        switch filter {
        case .copy, .gradient: return width * height * 3
        case .palette: return (paletteSize == 2 ? (width + 7) / 8 : width) * height
        }
    }

    /// Converts filtered data into BGRX pixels.
    static func pixels(from data: [UInt8], width: Int, height: Int, filter: Filter, palette: [UInt32]) throws -> [UInt32] {
        var out = [UInt32](repeating: 0, count: width * height)
        switch filter {
        case .copy:
            var c = ByteCursor(data)
            for i in 0..<out.count { out[i] = try c.tpixel() }
        case .palette:
            if palette.count == 2 {
                let rowBytes = (width + 7) / 8
                for row in 0..<height {
                    for col in 0..<width {
                        let byte = data[row * rowBytes + col / 8]
                        let bit = (byte >> (7 - UInt8(col % 8))) & 1
                        out[row * width + col] = palette[Int(bit)]
                    }
                }
            } else {
                for i in 0..<out.count {
                    let index = Int(data[i])
                    guard index < palette.count else { throw RFBError.protocolViolation("Tight palette index out of range") }
                    out[i] = palette[index]
                }
            }
        case .gradient:
            // Each component is predicted from left, above and above-left neighbours.
            var previousRow = [Int](repeating: 0, count: width * 3)
            var currentRow = [Int](repeating: 0, count: width * 3)
            for row in 0..<height {
                for col in 0..<width {
                    for component in 0..<3 {
                        let above = previousRow[col * 3 + component]
                        let left = col > 0 ? currentRow[(col - 1) * 3 + component] : 0
                        let aboveLeft = col > 0 ? previousRow[(col - 1) * 3 + component] : 0
                        let predicted = min(max(left + above - aboveLeft, 0), 255)
                        let error = Int(data[(row * width + col) * 3 + component])
                        currentRow[col * 3 + component] = (predicted + error) & 0xFF
                    }
                    out[row * width + col] = UInt32(currentRow[col * 3]) << 16
                        | UInt32(currentRow[col * 3 + 1]) << 8 | UInt32(currentRow[col * 3 + 2])
                }
                swap(&previousRow, &currentRow)
            }
        }
        return out
    }

    /// Decodes a JPEG into BGRX pixels of exactly `width` x `height`.
    static func jpegPixels(_ data: [UInt8], width: Int, height: Int) throws -> [UInt32] {
        guard let source = CGImageSourceCreateWithData(Data(data) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RFBError.protocolViolation("invalid Tight JPEG data")
        }
        var out = [UInt32](repeating: 0, count: width * height)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        let drawn: Bool = out.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue
            ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw RFBError.protocolViolation("could not decode Tight JPEG") }
        return out
    }
}
