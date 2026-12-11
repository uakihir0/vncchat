import Foundation
import Observation
import ScreenAgent

/// One entry in the assistant conversation.
struct ChatMessage: Identifiable {
    enum Role {
        case user, assistant, agent, notice
        /// Offers to run an Ask-mode request with the agent; `text` holds the request.
        case handoff
    }

    let id = UUID()
    var role: Role
    var text: String
    var isStreaming = false
    var isError = false
    var includedScreen = false
    /// A handoff suggested after an answer, rather than instead of one.
    var isOffer = false
    /// Present for agent runs.
    var run: AgentRunState?
}

/// Live state of one agent run, rendered as a timeline card.
@MainActor
@Observable
final class AgentRunState: Identifiable {
    enum Status: Equatable {
        case observing, thinking, acting, verifying
        case awaitingApproval(summary: String, reason: String)
        case paused(String)
        case completed(String)
        case needsInput(String)
        case stopped(String)
        case failed(String)

        var isFinished: Bool {
            switch self {
            case .completed, .needsInput, .stopped, .failed: true
            default: false
            }
        }
    }

    struct Step: Identifiable, Equatable {
        enum State: Equatable { case running, done(changed: Bool), rejected(String) }
        let id = UUID()
        let number: Int
        var summary: String
        var thought: String
        var state: State
    }

    let id = UUID()
    let goal: String
    /// Extra context, such as the user's answers to the agent's questions.
    let context: String?
    var status: Status = .observing
    var steps: [Step] = []
    let startedAt = Date()
    var finishedAt: Date?

    init(goal: String, context: String? = nil) {
        self.goal = goal
        self.context = context
    }

    var statusText: String {
        switch status {
        case .observing: "Looking at the screen…"
        case .thinking: "Thinking…"
        case .acting: "Acting…"
        case .verifying: "Checking the result…"
        case .awaitingApproval: "Waiting for your approval"
        case .paused(let reason): reason
        case .completed: "Done"
        case .needsInput: "Needs your input"
        case .stopped: "Stopped"
        case .failed: "Failed"
        }
    }
}
