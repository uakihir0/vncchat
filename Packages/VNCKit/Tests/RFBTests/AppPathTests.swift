import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer

@Suite(.timeLimit(.minutes(1))) struct AppPathTests {
    @Test func localDemoTransportRespondsToInput() async throws {
        let (transport, session) = DemoServer.makeLocalTransport()
        let client = RFBClient(transport: transport, configuration: .init(encodings: RFBClient.encodings(for: .lossless)))
        _ = try await client.connect()
        var iterator = client.frames.makeAsyncIterator()
        _ = await iterator.next()
        let field = session.desktop.nameField
        client.click(x: Int(field.midX), y: Int(field.midY))
        await client.flush()
        let second = await iterator.next()
        #expect(second != nil)
        #expect(await session.desktopState().focusedField == .name)
        await client.disconnect()
    }
}
