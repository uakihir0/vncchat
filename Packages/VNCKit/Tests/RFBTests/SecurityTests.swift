import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer

@Suite struct BigUIntTests {
    // Reference values computed with Python's arbitrary precision integers.
    let a = BigUInt(hex: "6b8b8148f6b38a088ca65ed389b74d0fb132e706298fadc1a606cb0fb39a1de644815ef6d13b8faa1837f8a88b17fc695a07a0ca6e0822e8f36c031199972a846916419f828b9d2434e465e150bd9c66b3ad3c2d6d1a3d1fa7bc8960a923b8c1e9392456de3eb13b9046685257bdd640fb06671ad11c80317fa3b1799d")!
    let b = BigUInt(hex: "6142ea717be31111a2a73ed562b0f79c37459eef50bea63371ecd7b27cd813047229389571aa8766c307511b2b9437a28df6ec4ce4a2bbdc241330b01a9e71fde8a774bcf36d58b4737819096da1dac72ff5d2a386ecbe1")!

    @Test func dividesLikeReference() {
        let (q, r) = BigUInt.divide(a, by: b)
        #expect(q.description == "11b11312533c3b90548fedd781b7c390eb9bca48031f679137e7ab34fe9647a5844d063b276d")
        #expect(r.description == "36d3f11490209e8ac1b14d6bfb2bb34924f0d52d4f3db2437bd30de706a5acaf46c1614cc765ce75c24cfbf0592c355dcf0cedf3753b9231e7b21abd761e4a2028c07c124fdcac7501a226df6f41d3edf0e26ef789a63d0")
    }

    @Test func modularExponentiationMatchesReference() {
        let e = BigUInt(hex: "142c3fe860e7a113ec1b8ca1f91e1d4c1ff49b7889463e85759cde66bacfb3d00b1f9163ce9ff57f43b7a3a69a8dca03580d7b71d8f564135be6128e18c26797")!
        let m = BigUInt(hex: "daf305535ec42e0829a3b2e95d65a441d58842dea2bc372f7412b29347294739614ff3d719db3ad0ddd1dfb23b982ef8daf61a26146d3f31fc377a4c4a15544dc5e7ce8a3a578a8ea9488d990bbb259911ce5dd2b45ed1f03139d32c93cd59bf5c941cf0dc98d2c1e2acf72f9e574f7aa0ee89aed453dd324b0dbb418d5288f1")!
        #expect(a.power(e, modulus: m).description == "7c1eaadb9a4ae291d0787b9f89e8781931029158459a6ace3a173ff607ecc663c53d664a62f6ca3f4967d8413080c71f8b4186b0455d4bf8acb4a5d79946c8b5a4d5f4c9553852f4109bdece22aed9075ba9bef67cf7b35a04563f7d6023d2c532acee9daebc651c039f4191ed53d1ba738d09867564bd2c76dfe04e27ff7362")
    }

    @Test func divisionInvariantHoldsForRandomValues() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let u = BigUInt(limbs: (0..<Int.random(in: 1...12, using: &rng)).map { _ in UInt32.random(in: 0...UInt32.max, using: &rng) })
            var v = BigUInt(limbs: (0..<Int.random(in: 1...8, using: &rng)).map { _ in UInt32.random(in: 0...UInt32.max, using: &rng) })
            if v.isZero { v = BigUInt(1) }
            let (q, r) = BigUInt.divide(u, by: v)
            #expect(r < v)
            // q * v + r == u, checked via byte representation.
            let product = q * v
            var sum = product.limbs + [UInt32](repeating: 0, count: max(0, r.limbs.count - product.limbs.count) + 1)
            var carry: UInt64 = 0
            for i in 0..<sum.count {
                let s = UInt64(sum[i]) + UInt64(i < r.limbs.count ? r.limbs[i] : 0) + carry
                sum[i] = UInt32(truncatingIfNeeded: s)
                carry = s >> 32
            }
            #expect(BigUInt(limbs: sum) == u)
        }
    }

    @Test func roundTripsBytes() {
        let bytes: [UInt8] = [0, 0, 1, 2, 3, 4, 5]
        #expect(BigUInt(bigEndian: bytes).bigEndianBytes(count: 7) == bytes)
        #expect(BigUInt(bigEndian: bytes).bigEndianBytes(count: 3) == [3, 4, 5])
    }
}

@Suite(.timeLimit(.minutes(1))) struct AppleRemoteDesktopTests {
    @Test func bothSidesDeriveTheSameKey() throws {
        let prime = RFBServerSession.ardPrime
        let x = AppleRemoteDesktopAuthentication.randomBytes(32)
        let y = AppleRemoteDesktopAuthentication.randomBytes(32)
        let gx = try AppleRemoteDesktopAuthentication.keyPair(generator: [2], prime: prime, privateKey: x).publicKey
        let gy = try AppleRemoteDesktopAuthentication.keyPair(generator: [2], prime: prime, privateKey: y).publicKey
        #expect(try AppleRemoteDesktopAuthentication.sharedKey(peerPublicKey: gy, prime: prime, privateKey: x)
                == AppleRemoteDesktopAuthentication.sharedKey(peerPublicKey: gx, prime: prime, privateKey: y))
    }

    @Test func authenticatesAgainstDemoServer() async throws {
        let harness = try await DemoHarness.connect(
            security: .appleRemoteDesktop(username: "alice", password: "wonderland"),
            credentials: .init(username: "alice", password: "wonderland")
        )
        #expect(harness.info.securityType == .appleRemoteDesktop)
        try await harness.waitUntilInSync()
        await harness.disconnect()
    }

    @Test func rejectsWrongCredentials() async throws {
        await #expect(throws: RFBError.authenticationFailed("Authentication failed")) {
            _ = try await DemoHarness.connect(
                security: .appleRemoteDesktop(username: "alice", password: "wonderland"),
                credentials: .init(username: "alice", password: "nope")
            )
        }
    }

    @Test func truncatesCredentialsOnCharacterBoundaries() {
        var buffer = [UInt8](repeating: 0xAA, count: 64)
        AppleRemoteDesktopAuthentication.write(String(repeating: "あ", count: 30), into: &buffer, at: 0)
        // 21 characters * 3 bytes = 63 bytes, then NUL.
        #expect(String(decoding: buffer.prefix(63), as: UTF8.self) == String(repeating: "あ", count: 21))
        #expect(buffer[63] == 0)
    }

    @Test func requiresCredentialsForARDOnProtocol33() async throws {
        let (clientTransport, serverTransport) = MemoryTransport.pair()
        let session = RFBServerSession(
            transport: serverTransport, security: .appleRemoteDesktop(username: "a", password: "b"),
            protocolVersion: "RFB 003.003\n"
        )
        Task { try? await session.run() }
        let client = RFBClient(transport: clientTransport)
        await #expect(throws: RFBError.authenticationRequired) { try await client.connect() }
    }

    @Test func requiresUsernameForARDOnlyServers() {
        #expect(throws: RFBError.authenticationRequired) {
            try RFBClient.chooseSecurity(offered: [30], credentials: .init(password: "pw"))
        }
    }
}
