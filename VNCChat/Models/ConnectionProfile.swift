import Foundation
import RFB
import SwiftData

/// A saved VNC server.
@Model
final class ConnectionProfile {
    var id: UUID = UUID()
    var name: String = ""
    /// Host name or IP address. Empty when the server is reached through Bonjour.
    var host: String = ""
    var port: Int = 5900
    /// Bonjour service name (`_rfb._tcp`) used when `host` is empty.
    var bonjourName: String?
    /// Bonjour domain the service was found in (usually "local.").
    var bonjourDomain: String?
    var username: String = ""
    var qualityRaw: String = StreamQuality.lossless.rawValue
    var shared: Bool = true
    var viewOnly: Bool = false
    var colorIndex: Int = 0
    var isFavorite: Bool = false
    var createdAt: Date = Date()
    var lastConnectedAt: Date?
    /// Small JPEG of the last seen screen, shown on the home grid.
    @Attribute(.externalStorage) var thumbnail: Data?

    init(name: String, host: String, port: Int = 5900, username: String = "") {
        self.id = UUID()
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.colorIndex = Int.random(in: 0..<ConnectionProfile.palette.count)
    }

    var quality: StreamQuality {
        get { StreamQuality(rawValue: qualityRaw) ?? .lossless }
        set { qualityRaw = newValue.rawValue }
    }

    /// Text describing where the server lives.
    var addressDescription: String {
        if let bonjourName, host.isEmpty { return "\(bonjourName) (Bonjour)" }
        return port == 5900 ? host : "\(host):\(port)"
    }

    var displayName: String { name.isEmpty ? addressDescription : name }

    static let palette = ["blue", "purple", "pink", "orange", "green", "teal"]
}
