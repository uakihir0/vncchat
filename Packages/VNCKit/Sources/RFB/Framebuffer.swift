import CoreGraphics
import Foundation

/// An axis-aligned rectangle in framebuffer pixel coordinates.
public struct RFBRect: Sendable, Equatable, Hashable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isEmpty: Bool { width <= 0 || height <= 0 }
    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var area: Int { max(0, width) * max(0, height) }

    public func intersection(_ other: RFBRect) -> RFBRect {
        let nx = max(x, other.x), ny = max(y, other.y)
        let mx = min(maxX, other.maxX), my = min(maxY, other.maxY)
        return RFBRect(x: nx, y: ny, width: max(0, mx - nx), height: max(0, my - ny))
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// Client-side copy of the remote desktop, stored as 32-bit BGRX pixels.
///
/// Not thread-safe: owned and mutated by a single `RFBClient` actor.
public final class Framebuffer: @unchecked Sendable {
    public private(set) var width: Int
    public private(set) var height: Int
    private(set) var pixels: [UInt32]

    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.pixels = Array(repeating: 0, count: self.width * self.height)
    }

    public var bounds: RFBRect { RFBRect(x: 0, y: 0, width: width, height: height) }

    public func resize(width: Int, height: Int) {
        let newWidth = max(0, width), newHeight = max(0, height)
        var resized = [UInt32](repeating: 0, count: newWidth * newHeight)
        let copyW = min(newWidth, self.width), copyH = min(newHeight, self.height)
        for row in 0..<copyH {
            for col in 0..<copyW {
                resized[row * newWidth + col] = pixels[row * self.width + col]
            }
        }
        self.width = newWidth
        self.height = newHeight
        self.pixels = resized
    }

    public func pixel(x: Int, y: Int) -> UInt32 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return pixels[y * width + x]
    }

    /// Fills `rect` (clipped to the framebuffer) with a single pixel value.
    public func fill(_ rect: RFBRect, with pixel: UInt32) {
        let r = rect.intersection(bounds)
        guard !r.isEmpty else { return }
        pixels.withUnsafeMutableBufferPointer { buf in
            for row in r.y..<r.maxY {
                let start = row * width + r.x
                buf[start..<(start + r.width)].update(repeating: pixel)
            }
        }
    }

    /// Writes 32-bit little-endian pixels (`rect.width * rect.height` of them) into `rect`.
    public func write(_ rect: RFBRect, bgrx bytes: UnsafeRawBufferPointer) {
        precondition(bytes.count >= rect.area * 4)
        let clipped = rect.intersection(bounds)
        guard !clipped.isEmpty else { return }
        pixels.withUnsafeMutableBufferPointer { buf in
            for row in clipped.y..<clipped.maxY {
                let srcOffset = ((row - rect.y) * rect.width + (clipped.x - rect.x)) * 4
                let dst = UnsafeMutableRawPointer(buf.baseAddress! + row * width + clipped.x)
                dst.copyMemory(from: bytes.baseAddress! + srcOffset, byteCount: clipped.width * 4)
            }
        }
    }

    /// Writes an array of pixel values (row-major, `rect.width` per row) into `rect`.
    public func write(_ rect: RFBRect, pixels source: [UInt32]) {
        precondition(source.count >= rect.area)
        source.withUnsafeBytes { write(rect, bgrx: $0) }
    }

    /// Copies the region at `source` origin into `rect` (CopyRect encoding).
    public func copy(from sourceX: Int, _ sourceY: Int, to rect: RFBRect) {
        let src = RFBRect(x: sourceX, y: sourceY, width: rect.width, height: rect.height)
        guard bounds.intersection(src) == src, bounds.intersection(rect) == rect, !rect.isEmpty else { return }
        // Copy through a temporary buffer so overlapping regions behave correctly.
        var temp = [UInt32](repeating: 0, count: rect.area)
        for row in 0..<rect.height {
            let s = (sourceY + row) * width + sourceX
            for col in 0..<rect.width { temp[row * rect.width + col] = pixels[s + col] }
        }
        write(rect, pixels: temp)
    }

    /// Creates an immutable image snapshot of the current contents.
    public func makeImage() -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)
            .union(.byteOrder32Little)
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: info, provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

extension UInt32 {
    /// Builds a BGRX pixel value from 8-bit components.
    @inline(__always)
    public static func rgb(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> UInt32 {
        UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
    }
}
