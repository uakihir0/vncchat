import Foundation

/// A bidirectional byte stream the RFB client runs on.
///
/// `receive()` is only ever called from a single reader, while `send(_:)` may be
/// called concurrently from the input pipeline.
public protocol RFBTransport: AnyObject, Sendable {
    /// Opens the underlying connection.
    func open() async throws
    /// Sends bytes, returning once they have been handed to the network stack.
    func send(_ data: Data) async throws
    /// Returns the next non-empty chunk of received bytes, or throws `RFBError.connectionClosed`.
    func receive() async throws -> Data
    /// Closes the connection. Pending and future operations fail.
    func close()
}

/// Thread-safe one-shot flag used to resume continuations exactly once.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    var hasFired: Bool {
        lock.withLock { fired }
    }

    /// Returns `true` the first time it is called.
    func fire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
