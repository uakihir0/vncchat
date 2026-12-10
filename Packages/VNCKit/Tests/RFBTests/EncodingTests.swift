import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RFB
@testable import RFBDemoServer

@Suite(.timeLimit(.minutes(1))) struct EncodingRoundTripTests {
    static let encodings: [RFBEncoding] = [.zrle, .tight, .hextile, .zlib, .rre, .raw]

    @Test(arguments: encodings)
    func decodesServerUpdates(encoding: RFBEncoding) async throws {
        let harness = try await DemoHarness.connect(encodings: [encoding] + RFBClient.supportedPseudoEncodings)
        try await harness.waitUntilInSync()

        // Interact so incremental updates with partial rectangles are exercised too.
        let desktop = harness.session.desktop
        harness.client.click(x: Int(desktop.nameField.midX), y: Int(desktop.nameField.midY))
        harness.client.type("Zoë")
        harness.client.click(x: Int(desktop.checkbox.midX), y: Int(desktop.checkbox.midY))
        harness.client.click(x: Int(desktop.createButton.midX), y: Int(desktop.createButton.midY))
        await harness.client.flush()
        try await harness.waitForState { $0.accountCreated && $0.subscribed }

        #expect(await harness.session.usedEncodings == [encoding])
        await harness.disconnect()
    }
}

@Suite struct TightDecoderTests {
    @Test func reversesGradientFilter() throws {
        let width = 5, height = 4
        let pixels: [UInt32] = (0..<(width * height)).map { i in .rgb(UInt8(i * 9 % 256), UInt8(255 - i * 7), UInt8(i * i % 256)) }
        // Encode with the gradient predictor.
        func component(_ p: UInt32, _ c: Int) -> Int { Int((p >> UInt32(16 - c * 8)) & 0xFF) }
        var data = [UInt8]()
        for row in 0..<height {
            for col in 0..<width {
                for c in 0..<3 {
                    let above = row > 0 ? component(pixels[(row - 1) * width + col], c) : 0
                    let left = col > 0 ? component(pixels[row * width + col - 1], c) : 0
                    let aboveLeft = row > 0 && col > 0 ? component(pixels[(row - 1) * width + col - 1], c) : 0
                    let predicted = min(max(left + above - aboveLeft, 0), 255)
                    data.append(UInt8((component(pixels[row * width + col], c) - predicted) & 0xFF))
                }
            }
        }
        let decoded = try TightDecoder.pixels(from: data, width: width, height: height, filter: .gradient, palette: [])
        #expect(decoded == pixels)
    }

    @Test func decodesJPEG() throws {
        let width = 32, height = 16
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let pixels = try TightDecoder.jpegPixels(Array(data as Data), width: width, height: height)
        let center = pixels[8 * width + 16]
        #expect((center >> 16) & 0xFF > 240) // red
        #expect((center >> 8) & 0xFF < 16)
        #expect(center & 0xFF < 16)
    }

    @Test func rejectsGarbageJPEG() {
        #expect(throws: RFBError.self) { try TightDecoder.jpegPixels([1, 2, 3], width: 2, height: 2) }
    }
}

@Suite struct DecoderRobustnessTests {
    @Test func zrleNeverCrashesOnRandomData() {
        var rng = SystemRandomNumberGenerator()
        let framebuffer = Framebuffer(width: 100, height: 100)
        for _ in 0..<500 {
            let data = (0..<Int.random(in: 0...400, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            let rect = RFBRect(x: Int.random(in: 0..<50, using: &rng), y: 0, width: Int.random(in: 1...50, using: &rng), height: 70)
            _ = try? ZRLEDecoder.decode(data, rect: rect, into: framebuffer)
        }
    }

    @Test func tightPaletteRejectsOutOfRangeIndices() {
        #expect(throws: RFBError.self) {
            try TightDecoder.pixels(from: [0, 1, 5], width: 3, height: 1, filter: .palette, palette: [1, 2, 3])
        }
    }

    @Test func zlibStreamPersistsAcrossMessages() throws {
        let deflater = try ZlibDeflater()
        let inflater = try ZlibInflater()
        for i in 0..<5 {
            let message = Array(repeating: UInt8(i), count: 1000 + i)
            #expect(try inflater.inflate(deflater.deflate(message), limit: 10_000) == message)
        }
    }

    @Test func inflateEnforcesLimit() throws {
        let compressed = try ZlibDeflater().deflate(Array(repeating: 0, count: 10_000))
        #expect(throws: RFBError.self) { try ZlibInflater().inflate(compressed, limit: 100) }
    }
}
