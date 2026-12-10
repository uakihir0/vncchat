import CoreGraphics
import Foundation

/// An RFB (VNC) client session.
///
/// Usage:
/// ```swift
/// let client = RFBClient(transport: NetworkTransport(host: "mac.local", port: 5900),
///                        configuration: .init(credentials: .init(password: "secret")))
/// let info = try await client.connect()
/// for await event in client.events { ... }
/// ```
public actor RFBClient {
    public struct Configuration: Sendable {
        public var credentials: RFBCredentials
        /// Share the desktop with other connected clients.
        public var shared: Bool
        /// Encodings in order of preference (pseudo-encodings included).
        public var encodings: [RFBEncoding]
        public var handshakeTimeout: Duration

        public init(
            credentials: RFBCredentials = .init(),
            shared: Bool = true,
            encodings: [RFBEncoding] = RFBClient.defaultEncodings,
            handshakeTimeout: Duration = .seconds(20)
        ) {
            self.credentials = credentials
            self.shared = shared
            self.encodings = encodings
            self.handshakeTimeout = handshakeTimeout
        }
    }

    /// Encodings implemented by the decoder, in default preference order.
    public static let supportedEncodings: [RFBEncoding] = [.copyRect, .tight, .zrle, .hextile, .zlib, .rre, .raw]

    /// Pseudo-encodings implemented by the client.
    public static let supportedPseudoEncodings: [RFBEncoding] = [
        .desktopSize, .extendedDesktopSize, .lastRect, .cursor,
    ]

    /// Lossless by default: pixel-exact text matters for reading and for on-device OCR.
    public static let defaultEncodings: [RFBEncoding] = encodings(for: .lossless)

    /// Encoding lists tuned for different network conditions.
    public static func encodings(for quality: StreamQuality) -> [RFBEncoding] {
        switch quality {
        case .lossless:
            return supportedEncodings.filter { $0 != .tight } + supportedPseudoEncodings + [.compressionLevel(6)]
        case .balanced:
            return supportedEncodings + supportedPseudoEncodings + [.jpegQuality(8), .compressionLevel(6)]
        case .lowBandwidth:
            return supportedEncodings + supportedPseudoEncodings + [.jpegQuality(3), .compressionLevel(9)]
        }
    }

    enum State { case idle, connecting, running, closed }

    /// Session events (resize, cursor, clipboard, bell, disconnect). Never dropped.
    public nonisolated let events: AsyncStream<RFBEvent>
    private nonisolated let eventContinuation: AsyncStream<RFBEvent>.Continuation
    /// Framebuffer snapshots. Only the newest frame is buffered, so a slow consumer skips frames.
    public nonisolated let frames: AsyncStream<FrameSnapshot>
    private nonisolated let frameContinuation: AsyncStream<FrameSnapshot>.Continuation
    private nonisolated let inputContinuation: AsyncStream<RFBInputEvent>.Continuation
    private let inputStream: AsyncStream<RFBInputEvent>

    let transport: any RFBTransport
    let configuration: Configuration

    // Receive buffer.
    var buffer: [UInt8] = []
    var cursor = 0

    var framebuffer = Framebuffer(width: 0, height: 0)
    private var dirtyRects: [RFBRect] = []
    private var frameSequence = 0
    private var state = State.idle
    private var readTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    var negotiatedMinorVersion = 8

    // Persistent decompression streams.
    var zrleInflater: ZlibInflater?
    var zlibInflater: ZlibInflater?
    var tightInflaters: [ZlibInflater?] = [nil, nil, nil, nil]

    public private(set) var serverInfo: ServerInfo?
    /// Incremented whenever the remote desktop size changes.
    public private(set) var displayRevision = 0

    /// Sequence number of the latest decoded frame.
    public var latestFrameSequence: Int { frameSequence }

    /// The last complete frame with its sequence number and display revision, read atomically.
    /// Unlike `currentImage()`, this never includes a half-decoded update.
    public func latestFrame() -> (image: CGImage, sequence: Int, displayRevision: Int)? {
        lastFrameImage.map { ($0, frameSequence, displayRevision) }
    }

    private var lastFrameImage: CGImage?

    public init(transport: any RFBTransport, configuration: Configuration = .init()) {
        self.transport = transport
        self.configuration = configuration
        (events, eventContinuation) = AsyncStream.makeStream(of: RFBEvent.self)
        (frames, frameContinuation) = AsyncStream.makeStream(of: FrameSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        (inputStream, inputContinuation) = AsyncStream.makeStream(of: RFBInputEvent.self)
    }

    // MARK: - Lifecycle

    /// Opens the transport, performs the handshake and starts processing server messages.
    @discardableResult
    public func connect() async throws -> ServerInfo {
        guard state == .idle else { throw RFBError.protocolViolation("connect() called twice") }
        state = .connecting
        do {
            try await transport.open()
            let transport = self.transport
            let info = try await withTimeout(configuration.handshakeTimeout, onTimeout: { transport.close() }) {
                try await self.handshake()
            }
            serverInfo = info
            try await sendInitialMessages()
            state = .running
            startInputPipeline()
            readTask = Task { await self.readLoop() }
            return info
        } catch {
            finish(with: nil, emit: false)
            throw (error as? RFBError) ?? RFBError.connectionFailed(error.localizedDescription)
        }
    }

    /// Closes the session. A `.disconnected(nil)` event is emitted.
    public func disconnect() {
        finish(with: nil)
    }

    /// Latest framebuffer contents.
    public func currentImage() -> CGImage? {
        framebuffer.makeImage()
    }

    public var framebufferSize: CGSize {
        CGSize(width: framebuffer.width, height: framebuffer.height)
    }

    private func finish(with error: RFBError?, emit: Bool = true) {
        guard state != .closed else { return }
        state = .closed
        transport.close()
        inputContinuation.finish()
        readTask?.cancel()
        if emit { eventContinuation.yield(.disconnected(error)) }
        eventContinuation.finish()
        frameContinuation.finish()
    }

    // MARK: - Input

    /// Queues an input event. Events are delivered to the server in order.
    public nonisolated func send(_ event: RFBInputEvent) {
        inputContinuation.yield(event)
    }

    /// Waits until all previously queued input events have been written.
    public func flush() async {
        guard state != .closed else { return }
        await withCheckedContinuation { continuation in
            if case .terminated = inputContinuation.yield(.flush(continuation)) {
                continuation.resume()
            }
        }
    }

    private func startInputPipeline() {
        let stream = inputStream
        let transport = self.transport
        inputTask = Task.detached { [weak self] in
            for await event in stream {
                switch event {
                case .flush(let continuation):
                    continuation.resume()
                case .refresh:
                    await self?.requestUpdate(incremental: false)
                case .pointer(let x, let y, let buttons):
                    try? await transport.send(ClientMessage.pointerEvent(x: x, y: y, buttons: buttons))
                case .key(let keysym, let down):
                    try? await transport.send(ClientMessage.keyEvent(keysym: keysym, down: down))
                case .clipboard(let text):
                    try? await transport.send(ClientMessage.clientCutText(text))
                }
            }
        }
    }

    private func requestUpdate(incremental: Bool) async {
        try? await transport.send(ClientMessage.framebufferUpdateRequest(incremental: incremental, rect: framebuffer.bounds))
    }

    // MARK: - Handshake

    private func handshake() async throws -> ServerInfo {
        let versionBytes = try await readBytes(12)
        guard let version = String(bytes: versionBytes, encoding: .ascii), version.hasPrefix("RFB "),
              let major = Int(version.dropFirst(4).prefix(3)),
              let minor = Int(version.dropFirst(8).prefix(3)) else {
            throw RFBError.unsupportedProtocolVersion(String(decoding: versionBytes, as: UTF8.self))
        }
        guard major >= 3 else { throw RFBError.unsupportedProtocolVersion(version) }
        let chosenMinor: Int
        if major > 3 || minor >= 8 {
            chosenMinor = 8 // Includes Apple's "003.889".
        } else if minor == 7 {
            chosenMinor = 7
        } else {
            chosenMinor = 3
        }
        negotiatedMinorVersion = chosenMinor
        try await transport.send(Data(String(format: "RFB 003.%03d\n", chosenMinor).utf8))

        let securityType = try await negotiateSecurity()
        try await authenticate(using: securityType)

        try await transport.send(Data([configuration.shared ? 1 : 0]))

        let width = Int(try await readU16())
        let height = Int(try await readU16())
        let pixelFormat = try PixelFormat(decoding: try await readBytes(16))
        let nameLength = Int(try await readU32())
        guard nameLength <= 1 << 16 else { throw RFBError.protocolViolation("desktop name too long") }
        let nameBytes = try await readBytes(nameLength)
        let name = String(bytes: nameBytes, encoding: .utf8) ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? ""

        guard Self.isAcceptableSize(width: width, height: height) else {
            throw RFBError.protocolViolation("unsupported desktop size \(width)x\(height)")
        }
        framebuffer = Framebuffer(width: width, height: height)
        return ServerInfo(
            name: name, width: width, height: height, pixelFormat: pixelFormat,
            protocolVersion: "3.\(chosenMinor)", securityType: securityType
        )
    }

    private func negotiateSecurity() async throws -> SecurityType {
        if negotiatedMinorVersion == 3 {
            let type = try await readU32()
            if type == 0 { throw RFBError.serverRejected(try await readReason()) }
            guard type <= UInt8.max, let security = SecurityType(rawValue: UInt8(type)) else {
                throw RFBError.noSupportedSecurityType([UInt8(truncatingIfNeeded: type)])
            }
            if security == .vncAuthentication, configuration.credentials.password.isEmpty {
                throw RFBError.authenticationRequired
            }
            if security == .appleRemoteDesktop,
               configuration.credentials.username.isEmpty || configuration.credentials.password.isEmpty {
                throw RFBError.authenticationRequired
            }
            return security
        }
        let count = Int(try await readU8())
        if count == 0 { throw RFBError.serverRejected(try await readReason()) }
        let offered = try await readBytes(count)
        let chosen = try Self.chooseSecurity(offered: offered, credentials: configuration.credentials)
        try await transport.send(Data([chosen.rawValue]))
        return chosen
    }

    /// Picks the best security type the client can satisfy with the given credentials.
    static func chooseSecurity(offered: [UInt8], credentials: RFBCredentials) throws -> SecurityType {
        let types = Set(offered.compactMap(SecurityType.init(rawValue:)))
        let hasPassword = !credentials.password.isEmpty
        let hasUsername = !credentials.username.isEmpty
        let supported = RFBClient.supportedSecurityTypes
        if hasPassword, hasUsername, types.contains(.appleRemoteDesktop), supported.contains(.appleRemoteDesktop) {
            return .appleRemoteDesktop
        }
        if hasPassword, types.contains(.vncAuthentication) { return .vncAuthentication }
        if types.contains(.none) { return .none }
        if types.contains(.vncAuthentication)
            || (types.contains(.appleRemoteDesktop) && supported.contains(.appleRemoteDesktop)) {
            throw RFBError.authenticationRequired
        }
        throw RFBError.noSupportedSecurityType(offered)
    }

    static let supportedSecurityTypes: Set<SecurityType> = [.none, .vncAuthentication, .appleRemoteDesktop]

    private func authenticate(using type: SecurityType) async throws {
        switch type {
        case .none:
            if negotiatedMinorVersion >= 8 { try await readSecurityResult() }
        case .vncAuthentication:
            let challenge = try await readBytes(16)
            let response = try VNCAuthentication.response(challenge: challenge, password: configuration.credentials.password)
            try await transport.send(Data(response))
            try await readSecurityResult()
        case .appleRemoteDesktop:
            let generator = try await readBytes(2)
            let keyLength = Int(try await readU16())
            guard keyLength > 0, keyLength <= AppleRemoteDesktopAuthentication.maximumKeyLength else {
                throw RFBError.protocolViolation("invalid ARD key length")
            }
            let prime = try await readBytes(keyLength)
            let serverKey = try await readBytes(keyLength)
            let response = try AppleRemoteDesktopAuthentication.response(
                to: .init(generator: generator, prime: prime, serverPublicKey: serverKey),
                username: configuration.credentials.username,
                password: configuration.credentials.password
            )
            try await transport.send(Data(response.encryptedCredentials + response.clientPublicKey))
            try await readSecurityResult()
        case .invalid:
            throw RFBError.noSupportedSecurityType([type.rawValue])
        }
    }

    private func readSecurityResult() async throws {
        let result = try await readU32()
        guard result != 0 else { return }
        var reason = result == 2 ? "Too many attempts" : ""
        if negotiatedMinorVersion >= 8, let message = try? await readReason(), !message.isEmpty {
            reason = message
        }
        throw RFBError.authenticationFailed(reason)
    }

    private func readReason() async throws -> String {
        let length = Int(try await readU32())
        guard length <= 1 << 16 else { throw RFBError.protocolViolation("reason too long") }
        let bytes = try await readBytes(length)
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    private func sendInitialMessages() async throws {
        try await transport.send(ClientMessage.setPixelFormat(.bgrx32))
        try await transport.send(ClientMessage.setEncodings(configuration.encodings))
        try await transport.send(ClientMessage.framebufferUpdateRequest(incremental: false, rect: framebuffer.bounds))
    }

    // MARK: - Server messages

    private func readLoop() async {
        do {
            while state == .running {
                let type = try await readU8()
                switch type {
                case 0: try await handleFramebufferUpdate()
                case 1: try await handleColourMapEntries()
                case 2: eventContinuation.yield(.bell)
                case 3: try await handleServerCutText()
                default: throw RFBError.unexpectedMessage(type)
                }
            }
        } catch {
            guard state == .running else { return }
            finish(with: (error as? RFBError) ?? RFBError.protocolViolation(error.localizedDescription))
        }
    }

    private func handleFramebufferUpdate() async throws {
        try await skip(1)
        let count = Int(try await readU16())
        var index = 0
        rects: while index < count {
            index += 1
            let rect = RFBRect(
                x: Int(try await readU16()), y: Int(try await readU16()),
                width: Int(try await readU16()), height: Int(try await readU16())
            )
            let encoding = RFBEncoding(rawValue: try await readS32())
            switch encoding {
            case .lastRect:
                break rects
            case .desktopSize:
                try resizeFramebuffer(width: rect.width, height: rect.height)
            case .extendedDesktopSize:
                let screens = Int(try await readU8())
                try await skip(3 + screens * 16)
                // y carries the status code; only successful changes resize.
                if rect.y == 0 { try resizeFramebuffer(width: rect.width, height: rect.height) }
            case .cursor:
                try await decodeCursor(rect)
            default:
                guard framebuffer.bounds.intersection(rect) == rect else {
                    throw RFBError.protocolViolation("rectangle \(rect) outside framebuffer")
                }
                try await decode(rect, encoding: encoding)
                if !rect.isEmpty { dirtyRects.append(rect) }
            }
        }
        emitFrame()
        await requestUpdate(incremental: true)
    }

    private func decode(_ rect: RFBRect, encoding: RFBEncoding) async throws {
        switch encoding {
        case .raw:
            try await decodeRawPixels(rect)
        case .zrle:
            try await decodeZRLE(rect)
        case .tight:
            try await decodeTight(rect)
        case .hextile:
            try await decodeHextile(rect)
        case .zlib:
            try await decodeZlib(rect)
        case .rre:
            try await decodeRRE(rect)
        case .copyRect:
            let sourceX = Int(try await readU16())
            let sourceY = Int(try await readU16())
            framebuffer.copy(from: sourceX, sourceY, to: rect)
        default:
            throw RFBError.unsupportedEncoding(encoding.rawValue)
        }
    }

    /// Largest framebuffer the client accepts (protects against hostile servers).
    static let maximumDimension = 16_384
    static let maximumPixelCount = 64 * 1024 * 1024
    static let maximumCursorDimension = 512

    static func isAcceptableSize(width: Int, height: Int) -> Bool {
        width <= maximumDimension && height <= maximumDimension && width * height <= maximumPixelCount
    }

    private func decodeCursor(_ rect: RFBRect) async throws {
        guard rect.width <= Self.maximumCursorDimension, rect.height <= Self.maximumCursorDimension else {
            throw RFBError.protocolViolation("cursor too large (\(rect.width)x\(rect.height))")
        }
        let pixelBytes = try await readBytes(rect.area * 4)
        let maskBytes = try await readBytes(((rect.width + 7) / 8) * rect.height)
        eventContinuation.yield(.cursor(Self.makeCursor(rect: rect, pixels: pixelBytes, mask: maskBytes)))
    }

    static func makeCursor(rect: RFBRect, pixels: [UInt8], mask: [UInt8]) -> RemoteCursor {
        guard !rect.isEmpty else { return RemoteCursor(image: nil, hotspotX: 0, hotspotY: 0) }
        var rgba = [UInt8](repeating: 0, count: rect.area * 4)
        let maskStride = (rect.width + 7) / 8
        for row in 0..<rect.height {
            for col in 0..<rect.width {
                let i = row * rect.width + col
                let visible = mask[row * maskStride + col / 8] & (0x80 >> UInt8(col % 8)) != 0
                guard visible else { continue }
                // Source is B, G, R, X; output is premultiplied R, G, B, A.
                rgba[i * 4 + 0] = pixels[i * 4 + 2]
                rgba[i * 4 + 1] = pixels[i * 4 + 1]
                rgba[i * 4 + 2] = pixels[i * 4 + 0]
                rgba[i * 4 + 3] = 255
            }
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let image = CGImage(
            width: rect.width, height: rect.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: rect.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
        // For the Cursor pseudo-encoding the rectangle origin is the hotspot.
        return RemoteCursor(image: image, hotspotX: rect.x, hotspotY: rect.y)
    }

    private func resizeFramebuffer(width: Int, height: Int) throws {
        guard width > 0, height > 0, width != framebuffer.width || height != framebuffer.height else { return }
        guard Self.isAcceptableSize(width: width, height: height) else {
            throw RFBError.protocolViolation("unsupported desktop size \(width)x\(height)")
        }
        framebuffer.resize(width: width, height: height)
        displayRevision += 1
        serverInfo?.width = width
        serverInfo?.height = height
        dirtyRects = [framebuffer.bounds]
        eventContinuation.yield(.desktopResized(width: width, height: height))
    }

    private func emitFrame() {
        guard !dirtyRects.isEmpty || frameSequence == 0, let image = framebuffer.makeImage() else { return }
        frameSequence += 1
        lastFrameImage = image
        frameContinuation.yield(FrameSnapshot(image: image, dirtyRects: dirtyRects, sequence: frameSequence))
        dirtyRects.removeAll(keepingCapacity: true)
    }

    private func handleColourMapEntries() async throws {
        try await skip(1)
        _ = try await readU16()
        let count = Int(try await readU16())
        try await skip(count * 6)
    }

    static let maximumClipboardLength: UInt32 = 16 << 20

    private func handleServerCutText() async throws {
        try await skip(3)
        let length = Int32(bitPattern: try await readU32())
        if length < 0 {
            // Extended clipboard pseudo-message; not negotiated, so just discard it.
            guard length.magnitude <= Self.maximumClipboardLength else {
                throw RFBError.protocolViolation("clipboard too large")
            }
            try await discard(Int(length.magnitude))
            return
        }
        guard length <= Self.maximumClipboardLength else { throw RFBError.protocolViolation("clipboard too large") }
        let bytes = try await readBytes(Int(length))
        if let text = String(bytes: bytes, encoding: .isoLatin1) {
            eventContinuation.yield(.clipboard(text))
        }
    }
}

/// Runs `operation`, failing with `RFBError.timedOut` after `duration`.
func withTimeout<T: Sendable>(
    _ duration: Duration,
    onTimeout: @escaping @Sendable () -> Void,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let didTimeOut = OnceFlag()
    do {
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: duration)
                _ = didTimeOut.fire()
                onTimeout()
                throw RFBError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw RFBError.cancelled }
            return result
        }
    } catch {
        // The timeout handler usually makes the operation fail first; report the real cause.
        if didTimeOut.hasFired { throw RFBError.timedOut }
        throw error
    }
}
