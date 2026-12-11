import CoreGraphics
import Foundation
import Network
import Observation
import RFB
import RFBDemoServer

/// Value copy of a connection profile, safe to hand to a session.
struct ConnectionSnapshot: Sendable, Hashable {
    var id: UUID?
    var name: String
    var host: String
    var port: Int
    var bonjourName: String?
    var bonjourDomain: String
    var username: String
    var quality: StreamQuality
    var shared: Bool
    var viewOnly: Bool
    var isDemo: Bool

    init(profile: ConnectionProfile) {
        id = profile.id
        name = profile.displayName
        host = profile.host
        port = profile.port
        bonjourName = profile.bonjourName
        bonjourDomain = profile.bonjourDomain ?? "local."
        username = profile.username
        quality = profile.quality
        shared = profile.shared
        viewOnly = profile.viewOnly
        isDemo = false
    }

    private init(demo: Void) {
        id = nil
        name = "Demo Desktop"
        host = "demo"
        port = 0
        bonjourName = nil
        bonjourDomain = "local."
        username = ""
        quality = .lossless
        shared = true
        viewOnly = false
        isDemo = true
    }

    static let demo = ConnectionSnapshot(demo: ())

    /// An unsaved server opened from a link.
    static func adHoc(host: String, port: Int, username: String) -> ConnectionSnapshot {
        var snapshot = ConnectionSnapshot(demo: ())
        snapshot.name = SessionRequest.address(host: host, port: port, username: username).displayName
        snapshot.host = host
        snapshot.port = port
        snapshot.username = username
        snapshot.isDemo = false
        return snapshot
    }
}

/// Drives one remote desktop session for the UI.
@MainActor
@Observable
final class SessionModel {
    enum Phase: Equatable {
        case idle
        case connecting
        case connected
        case needsCredentials(message: String?)
        case failed(String)
        case disconnected
        /// The connection dropped and is being re-established automatically.
        case reconnecting(attempt: Int, of: Int)
    }

    static let maximumReconnectAttempts = 3

    let connection: ConnectionSnapshot
    private(set) var phase: Phase = .idle
    private(set) var frame: CGImage?
    private(set) var frameSequence = 0
    private(set) var framebufferSize: CGSize = .zero
    private(set) var remoteCursor: RemoteCursor?
    private(set) var serverInfo: ServerInfo?
    private(set) var framesPerSecond: Double = 0
    private(set) var lastRemoteClipboard: String?
    var viewOnly: Bool
    var clipboardSyncEnabled = true

    // Input state.
    var stickyModifiers: Set<KeyModifier> = []
    /// Last pointer position in framebuffer pixels.
    var pointerLocation: CGPoint?
    var lastHumanInputAt: Date?
    /// Called on every human input event (used for AI takeover).
    var onHumanInput: (() -> Void)?
    /// Whether the AI agent is operating the remote computer right now.
    @ObservationIgnored var isAgentDriving: () -> Bool = { false }
    /// A pointer button is down, so the matching release must go through.
    @ObservationIgnored var pointerButtonsHeld = false

    private(set) var client: RFBClient?
    private var demoSession: RFBServerSession?
    private var tasks: [Task<Void, Never>] = []
    private var frameTimestamps: [Date] = []
    private var credentials: RFBCredentials
    private var reconnectAttempt = 0

    init(connection: ConnectionSnapshot) {
        self.connection = connection
        self.viewOnly = connection.viewOnly
        let password = connection.id.flatMap(CredentialStore.password(for:)) ?? ""
        self.credentials = RFBCredentials(username: connection.username, password: password)
    }

    var title: String { serverInfo?.name.isEmpty == false ? serverInfo!.name : connection.name }

    var isConnected: Bool { phase == .connected }

    // MARK: Lifecycle

    func connect() {
        guard phase != .connecting, phase != .connected else { return }
        phase = .connecting
        startConnection()
    }

    private func startConnection() {
        let transport: any RFBTransport
        if connection.isDemo {
            let local = DemoServer.makeLocalTransport()
            demoSession = local.session
            transport = local.transport
        } else if connection.host.isEmpty, let service = connection.bonjourName {
            transport = NetworkTransport(endpoint: .service(name: service, type: "_rfb._tcp", domain: connection.bonjourDomain, interface: nil))
        } else {
            transport = NetworkTransport(host: connection.host, port: UInt16(clamping: connection.port))
        }
        let client = RFBClient(
            transport: transport,
            configuration: .init(
                credentials: credentials,
                shared: connection.shared,
                encodings: RFBClient.encodings(for: connection.quality)
            )
        )
        self.client = client
        tasks.append(Task { [weak self] in
            do {
                let info = try await client.connect()
                self?.didConnect(info, client: client)
            } catch {
                self?.didFail(error, client: client)
            }
        })
    }

    func disconnect() {
        let client = self.client
        Task { await client?.disconnect() }
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        self.client = nil
        demoSession = nil
        reconnectAttempt = 0
        switch phase {
        case .connected, .connecting, .reconnecting: phase = .disconnected
        default: break
        }
    }

    func retry(username: String? = nil, password: String? = nil, save: Bool = false) {
        if let username { credentials.username = username }
        if let password { credentials.password = password }
        if save, let id = connection.id {
            CredentialStore.setPassword(credentials.password, for: id)
        }
        disconnect()
        phase = .idle
        connect()
    }

    var currentUsername: String { credentials.username }

    private func didConnect(_ info: ServerInfo, client: RFBClient) {
        // Ignore results from a client the user already closed.
        guard client === self.client else {
            Task { await client.disconnect() }
            return
        }
        serverInfo = info
        framebufferSize = CGSize(width: info.width, height: info.height)
        reconnectAttempt = 0
        phase = .connected
        tasks.append(Task { [weak self] in
            for await frame in client.frames {
                guard let self, client === self.client else { return }
                self.didReceive(frame)
            }
        })
        tasks.append(Task { [weak self] in
            for await event in client.events {
                // Late events from a replaced client must not touch the current one.
                guard let self, client === self.client else { return }
                self.handle(event)
            }
        })
        tasks.append(Task { [weak self] in
            // Let the fps readout decay to zero when the screen stops changing.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.updateFrameRate()
            }
        })
    }

    private func updateFrameRate() {
        let now = Date()
        frameTimestamps.removeAll { now.timeIntervalSince($0) > 1 }
        framesPerSecond = Double(frameTimestamps.count)
    }

    private func didFail(_ error: Error, client failed: RFBClient) {
        guard failed === client else { return }
        client = nil
        if reconnectAttempt > 0, !Self.isAuthenticationError(error) {
            scheduleReconnect(after: error)
            return
        }
        reconnectAttempt = 0
        switch error as? RFBError {
        case .authenticationRequired?:
            phase = .needsCredentials(message: nil)
        case .authenticationFailed(let reason)?:
            phase = .needsCredentials(message: reason.isEmpty ? "Authentication failed." : reason)
        default:
            phase = .failed(error.localizedDescription)
        }
    }

    private func didReceive(_ snapshot: FrameSnapshot) {
        frame = snapshot.image
        frameSequence = snapshot.sequence
        framebufferSize = CGSize(width: snapshot.width, height: snapshot.height)
        let now = Date()
        frameTimestamps.append(now)
        frameTimestamps.removeAll { now.timeIntervalSince($0) > 1 }
        framesPerSecond = Double(frameTimestamps.count)
    }

    private func handle(_ event: RFBEvent) {
        switch event {
        case .desktopResized(let width, let height):
            framebufferSize = CGSize(width: width, height: height)
        case .cursor(let cursor):
            remoteCursor = cursor
        case .bell:
            Platform.bell()
        case .clipboard(let text):
            lastRemoteClipboard = text
            if clipboardSyncEnabled { Platform.pasteboardString = text }
        case .disconnected(let error):
            client = nil
            // Stop the old client's frame, event and fps tasks before anything new starts.
            tasks.forEach { $0.cancel() }
            tasks.removeAll()
            if let error, phase == .connected, !connection.isDemo {
                // Networks blip (Wi-Fi hand-over, sleep): try again before giving up.
                scheduleReconnect(after: error)
            } else if let error {
                phase = .failed(error.localizedDescription)
            } else if phase == .connected {
                phase = .disconnected
            }
        }
    }

    private func scheduleReconnect(after error: Error) {
        guard reconnectAttempt < Self.maximumReconnectAttempts else {
            reconnectAttempt = 0
            phase = .failed(error.localizedDescription)
            return
        }
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        phase = .reconnecting(attempt: attempt, of: Self.maximumReconnectAttempts)
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(1 << (attempt - 1)))
            guard let self, case .reconnecting = self.phase, self.reconnectAttempt == attempt else { return }
            self.startConnection()
        })
    }

    private static func isAuthenticationError(_ error: Error) -> Bool {
        switch error as? RFBError {
        case .authenticationRequired?, .authenticationFailed?: true
        default: false
        }
    }

    // MARK: Input

    /// Sends the local clipboard to the server.
    func sendLocalClipboard() {
        guard let text = Platform.pasteboardString, !text.isEmpty else { return }
        client?.sendClipboard(text)
    }

    func refresh() {
        client?.refresh()
    }

    func thumbnailData() -> Data? {
        frame?.jpegThumbnail()
    }
}
