import Foundation

/// Identifies what a session window connects to. Codable so it can drive `WindowGroup(for:)`.
enum SessionRequest: Codable, Hashable, Identifiable {
    case saved(UUID)
    case demo

    var id: String {
        switch self {
        case .saved(let id): id.uuidString
        case .demo: "demo"
        }
    }
}
