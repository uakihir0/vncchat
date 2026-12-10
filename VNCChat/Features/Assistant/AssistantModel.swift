import CoreGraphics
import Foundation
import Observation
import RFB
import ScreenAgent

/// The AI side of a session: screen Q&A and the computer-use agent.
@MainActor
@Observable
final class AssistantModel {
    enum Mode: String, CaseIterable, Identifiable {
        case ask, agent
        var id: String { rawValue }
        var title: String { self == .ask ? "Ask" : "Agent" }
    }

    struct PendingApproval: Identifiable {
        let id = UUID()
        let summary: String
        let reason: String
        fileprivate let continuation: CheckedContinuation<Bool, Never>
    }

    let session: SessionModel
    let screen: RemoteScreenController
    var mode: Mode = .agent
    var draft = ""
    var includeScreen = true
    private(set) var messages: [ChatMessage] = []
    private(set) var isBusy = false
    private(set) var pendingApproval: PendingApproval?
    private(set) var activeRun: AgentRunState?

    var modelChoice: AssistantModelChoice = .onDevice {
        didSet { assistant.choice = modelChoice }
    }
    var confirmEveryAction = false
    var maxSteps = 20

    private let assistant = ScreenAssistant()
    private let observer = ScreenObserver()
    private var runner: AgentRunner?
    private var task: Task<Void, Never>?

    init(session: SessionModel, screen: RemoteScreenController) {
        self.session = session
        self.screen = screen
        session.onHumanInput = { [weak self] in self?.handleHumanInput() }
    }

    var availability: (isAvailable: Bool, reason: String?) { modelChoice.availability }

    var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy && session.isConnected
    }

    var isAgentRunning: Bool { runner?.isRunning == true }
    var isAgentPaused: Bool { runner?.isPaused == true }

    // MARK: Sending

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy, session.isConnected else { return }
        draft = ""
        switch mode {
        case .ask: ask(text)
        case .agent: runAgent(goal: text)
        }
    }

    func send(suggestion: String, mode: Mode) {
        self.mode = mode
        draft = suggestion
        send()
    }

    private func ask(_ text: String) {
        messages.append(ChatMessage(role: .user, text: text, includedScreen: includeScreen))
        messages.append(ChatMessage(role: .assistant, text: "", isStreaming: true))
        let index = messages.count - 1
        isBusy = true
        let wantsScreen = includeScreen
        task = Task {
            defer { isBusy = false }
            do {
                var observation: ScreenObservation?
                if wantsScreen, let snapshot = await currentSnapshot() {
                    observation = await observer.observe(snapshot)
                }
                for try await partial in assistant.respond(to: text, observation: observation) {
                    messages[index].text = partial
                }
                messages[index].isStreaming = false
            } catch is CancellationError {
                messages[index].isStreaming = false
            } catch {
                messages[index].isStreaming = false
                messages[index].isError = true
                messages[index].text = messages[index].text.isEmpty
                    ? "I couldn't answer: \(error.localizedDescription)"
                    : messages[index].text
            }
        }
    }

    private func runAgent(goal: String) {
        guard let client = session.client else { return }
        messages.append(ChatMessage(role: .user, text: goal))
        let run = AgentRunState(goal: goal)
        messages.append(ChatMessage(role: .agent, text: "", run: run))
        activeRun = run
        isBusy = true

        var configuration = AgentRunner.Configuration()
        configuration.maxSteps = maxSteps
        configuration.policy = ActionPolicy(confirmEveryAction: confirmEveryAction)
        configuration.platform = session.serverInfo?.securityType == .appleRemoteDesktop ? .macOS : .unknown
        let runner = AgentRunner(
            desktop: RFBRemoteDesktop(client: client),
            model: FoundationModelAgent(choice: modelChoice),
            configuration: configuration
        )
        runner.onEvent = { [weak self, weak run] event in
            guard let self, let run else { return }
            self.apply(event, to: run)
        }
        runner.approvalHandler = { [weak self] summary, reason in
            guard let self else { return false }
            return await self.requestApproval(summary: summary, reason: reason)
        }
        self.runner = runner
        task = Task {
            _ = await runner.run(goal: goal)
            run.finishedAt = Date()
            screen.agentHighlight = nil
            isBusy = false
            activeRun = nil
            self.runner = nil
        }
    }

    private func apply(_ event: AgentRunner.Event, to run: AgentRunState) {
        switch event {
        case .observing:
            run.status = .observing
        case .thinking:
            run.status = .thinking
        case .decided(let step, let decision, let summary, let target):
            if decision.action != .done, decision.action != .askUser {
                run.steps.append(.init(number: step, summary: summary, thought: decision.thought, state: .running))
                run.status = .acting
            }
            screen.agentHighlight = target
        case .awaitingApproval(_, let summary, let reason):
            run.status = .awaitingApproval(summary: summary, reason: reason)
        case .executed(let record):
            if let index = run.steps.lastIndex(where: { $0.number == record.step }) {
                run.steps[index].state = .done(changed: record.screenChanged)
            }
            screen.agentHighlight = nil
        case .rejected(let step, let reason):
            if let index = run.steps.lastIndex(where: { $0.number == step }) {
                run.steps[index].state = .rejected(reason)
            }
            screen.agentHighlight = nil
        case .verifying:
            run.status = .verifying
        case .verified:
            break
        case .paused(let reason):
            run.status = .paused(reason)
            screen.agentHighlight = nil
        case .resumed:
            run.status = .observing
        case .finished(let outcome):
            switch outcome {
            case .completed(let message): run.status = .completed(message)
            case .needsInput(let question): run.status = .needsInput(question)
            case .stopped(let reason): run.status = .stopped(reason)
            case .failed(let reason): run.status = .failed(reason)
            }
        }
    }

    private func requestApproval(summary: String, reason: String) async -> Bool {
        await withCheckedContinuation { continuation in
            pendingApproval = PendingApproval(summary: summary, reason: reason, continuation: continuation)
        }
    }

    func resolveApproval(_ allowed: Bool) {
        guard let pending = pendingApproval else { return }
        pendingApproval = nil
        pending.continuation.resume(returning: allowed)
    }

    // MARK: Control

    /// Stops whatever the assistant is doing.
    func stop() {
        resolveApproval(false)
        runner?.cancel()
        if runner == nil {
            task?.cancel()
            isBusy = false
        }
        screen.agentHighlight = nil
    }

    func resumeAgent() {
        runner?.resume()
    }

    func pauseAgent() {
        runner?.pause(reason: "Paused.")
    }

    func clearConversation() {
        guard !isBusy else { return }
        messages.removeAll()
        assistant.reset()
    }

    /// Human takeover: any manual input pauses a running agent immediately.
    private func handleHumanInput() {
        guard let runner, runner.isRunning, !runner.isPaused else { return }
        runner.pause(reason: "Paused – you took over. Resume when you're ready.")
    }

    private func currentSnapshot() async -> ScreenSnapshot? {
        guard let client = session.client else { return nil }
        return await RFBRemoteDesktop(client: client).snapshot()
    }
}
