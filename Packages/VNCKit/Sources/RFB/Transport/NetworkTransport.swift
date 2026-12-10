import Foundation
import Network

/// TCP transport backed by `NWConnection`.
public final class NetworkTransport: RFBTransport, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "io.github.uakihir0.vncchat.transport")
    private let connectTimeout: Duration

    public init(host: String, port: UInt16, connectTimeout: Duration = .seconds(15)) {
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 5900)
        self.connection = NWConnection(to: endpoint, using: Self.parameters())
        self.connectTimeout = connectTimeout
    }

    public init(endpoint: NWEndpoint, connectTimeout: Duration = .seconds(15)) {
        self.connection = NWConnection(to: endpoint, using: Self.parameters())
        self.connectTimeout = connectTimeout
    }

    /// Wraps an already accepted connection (used by servers).
    public init(acceptedConnection: NWConnection) {
        self.connection = acceptedConnection
        self.connectTimeout = .seconds(15)
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        return NWParameters(tls: nil, tcp: tcp)
    }

    public func open() async throws {
        let once = OnceFlag()
        let connection = self.connection
        let timeout = connectTimeout
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if once.fire() { continuation.resume() }
                    case .waiting(let error), .failed(let error):
                        if once.fire() {
                            connection.cancel()
                            continuation.resume(throwing: RFBError.connectionFailed(error.localizedDescription))
                        }
                    case .cancelled:
                        if once.fire() { continuation.resume(throwing: RFBError.cancelled) }
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout.timeInterval) {
                    if once.fire() {
                        connection.cancel()
                        continuation.resume(throwing: RFBError.timedOut)
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    public func send(_ data: Data) async throws {
        let connection = self.connection
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: RFBError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    public func receive() async throws -> Data {
        let connection = self.connection
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if let error {
                        continuation.resume(throwing: RFBError.connectionFailed(error.localizedDescription))
                    } else if isComplete {
                        continuation.resume(throwing: RFBError.connectionClosed)
                    } else {
                        continuation.resume(throwing: RFBError.connectionClosed)
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    public func close() {
        connection.cancel()
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
