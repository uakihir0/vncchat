import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer

/// Runs a client against an in-process demo server.
struct DemoHarness {
    let client: RFBClient
    let session: RFBServerSession
    let info: ServerInfo

    static func connect(
        password: String? = nil,
        security: DemoSecurity? = nil,
        credentials: RFBCredentials = .init(),
        protocolVersion: String = "RFB 003.008\n",
        encodings: [RFBEncoding] = RFBClient.defaultEncodings
    ) async throws -> DemoHarness {
        let (clientTransport, serverTransport) = MemoryTransport.pair()
        let session = RFBServerSession(
            transport: serverTransport, password: password, security: security, protocolVersion: protocolVersion
        )
        Task { try? await session.run() }
        let client = RFBClient(
            transport: clientTransport,
            configuration: .init(credentials: credentials, encodings: encodings, handshakeTimeout: .seconds(5))
        )
        let info = try await client.connect()
        return DemoHarness(client: client, session: session, info: info)
    }

    /// Waits for the next frame and returns it.
    @discardableResult
    func nextFrame(timeout: Duration = .seconds(5)) async throws -> FrameSnapshot {
        try await withThrowingTaskGroup(of: FrameSnapshot?.self) { group in
            let frames = client.frames
            group.addTask {
                for await frame in frames { return frame }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            guard let frame = try await group.next() ?? nil else {
                throw RFBError.timedOut
            }
            return frame
        }
    }

    /// Polls until the server desktop state satisfies `predicate`, then until the client has caught up.
    @discardableResult
    func waitForState(
        timeout: Duration = .seconds(15),
        _ predicate: @Sendable (DemoDesktop.State) -> Bool
    ) async throws -> DemoDesktop.State {
        let deadline = ContinuousClock.now + timeout
        var state = await session.desktopState()
        while !predicate(state), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            state = await session.desktopState()
        }
        try await waitUntilInSync(timeout: timeout)
        return state
    }

    /// Polls until the client framebuffer matches the server desktop.
    func waitUntilInSync(timeout: Duration = .seconds(5)) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            // Compare colour only: the padding byte is not transmitted by every encoding.
            let serverPixels = await session.desktopPixels().map { $0 & 0x00FF_FFFF }
            let clientPixels = await client.framebuffer.pixels.map { $0 & 0x00FF_FFFF }
            if serverPixels == clientPixels { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("client framebuffer did not converge with the server desktop")
    }

    func disconnect() async {
        await client.disconnect()
    }
}
