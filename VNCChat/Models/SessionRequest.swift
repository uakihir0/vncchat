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
        case .address(let host, let port, let username):
            "vnc://\(username.isEmpty ? "" : username + "@")\(Self.bracketed(host)):\(port)"
        }
    }

    /// Human readable target, e.g. "mac.local" or "[fe80::1]:5901".
    var displayName: String {
        switch self {
        case .saved: "saved connection"
        case .demo: "Demo Desktop"
        case .address(let host, let port, _): port == 5900 ? Self.bracketed(host) : "\(Self.bracketed(host)):\(port)"
        }
    }

    /// IPv6 literals need brackets when combined with a port.
    static func bracketed(_ host: String) -> String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    /// Parses `vnc://[user@]host[:port]` and the keyword `demo`.
    /// A password in the link is deliberately ignored so it never ends up in window state; the user is asked for it.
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
