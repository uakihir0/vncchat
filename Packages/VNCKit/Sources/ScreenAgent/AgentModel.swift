import CoreGraphics
import Foundation

/// Hints about the remote operating system, used to pick shortcuts.
public enum RemotePlatform: String, Sendable, Codable {
    case macOS, windows, linux, unknown

    /// Guesses the platform from on-screen text.
    public static func guess(from observation: ScreenObservation, fallback: RemotePlatform) -> RemotePlatform {
        guard fallback == .unknown else { return fallback }
        let words = Set(observation.elements.map { $0.text.lowercased() })
        if words.contains("finder") || words.contains(where: { $0.hasPrefix("system settings") }) { return .macOS }
        // The macOS menu bar: a "Window" and a "Help" menu in the top strip of the screen.
        let menuBar = Set(observation.elements
            .filter { $0.frame.maxY < CGFloat(observation.snapshot.height) * 0.04 }
            .map { $0.text.lowercased() })
        if (menuBar.contains("window") || menuBar.contains("ウインドウ")) && (menuBar.contains("help") || menuBar.contains("ヘルプ")) {
            return .macOS
        }
        if words.contains("start") || words.contains("recycle bin") { return .windows }
        if words.contains("activities") || words.contains("terminal") && !words.contains("finder") { return .linux }
        return .unknown
    }
}

/// Everything the model needs to choose the next action.
public struct DecisionRequest: Sendable {
    public var goal: String
    public var observation: ScreenObservation
    public var history: [ActionRecord]
    public var platform: RemotePlatform
    public var step: Int
    public var maxSteps: Int
    /// Feedback about a rejected previous decision (e.g. invalid element, unverified "done").
    public var feedback: String?
}

/// Result of checking whether a goal is achieved on the latest screen.
public struct GoalVerdict: Sendable, Equatable {
    public var achieved: Bool
    public var evidence: String
}

/// A model that drives the agent. Implemented with Foundation Models, or scripted in tests.
public protocol AgentModel: Sendable {
    func decide(_ request: DecisionRequest) async throws -> AgentDecision
    func verify(goal: String, observation: ScreenObservation) async throws -> GoalVerdict
}
