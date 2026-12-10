import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer

@Suite(.timeLimit(.minutes(1))) struct SessionTests {
    @Test func connectsAndReceivesInitialFrame() async throws {
        let harness = try await DemoHarness.connect()
        #expect(harness.info.width == 1280)
        #expect(harness.info.height == 800)
        #expect(harness.info.name == "VNCChat Demo")
        #expect(harness.info.securityType == .none)
        let frame = try await harness.nextFrame()
        #expect(frame.width == 1280 && frame.height == 800)
        try await harness.waitUntilInSync()
        await harness.disconnect()
    }

    @Test(arguments: ["RFB 003.003\n", "RFB 003.007\n", "RFB 003.889\n"])
    func supportsOlderAndAppleProtocolVersions(version: String) async throws {
        let harness = try await DemoHarness.connect(protocolVersion: version)
        try await harness.waitUntilInSync()
        await harness.disconnect()
    }

    @Test func authenticatesWithVNCPassword() async throws {
        let harness = try await DemoHarness.connect(password: "hunter2", credentials: .init(password: "hunter2"))
        #expect(harness.info.securityType == .vncAuthentication)
        await harness.disconnect()
    }

    @Test func rejectsWrongPassword() async throws {
        await #expect(throws: RFBError.authenticationFailed("Authentication failed")) {
            _ = try await DemoHarness.connect(password: "hunter2", credentials: .init(password: "wrong"))
        }
    }

    @Test func asksForPasswordWhenMissing() async throws {
        await #expect(throws: RFBError.authenticationRequired) {
            _ = try await DemoHarness.connect(password: "hunter2")
        }
    }

    @Test func inputDrivesTheRemoteDesktop() async throws {
        let harness = try await DemoHarness.connect()
        try await harness.waitUntilInSync()
        let desktop = harness.session.desktop
        let client = harness.client

        client.click(x: Int(desktop.nameField.midX), y: Int(desktop.nameField.midY))
        client.type("Alice")
        client.click(x: Int(desktop.createButton.midX), y: Int(desktop.createButton.midY))
        await client.flush()
        let state = try await harness.waitForState { $0.accountCreated }
        #expect(state.name == "Alice")
        #expect(state.accountCreated)
        #expect(state.status == "Welcome, Alice! Your account has been created.")
        await harness.disconnect()
    }

    @Test func shortcutsHoldModifiers() async throws {
        let harness = try await DemoHarness.connect()
        let desktop = harness.session.desktop
        harness.client.click(x: Int(desktop.nameField.midX), y: Int(desktop.nameField.midY))
        harness.client.press(0x61, modifiers: [.shift])
        harness.client.press(KeySym.tab)
        harness.client.type("b@example.com")
        await harness.client.flush()
        let state = try await harness.waitForState { $0.email == "b@example.com" }
        #expect(state.name == "A")
        #expect(state.email == "b@example.com")
        await harness.disconnect()
    }

    @Test func deliversClipboardBothWays() async throws {
        let harness = try await DemoHarness.connect()
        harness.client.sendClipboard("from client")
        await harness.client.flush()
        let events = harness.client.events
        try await harness.session.sendClipboard("from servér")
        var received: String?
        for await event in events {
            if case .clipboard(let text) = event {
                received = text
                break
            }
        }
        #expect(received == "from servér")
        #expect(await harness.session.receivedClipboard == "from client")
        await harness.disconnect()
    }

    @Test func emitsDisconnectWhenServerGoesAway() async throws {
        let (clientTransport, serverTransport) = MemoryTransport.pair()
        let session = RFBServerSession(transport: serverTransport)
        let serverTask = Task { try? await session.run() }
        let client = RFBClient(transport: clientTransport)
        try await client.connect()
        serverTransport.close()
        serverTask.cancel()
        var disconnected = false
        for await event in client.events {
            if case .disconnected(let error) = event {
                disconnected = true
                #expect(error == .connectionClosed)
            }
        }
        #expect(disconnected)
    }

    @Test func typesShiftedCharactersAndSingleReturnForCRLF() async throws {
        let harness = try await DemoHarness.connect()
        let desktop = harness.session.desktop
        harness.client.click(x: Int(desktop.nameField.midX), y: Int(desktop.nameField.midY))
        harness.client.type("Hi! A_b\r\n")
        await harness.client.flush()
        let state = try await harness.waitForState { $0.status != nil }
        #expect(state.name == "Hi! A_b")
        // Exactly one Return submitted the form.
        #expect(state.accountCreated)
        await harness.disconnect()
    }

    @Test func handshakeTimeoutIsReported() async throws {
        let (clientTransport, _) = MemoryTransport.pair()
        let client = RFBClient(transport: clientTransport, configuration: .init(handshakeTimeout: .milliseconds(200)))
        await #expect(throws: RFBError.timedOut) { try await client.connect() }
    }

    @Test func rejectsOversizedDesktops() {
        #expect(RFBClient.isAcceptableSize(width: 7680, height: 4320))
        #expect(!RFBClient.isAcceptableSize(width: 65_535, height: 65_535))
    }

    @Test func userDisconnectEmitsCleanEvent() async throws {
        let harness = try await DemoHarness.connect()
        await harness.client.disconnect()
        var lastError: RFBError?? = .none
        for await event in harness.client.events {
            if case .disconnected(let error) = event { lastError = .some(error) }
        }
        #expect(lastError == .some(nil))
    }
}

@Suite(.timeLimit(.minutes(1))) struct NetworkTransportTests {
    @Test func connectsOverTCP() async throws {
        let port = UInt16.random(in: 50_000...60_000)
        let server = try DemoTCPServer(port: port, password: "pw")
        server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(200))

        let client = RFBClient(
            transport: NetworkTransport(host: "127.0.0.1", port: port),
            configuration: .init(credentials: .init(password: "pw"))
        )
        let info = try await client.connect()
        #expect(info.width == 1280)
        for await frame in client.frames {
            #expect(frame.width == 1280)
            break
        }
        await client.disconnect()
    }

    @Test func reportsRefusedConnections() async throws {
        let client = RFBClient(transport: NetworkTransport(host: "127.0.0.1", port: 1, connectTimeout: .seconds(3)))
        await #expect(throws: RFBError.self) { try await client.connect() }
    }
}
