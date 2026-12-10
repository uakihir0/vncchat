import Foundation

/// Identifies what a session window connects to. Codable so it can drive `WindowGroup(for:)`.
enum SessionRequest: Codable, Hashable, Identifiable {
    case saved(UUID)
    case demo
    /// An unsaved server, e.g. from a `vnc://` link.
    case address(host: String, port: Int, username: String)

    var id: String {
        switch self {
        case .saved(let id): id.uuidString
        case .demo: "demo"
        case .address(let host, let port, let username): "vnc://\(username.isEmpty ? "" : username + "@")\(host):\(port)"
        }
    }

    /// Parses `vnc://[user@]host[:port]` and the keyword `demo`.
    init?(link: String) {
        if link == "demo" {
            self = .demo
            return
        }
        guard let components = URLComponents(string: link), components.scheme?.lowercased() == "vnc",
              let host = components.host, !host.isEmpty else { return nil }
        let port = components.port ?? 5900
        guard (1...65535).contains(port) else { return nil }
        self = .address(host: host, port: port, username: components.user ?? "")
    }
}
