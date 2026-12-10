import Foundation
import Network
import OSLog
import RFB

private let log = Logger(subsystem: "io.github.uakihir0.vncchat", category: "demo-server")

/// Starts in-process demo sessions without any networking.
public enum DemoServer {
    /// Returns a client transport connected to a freshly started demo desktop session.
    public static func makeLocalTransport(password: String? = nil) -> (transport: MemoryTransport, session: RFBServerSession) {
        let (client, server) = MemoryTransport.pair()
        let session = RFBServerSession(transport: server, password: password)
        Task {
            do {
                try await session.run()
            } catch {
                log.notice("Demo session ended: \(String(describing: error), privacy: .public)")
            }
        }
        return (client, session)
    }
}

/// A TCP listener serving one demo desktop per connection.
public final class DemoTCPServer: @unchecked Sendable {
    private let listener: NWListener
    private let password: String?
    private let queue = DispatchQueue(label: "io.github.uakihir0.vncchat.demo-server")

    public init(port: UInt16, password: String? = nil) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        self.listener = try NWListener(using: NWParameters(tls: nil, tcp: tcp), on: NWEndpoint.Port(rawValue: port)!)
        self.password = password
    }

    public func start(onEvent: @escaping @Sendable (String) -> Void = { _ in }) {
        let password = self.password
        listener.newConnectionHandler = { connection in
            onEvent("Client connected: \(connection.endpoint)")
            let transport = NetworkTransport(acceptedConnection: connection)
            Task {
                do {
                    try await transport.open()
                    let session = RFBServerSession(transport: transport, password: password)
                    try await session.run()
                } catch {
                    onEvent("Session ended: \(error.localizedDescription)")
                }
            }
        }
        listener.stateUpdateHandler = { state in
            onEvent("Listener state: \(state)")
        }
        listener.start(queue: queue)
    }

    public func stop() {
        listener.cancel()
    }
}
