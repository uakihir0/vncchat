import Foundation
import RFB

/// Security offered by the demo server.
public enum DemoSecurity: Sendable, Equatable {
    case none
    case vncPassword(String)
    case appleRemoteDesktop(username: String, password: String)
}

/// Serves a `DemoDesktop` to a single RFB client over any `RFBTransport`.
///
/// Implements protocol versions 3.3, 3.7 and 3.8 with None, VNC or Apple Remote Desktop
/// authentication, and encodes updates with the client's preferred supported encoding
/// (Tight, ZRLE, Hextile, Zlib, RRE or Raw). Pixels are always sent in the client's
/// preferred `PixelFormat.bgrx32` layout.
public actor RFBServerSession {
    /// The served desktop. Its layout is constant; read mutable state through `desktopState()`.
    public nonisolated let desktop: DemoDesktop
    private let transport: any RFBTransport
    private let security: DemoSecurity
    private let encoder = RectangleEncoder()
    /// Encodings used for updates, recorded for tests.
    public private(set) var usedEncodings: Set<RFBEncoding> = []
    private let desktopName: String
    private var buffer: [UInt8] = []
    private var cursor = 0
    private var pendingIncrementalRequest = false
    public private(set) var clientEncodings: [RFBEncoding] = []
    public private(set) var clientPixelFormat: PixelFormat?
    public private(set) var receivedClipboard: String?
    /// Highest protocol version offered to the client.
    private let offeredVersion: String

    public init(
        transport: any RFBTransport,
        desktop: DemoDesktop = DemoDesktop(),
        password: String? = nil,
        security: DemoSecurity? = nil,
        desktopName: String = "VNCChat Demo",
        protocolVersion: String = "RFB 003.008\n"
    ) {
        self.transport = transport
        self.desktop = desktop
        self.security = security ?? password.map(DemoSecurity.vncPassword) ?? .none
        self.desktopName = desktopName
        self.offeredVersion = protocolVersion
    }

    /// Runs the session until the client disconnects.
    public func run() async throws {
        defer { transport.close() }
        try await handshake()
        while true {
            let type = try await readU8()
            switch type {
            case 0:
                try await skip(3)
                clientPixelFormat = try PixelFormat(decoding: try await readBytes(16))
            case 2:
                try await skip(1)
                let count = Int(try await readU16())
                var encodings: [RFBEncoding] = []
                for _ in 0..<count { encodings.append(RFBEncoding(rawValue: Int32(bitPattern: try await readU32()))) }
                clientEncodings = encodings
            case 3:
                let incremental = try await readU8() != 0
                try await skip(8)
                if incremental {
                    pendingIncrementalRequest = true
                    try await flushIfPossible()
                } else {
                    _ = desktop.takeDirtyRect()
                    try await sendUpdate([desktop.bounds])
                }
            case 4:
                let down = try await readU8() != 0
                try await skip(2)
                desktop.handleKey(keysym: try await readU32(), down: down)
                try await flushIfPossible()
            case 5:
                let mask = PointerButtons(rawValue: try await readU8())
                let x = Int(try await readU16()), y = Int(try await readU16())
                desktop.handlePointer(x: x, y: y, buttons: mask)
                try await flushIfPossible()
            case 6:
                try await skip(3)
                let length = Int(try await readU32())
                guard length <= 16 << 20 else { throw RFBError.protocolViolation("clipboard too large") }
                let text = String(bytes: try await readBytes(length), encoding: .isoLatin1) ?? ""
                receivedClipboard = text
                desktop.setClipboard(text)
            default:
                throw RFBError.unexpectedMessage(type)
            }
        }
    }

    /// Sends server clipboard text to the client.
    public func sendClipboard(_ text: String) async throws {
        // ServerCutText carries ISO 8859-1.
        let bytes = text.unicodeScalars.map { $0.value <= 0xFF ? UInt8($0.value) : UInt8(ascii: "?") }
        var w = ByteWriter()
        w.u8(3)
        w.zeros(3)
        w.u32(UInt32(bytes.count))
        w.append(bytes)
        try await transport.send(w.data)
    }

    /// A consistent snapshot of the desktop's mutable state.
    public func desktopState() -> DemoDesktop.State {
        desktop.state
    }

    /// A copy of the desktop pixels, read on the session's executor.
    public func desktopPixels() -> [UInt32] {
        desktop.pixels
    }

    public func sendBell() async throws {
        try await transport.send(Data([2]))
    }

    private func flushIfPossible() async throws {
        guard pendingIncrementalRequest, let rect = desktop.takeDirtyRect() else { return }
        pendingIncrementalRequest = false
        try await sendUpdate([rect])
    }

    private func sendUpdate(_ rects: [RFBRect]) async throws {
        let encoding = RectangleEncoder.choose(from: clientEncodings)
        usedEncodings.insert(encoding)
        // Split into bands so large updates use several rectangles (exercises multi-rect updates).
        let bands = rects.flatMap { rect -> [RFBRect] in
            stride(from: rect.y, to: rect.maxY, by: 256).map {
                RFBRect(x: rect.x, y: $0, width: rect.width, height: min(256, rect.maxY - $0))
            }
        }
        var w = ByteWriter(capacity: 4 + bands.reduce(0) { $0 + 12 + $1.area * 4 })
        w.u8(0)
        w.zeros(1)
        w.u16(UInt16(bands.count))
        for rect in bands {
            w.u16(UInt16(rect.x))
            w.u16(UInt16(rect.y))
            w.u16(UInt16(rect.width))
            w.u16(UInt16(rect.height))
            w.s32(encoding.rawValue)
            w.append(try encoder.encode(pixels(in: rect), rect: rect, encoding: encoding))
        }
        try await transport.send(w.data)
    }

    private func pixels(in rect: RFBRect) -> [UInt32] {
        var out = [UInt32]()
        out.reserveCapacity(rect.area)
        let source = desktop.pixels
        for row in rect.y..<rect.maxY {
            let start = row * desktop.width + rect.x
            out += source[start..<(start + rect.width)]
        }
        return out
    }

    // MARK: - Handshake

    private func handshake() async throws {
        try await transport.send(Data(offeredVersion.utf8))
        let reply = String(bytes: try await readBytes(12), encoding: .ascii) ?? ""
        guard reply.hasPrefix("RFB 003."), let minor = Int(reply.dropFirst(8).prefix(3)) else {
            throw RFBError.unsupportedProtocolVersion(reply)
        }
        let securityType: UInt8
        switch security {
        case .none: securityType = SecurityType.none.rawValue
        case .vncPassword: securityType = SecurityType.vncAuthentication.rawValue
        case .appleRemoteDesktop: securityType = SecurityType.appleRemoteDesktop.rawValue
        }
        if minor < 7 {
            var w = ByteWriter()
            w.u32(UInt32(securityType))
            try await transport.send(w.data)
        } else {
            try await transport.send(Data([1, securityType]))
            let chosen = try await readU8()
            guard chosen == securityType else {
                try await sendFailure("Unsupported security type", minor: minor)
                throw RFBError.noSupportedSecurityType([chosen])
            }
        }

        switch security {
        case .appleRemoteDesktop(let username, let password):
            guard try await verifyAppleRemoteDesktop(username: username, password: password) else {
                try await sendFailure("Authentication failed", minor: minor)
                throw RFBError.authenticationFailed("client sent wrong credentials")
            }
            try await transport.send(Data([0, 0, 0, 0]))
        case .vncPassword(let password):
            let challenge = (0..<16).map { _ in UInt8.random(in: 0...255) }
            try await transport.send(Data(challenge))
            let response = try await readBytes(16)
            let expected = try VNCAuthentication.response(challenge: challenge, password: password)
            guard response == expected else {
                try await sendFailure("Authentication failed", minor: minor)
                throw RFBError.authenticationFailed("client sent a wrong password")
            }
            try await transport.send(Data([0, 0, 0, 0]))
        case .none:
            if minor >= 8 { try await transport.send(Data([0, 0, 0, 0])) }
        }

        _ = try await readU8() // ClientInit shared flag

        var w = ByteWriter()
        w.u16(UInt16(desktop.width))
        w.u16(UInt16(desktop.height))
        w.append(PixelFormat.bgrx32.encoded)
        let name = Array(desktopName.utf8)
        w.u32(UInt32(name.count))
        w.append(name)
        try await transport.send(w.data)
    }

    /// RFC 2409 Oakley group 2 (1024-bit MODP), as used by macOS Screen Sharing.
    static let ardPrime: [UInt8] = {
        let hex = "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD"
            + "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"
            + "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE65381FFFFFFFFFFFFFFFF"
        return stride(from: 0, to: hex.count, by: 2).map {
            let start = hex.index(hex.startIndex, offsetBy: $0)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }()

    private func verifyAppleRemoteDesktop(username: String, password: String) async throws -> Bool {
        let keyLength = Self.ardPrime.count
        // Reuse the client-side DH math: a "response" to our own parameters yields a key pair.
        let serverSecret = (0..<keyLength).map { _ in UInt8.random(in: 0...255) }
        let keyPair = try AppleRemoteDesktopAuthentication.keyPair(generator: [0, 2], prime: Self.ardPrime, privateKey: serverSecret)
        var w = ByteWriter()
        w.append([0, 2])
        w.u16(UInt16(keyLength))
        w.append(Self.ardPrime)
        w.append(keyPair.publicKey)
        try await transport.send(w.data)

        let encrypted = try await readBytes(128)
        let clientPublicKey = try await readBytes(keyLength)
        let key = try AppleRemoteDesktopAuthentication.sharedKey(
            peerPublicKey: clientPublicKey, prime: Self.ardPrime, privateKey: serverSecret
        )
        let plain = try AppleRemoteDesktopAuthentication.decrypt(encrypted, key: key)
        func field(_ offset: Int) -> String {
            let bytes = plain[offset..<(offset + 64)].prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return field(0) == username && field(64) == password
    }

    private func sendFailure(_ reason: String, minor: Int) async throws {
        var w = ByteWriter()
        w.u32(1)
        if minor >= 8 {
            let bytes = Array(reason.utf8)
            w.u32(UInt32(bytes.count))
            w.append(bytes)
        }
        try await transport.send(w.data)
    }

    // MARK: - Reading

    private func fill(_ count: Int) async throws {
        while buffer.count - cursor < count {
            if cursor == buffer.count {
                buffer.removeAll(keepingCapacity: true)
                cursor = 0
            } else if cursor > 1 << 16 {
                buffer.removeFirst(cursor)
                cursor = 0
            }
            buffer.append(contentsOf: try await transport.receive())
        }
    }

    private func readU8() async throws -> UInt8 {
        try await fill(1)
        defer { cursor += 1 }
        return buffer[cursor]
    }

    private func readU16() async throws -> UInt16 {
        try await fill(2)
        defer { cursor += 2 }
        return UInt16(buffer[cursor]) << 8 | UInt16(buffer[cursor + 1])
    }

    private func readU32() async throws -> UInt32 {
        try await fill(4)
        defer { cursor += 4 }
        return UInt32(buffer[cursor]) << 24 | UInt32(buffer[cursor + 1]) << 16
            | UInt32(buffer[cursor + 2]) << 8 | UInt32(buffer[cursor + 3])
    }

    private func readBytes(_ count: Int) async throws -> [UInt8] {
        try await fill(count)
        defer { cursor += count }
        return Array(buffer[cursor..<(cursor + count)])
    }

    private func skip(_ count: Int) async throws {
        try await fill(count)
        cursor += count
    }
}
