import Foundation
import Testing
@testable import RFB

@Suite struct PixelFormatTests {
    @Test func roundTripsThroughWireFormat() throws {
        let encoded = PixelFormat.bgrx32.encoded
        #expect(encoded.count == 16)
        #expect(try PixelFormat(decoding: encoded) == .bgrx32)
        #expect(PixelFormat.bgrx32.bytesPerCompressedPixel == 3)
    }

    @Test func rejectsShortInput() {
        #expect(throws: RFBError.self) { try PixelFormat(decoding: [1, 2, 3]) }
    }
}

@Suite struct VNCAuthenticationTests {
    @Test func matchesReferenceVector() throws {
        // Generated with: openssl enc -des-ecb -K <bit-reversed "secret12"> -nopad
        let response = try VNCAuthentication.response(challenge: Array(0..<16), password: "secret12")
        #expect(response.map { String(format: "%02x", $0) }.joined() == "adcd997f8e16fee575e973f93c2b62b4")
    }

    @Test func truncatesPasswordsToEightBytes() throws {
        let challenge = Array(UInt8(0)..<16)
        #expect(try VNCAuthentication.response(challenge: challenge, password: "secret12-and-more")
                == VNCAuthentication.response(challenge: challenge, password: "secret12"))
    }

    @Test func reversesBits() {
        #expect(VNCAuthentication.reverseBits(0b0000_0001) == 0b1000_0000)
        #expect(VNCAuthentication.reverseBits(0b1100_1010) == 0b0101_0011)
    }
}

@Suite struct SecuritySelectionTests {
    @Test func prefersVNCAuthWhenPasswordIsAvailable() throws {
        let type = try RFBClient.chooseSecurity(offered: [1, 2], credentials: .init(password: "x"))
        #expect(type == .vncAuthentication)
    }

    @Test func fallsBackToNoneWithoutPassword() throws {
        #expect(try RFBClient.chooseSecurity(offered: [2, 1], credentials: .init()) == SecurityType.none)
    }

    @Test func requiresPasswordWhenOnlyVNCAuthIsOffered() {
        #expect(throws: RFBError.authenticationRequired) {
            try RFBClient.chooseSecurity(offered: [2], credentials: .init())
        }
    }

    @Test func reportsUnsupportedTypes() {
        #expect(throws: RFBError.noSupportedSecurityType([19])) {
            try RFBClient.chooseSecurity(offered: [19], credentials: .init(password: "x"))
        }
    }
}

@Suite struct FramebufferTests {
    @Test func fillIsClippedToBounds() {
        let fb = Framebuffer(width: 4, height: 4)
        fb.fill(RFBRect(x: 2, y: 2, width: 10, height: 10), with: 7)
        #expect(fb.pixel(x: 3, y: 3) == 7)
        #expect(fb.pixel(x: 1, y: 1) == 0)
    }

    @Test func copyHandlesOverlap() {
        let fb = Framebuffer(width: 4, height: 1)
        fb.write(RFBRect(x: 0, y: 0, width: 4, height: 1), pixels: [1, 2, 3, 4])
        fb.copy(from: 0, 0, to: RFBRect(x: 1, y: 0, width: 3, height: 1))
        #expect((0..<4).map { fb.pixel(x: $0, y: 0) } == [1, 1, 2, 3])
    }

    @Test func resizePreservesOverlappingContent() {
        let fb = Framebuffer(width: 2, height: 2)
        fb.write(RFBRect(x: 0, y: 0, width: 2, height: 2), pixels: [1, 2, 3, 4])
        fb.resize(width: 3, height: 1)
        #expect((0..<3).map { fb.pixel(x: $0, y: 0) } == [1, 2, 0])
    }

    @Test func makesImageOfCorrectSize() throws {
        let fb = Framebuffer(width: 3, height: 2)
        let image = try #require(fb.makeImage())
        #expect(image.width == 3 && image.height == 2)
    }

    @Test func rectIntersection() {
        let a = RFBRect(x: 0, y: 0, width: 10, height: 10)
        #expect(a.intersection(RFBRect(x: 5, y: 5, width: 10, height: 10)) == RFBRect(x: 5, y: 5, width: 5, height: 5))
        #expect(a.intersection(RFBRect(x: 20, y: 20, width: 1, height: 1)).isEmpty)
    }
}

@Suite struct ClientMessageTests {
    @Test func encodesPointerEvent() {
        #expect(Array(ClientMessage.pointerEvent(x: 0x0102, y: 0x0304, buttons: [.left, .right]))
                == [5, 0b101, 1, 2, 3, 4])
    }

    @Test func encodesKeyEvent() {
        #expect(Array(ClientMessage.keyEvent(keysym: KeySym.returnKey, down: true)) == [4, 1, 0, 0, 0, 0, 0xFF, 0x0D])
    }

    @Test func encodesNegativeEncodings() {
        let data = Array(ClientMessage.setEncodings([.raw, .cursor]))
        #expect(data == [2, 0, 0, 2, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x11])
    }

    @Test func clipboardFallsBackForNonLatin1() {
        let data = Array(ClientMessage.clientCutText("aé日"))
        #expect(data.suffix(3) == [0x61, 0xE9, UInt8(ascii: "?")])
    }
}

@Suite struct KeySymTests {
    @Test func mapsCharacters() {
        #expect(KeySym.character("a") == 0x61)
        #expect(KeySym.character("\n") == KeySym.returnKey)
        #expect(KeySym.character("é") == 0xE9)
        #expect(KeySym.character("あ") == 0x0100_3042)
    }

    @Test func parsesKeyNames() {
        #expect(NamedKey(name: "Enter") == .returnKey)
        #expect(NamedKey(name: "PageDown") == .pageDown)
        #expect(NamedKey(name: "F5") == .f5)
        #expect(KeyModifier(name: "Cmd") == .command)
        #expect(NamedKey(name: "nonsense") == nil)
    }
}
