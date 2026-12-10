import CoreGraphics
import Foundation
import Vision

/// A piece of text found on screen, used as a clickable reference for the model.
public struct ScreenElement: Sendable, Equatable, Identifiable {
    /// 1-based, valid only within one observation.
    public let id: Int
    public let text: String
    /// Bounds in framebuffer pixels (top-left origin).
    public let frame: CGRect
    public let confidence: Float

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// What the agent knows about the screen at one moment.
public struct ScreenObservation: @unchecked Sendable {
    public let snapshot: ScreenSnapshot
    public let elements: [ScreenElement]

    public func element(_ id: Int) -> ScreenElement? {
        elements.first { $0.id == id }
    }

    /// Converts a framebuffer point to the 0...1000 grid shown to the model.
    public func normalized(_ point: CGPoint) -> (x: Int, y: Int) {
        (Int((point.x / CGFloat(max(snapshot.width - 1, 1)) * 1000).rounded()),
         Int((point.y / CGFloat(max(snapshot.height - 1, 1)) * 1000).rounded()))
    }

    /// Converts a 0...1000 grid point to framebuffer pixels, or nil when out of range.
    public func pixelPoint(normalizedX x: Int, y: Int) -> CGPoint? {
        guard (0...1000).contains(x), (0...1000).contains(y) else { return nil }
        return CGPoint(x: (CGFloat(x) / 1000 * CGFloat(snapshot.width - 1)).rounded(),
                       y: (CGFloat(y) / 1000 * CGFloat(snapshot.height - 1)).rounded())
    }

    /// Element list in the compact form used in prompts.
    public func elementList(limit: Int = 80) -> String {
        guard !elements.isEmpty else { return "(no text detected)" }
        return elements.prefix(limit).map { element in
            let p = normalized(element.center)
            return "[\(element.id)] \"\(element.text)\" at (\(p.x), \(p.y))"
        }.joined(separator: "\n")
    }

    /// All recognised text in reading order (used to answer questions about the screen).
    public var fullText: String {
        elements.map(\.text).joined(separator: "\n")
    }
}

/// Recognises on-screen text with Vision and builds observations.
public struct ScreenObserver: Sendable {
    public var minimumConfidence: Float = 0.3
    public var recognitionLanguages: [String] = ["en-US", "ja-JP"]

    public init() {}

    public func observe(_ snapshot: ScreenSnapshot) async -> ScreenObservation {
        let elements = await Task.detached(priority: .userInitiated) { [self] in
            recognizeText(in: snapshot.image)
        }.value
        return ScreenObservation(snapshot: snapshot, elements: elements)
    }

    func recognizeText(in image: CGImage) -> [ScreenElement] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = recognitionLanguages
        let handler = VNImageRequestHandler(cgImage: image)
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let candidates: [(String, CGRect, Float)] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= minimumConfidence else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            // Vision uses a normalized, bottom-left origin.
            let box = observation.boundingBox
            let frame = CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
            return (text, frame, candidate.confidence)
        }
        return Self.readingOrder(candidates).enumerated().map { index, item in
            ScreenElement(id: index + 1, text: item.0, frame: item.1, confidence: item.2)
        }
    }

    /// Sorts top-to-bottom, then left-to-right for items on the same line.
    static func readingOrder(_ items: [(String, CGRect, Float)]) -> [(String, CGRect, Float)] {
        items.sorted { a, b in
            let lineTolerance = min(a.1.height, b.1.height) * 0.6
            if abs(a.1.midY - b.1.midY) > lineTolerance { return a.1.midY < b.1.midY }
            return a.1.minX < b.1.minX
        }
    }
}

extension CGImage {
    /// Returns a copy whose longest side is at most `maxDimension` pixels.
    public func downscaled(maxDimension: Int) -> CGImage {
        let longest = max(width, height)
        guard longest > maxDimension else { return self }
        let scale = Double(maxDimension) / Double(longest)
        let w = Int(Double(width) * scale), h = Int(Double(height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return self }
        ctx.interpolationQuality = .high
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? self
    }
}
