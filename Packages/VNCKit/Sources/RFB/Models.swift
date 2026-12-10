import CoreGraphics
import Foundation

/// Credentials used during the security handshake.
public struct RFBCredentials: Sendable, Equatable {
    public var username: String
    public var password: String

    public init(username: String = "", password: String = "") {
        self.username = username
        self.password = password
    }
}

/// Information the server sent in `ServerInit`.
public struct ServerInfo: Sendable, Equatable {
    public var name: String
    public var width: Int
    public var height: Int
    public var pixelFormat: PixelFormat
    public var protocolVersion: String
    public var securityType: SecurityType
}

/// An immutable frame snapshot handed to the UI.
public struct FrameSnapshot: @unchecked Sendable {
    public let image: CGImage
    /// Regions that changed since the previous snapshot.
    public let dirtyRects: [RFBRect]
    public let sequence: Int

    public var width: Int { image.width }
    public var height: Int { image.height }
}

/// Cursor shape sent by the server (Cursor pseudo-encoding).
public struct RemoteCursor: @unchecked Sendable {
    public let image: CGImage?
    public let hotspotX: Int
    public let hotspotY: Int
}

/// Events emitted by `RFBClient` while a session is running.
public enum RFBEvent: Sendable {
    case frame(FrameSnapshot)
    case desktopResized(width: Int, height: Int)
    case cursor(RemoteCursor)
    case bell
    case clipboard(String)
    case disconnected(RFBError?)
}

/// Input events queued towards the server.
public enum RFBInputEvent: Sendable {
    case pointer(x: Int, y: Int, buttons: PointerButtons)
    case key(keysym: UInt32, down: Bool)
    case clipboard(String)
    case refresh
    case flush(CheckedContinuation<Void, Never>)
}
