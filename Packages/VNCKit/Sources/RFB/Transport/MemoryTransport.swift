import Foundation

/// In-process transport pair, used for tests, previews and the embedded demo server.
public final class MemoryTransport: RFBTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var inbox: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var isClosed = false
    private var peer: MemoryTransport?

    private init() {}

    /// Creates two connected endpoints.
    public static func pair() -> (client: MemoryTransport, server: MemoryTransport) {
        let a = MemoryTransport(), b = MemoryTransport()
        a.peer = b
        b.peer = a
        return (a, b)
    }

    public func open() async throws {}

    public func send(_ data: Data) async throws {
        let peer: MemoryTransport? = lock.withLock { isClosed ? nil : self.peer }
        guard let peer else { throw RFBError.connectionClosed }
        peer.deliver(data)
    }

    public func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if !inbox.isEmpty {
                let data = inbox.removeFirst()
                lock.unlock()
                continuation.resume(returning: data)
            } else if isClosed {
                lock.unlock()
                continuation.resume(throwing: RFBError.connectionClosed)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }

    public func close() {
        let peer = shutdown()
        _ = peer?.shutdown()
    }

    private func deliver(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: data)
        } else {
            inbox.append(data)
            lock.unlock()
        }
    }

    /// Marks this endpoint closed and returns the former peer.
    private func shutdown() -> MemoryTransport? {
        lock.lock()
        let pending = waiter
        waiter = nil
        // Buffered data stays readable so a final message is not lost.
        let wasClosed = isClosed
        isClosed = true
        let formerPeer = peer
        peer = nil
        lock.unlock()
        pending?.resume(throwing: RFBError.connectionClosed)
        return wasClosed ? nil : formerPeer
    }
}
