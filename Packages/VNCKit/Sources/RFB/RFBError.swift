import Foundation

/// Errors raised by the RFB client.
public enum RFBError: Error, Sendable, Equatable, LocalizedError {
    case connectionFailed(String)
    case connectionClosed
    case timedOut
    case unsupportedProtocolVersion(String)
    case serverRejected(String)
    case noSupportedSecurityType([UInt8])
    case authenticationRequired
    case authenticationFailed(String)
    case unsupportedEncoding(Int32)
    case unexpectedMessage(UInt8)
    case protocolViolation(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .connectionFailed(let reason): "Could not connect: \(reason)"
        case .connectionClosed: "The server closed the connection."
        case .timedOut: "The connection timed out."
        case .unsupportedProtocolVersion(let version): "Unsupported protocol version: \(version)"
        case .serverRejected(let reason): "The server rejected the connection: \(reason)"
        case .noSupportedSecurityType(let types): "No supported security type (server offered \(types.map(String.init).joined(separator: ", ")))."
        case .authenticationRequired: "This server requires a password."
        case .authenticationFailed(let reason): reason.isEmpty ? "Authentication failed." : "Authentication failed: \(reason)"
        case .unsupportedEncoding(let encoding): "The server sent an unsupported encoding (\(encoding))."
        case .unexpectedMessage(let type): "The server sent an unexpected message (type \(type))."
        case .protocolViolation(let detail): "Protocol error: \(detail)"
        case .cancelled: "The connection was cancelled."
        }
    }
}
