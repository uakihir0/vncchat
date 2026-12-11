import CoreGraphics
import Foundation
import Observation
import RFB
import ScreenAgent
import VoiceInput

/// The AI side of a session: screen Q&A and the computer-use agent.
@MainActor
@Observable
final class AssistantModel {
    enum Mode: String, CaseIterable, Identifiable {
        case agent, ask
        var id: String { rawValue }
        var title: String { self == .ask ? "Ask" : "Agent" }
    }

    struct PendingApproval: Identifiable {
        let id = UUID()
        let summary: String
        let reason: String
        fileprivate let continuation: CheckedContinuation<Bool, Never>
    }

    /// A finished run, shown briefly over the screen when the panel is hidden.
    struct Outcome: Equatable {
        let id = UUID()
        let message: String
        let succeeded: Bool
    }

    let session: SessionModel
    let screen: RemoteScreenController
    /// Every session starts with the agent; Ask is a per-session choice.
    var mode: Mode = .agent
    /// The agent's open question, answered by the next message in Agent mode.
    private(set) var pendingQuestion: (runID: UUID, goal: String, question: String)?
    /// Set when the user (or teardown) stops a run, so it isn't reported as a failure.
    private var stopRequested = false
    private(set) var recentOutcome: Outcome?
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

    /// On-device dictation for the composer.
    let dictation = DictationController()
    private var draftBeforeDictation = ""

    private let assistant = ScreenAssistant()
    private let observer = ScreenObserver()
    private var runner: AgentRunner?
    private var task: Task<Void, Never>?
    /// Identifies the current Ask request so a cancelled one cannot touch newer state.
    private var askToken: UUID?

    init(session: SessionModel, screen: RemoteScreenController) {
        self.session = session
        self.screen = screen
        session.onHumanInput = { [weak self] in self?.handleHumanInput() }
        session.isAgentDriving = { [weak self] in self?.isAgentDriving ?? false }
        dictation.onUpdate = { [weak self] transcript in
            guard let self else { return }
            draft = transcript.merged(into: draftBeforeDictation)
        }
        dictation.onAutoStop = { [weak self] transcript in
            guard let self else { return }
            draft = transcript.merged(into: draftBeforeDictation)
            if UserDefaults.standard.bool(forKey: SettingsKey.voiceAutoSend) { send() }
        }
        dictation.onFailure = { [weak self] error in
            self?.messages.append(ChatMessage(role: .notice, text: error.localizedDescription))
        }
    }

    // MARK: Dictation

    /// Starts dictation, or stops it and keeps the text in the composer.
    func toggleDictation() {
        Task {
            if dictation.isActive {
                let transcript = await dictation.stop()
                draft = transcript.merged(into: draftBeforeDictation)
            } else {
                draftBeforeDictation = draft
                let identifier = UserDefaults.standard.string(forKey: SettingsKey.voiceLocale) ?? ""
                await dictation.start(locale: identifier.isEmpty ? .current : Locale(identifier: identifier))
                if let error = dictation.lastError {
                    messages.append(ChatMessage(role: .notice, text: error.localizedDescription))
                }
            }
        }
    }

    /// Stops dictation and restores the text typed before it.
    func cancelDictation() {
        dictation.cancel()
        draft = draftBeforeDictation
    }

    var availability: (isAvailable: Bool, reason: String?) { modelChoice.availability }

    var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy && session.isConnected
    }

    var isAgentRunning: Bool { runner?.isRunning == true }
    var isAgentPaused: Bool { runner?.isPaused == true }

    /// The agent is working on the screen: not paused, not waiting for the user. Observable through the run.
    var isAgentDriving: Bool {
        guard let run = activeRun else { return false }
        switch run.status {
        case .observing, .thinking, .acting, .verifying: return true
        default: return false
        }
    }

    // MARK: Sending

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy, session.isConnected else { return }
        // Cancel synchronously so no late transcript rewrites the cleared composer.
        dictation.cancel()
        guard session.client != nil else {
            messages.append(ChatMessage(role: .notice, text: "Not connected to the remote computer yet."))
            return
        }
        draft = ""
        switch mode {
        case .ask: ask(text)
        case .agent:
            if let pending = pendingQuestion {
                // Continue the same task with the user's answer.
                pendingQuestion = nil
                let previous = messages.compactMap(\.run).first { $0.id == pending.runID }?.context
                let answer = "Earlier you asked the user: \(pending.question)\nThe user answered: \(text)"
                runAgent(goal: pending.goal, display: text,
                         context: [previous, answer].compactMap { $0 }.joined(separator: "\n"))
            } else {
                runAgent(goal: text)
            }
        }
    }

    /// Runs a finished task again from the current screen.
    func retry(_ run: AgentRunState) {
        guard !isBusy, session.isConnected else { return }
        pendingQuestion = nil
        runAgent(goal: run.goal, context: run.context)
    }

    func send(suggestion: String, mode: Mode) {
        self.mode = mode
        draft = suggestion
        send()
    }

    private func ask(_ text: String) {
        // Ask mode can't click or type: offer the agent instead of an answer that says so.
        let isTask = TaskIntent.looksLikeTask(text)
        messages.append(ChatMessage(role: .user, text: text, includedScreen: includeScreen && !isTask))
        if isTask {
            messages.append(ChatMessage(role: .handoff, text: text))
            return
        }
        answer(text)
    }

    /// Streams the model's answer to `text` in Ask mode.
    private func answer(_ text: String) {
        let reply = ChatMessage(role: .assistant, text: "", isStreaming: true)
        messages.append(reply)
        isBusy = true
        let wantsScreen = includeScreen
        let token = UUID()
        askToken = token
        task = Task {
            defer {
                if askToken == token {
                    askToken = nil
                    isBusy = false
                }
            }
            do {
                var observation: ScreenObservation?
                if wantsScreen, let snapshot = await currentSnapshot() {
                    observation = await observer.observe(snapshot)
                }
                for try await partial in assistant.respond(to: text, observation: observation) {
                    guard askToken == token else { return }
                    updateMessage(reply.id) { $0.text = partial }
                }
                updateMessage(reply.id) { $0.isStreaming = false }
                // The model noticed it was asked to do something: make switching one tap.
                if let answer = messages.first(where: { $0.id == reply.id }), TaskIntent.suggestsAgentMode(answer.text) {
                    messages.append(ChatMessage(role: .handoff, text: text, isOffer: true))
                }
            } catch {
                updateMessage(reply.id) { message in
                    message.isStreaming = false
                    guard !(error is CancellationError) else { return }
                    message.isError = true
                    if message.text.isEmpty { message.text = "I couldn't answer: \(error.localizedDescription)" }
                }
            }
        }
    }

    /// Runs a request made in Ask mode with the agent, switching the panel to Agent mode.
    func runInAgentMode(_ handoff: ChatMessage) {
        guard !isBusy, session.isConnected, let index = messages.firstIndex(where: { $0.id == handoff.id }) else { return }
        // Repeat the request unless its bubble sits right above the card (and so above the run).
        let followsRequest = index > 0 && messages[index - 1].role == .user && messages[index - 1].text == handoff.text
        messages.remove(at: index)
        mode = .agent
        pendingQuestion = nil
        runAgent(goal: handoff.text, showsGoal: !followsRequest || index != messages.count)
    }

    /// Answers a request in Ask mode after all, when it was mistaken for a task.
    func answerInAskMode(_ handoff: ChatMessage) {
        guard !isBusy, session.isConnected else { return }
        if let index = messages.firstIndex(where: { $0.id == handoff.id }) {
            messages.remove(at: index)
            // The request's bubble now gets the screen after all.
            if index > 0, messages[index - 1].role == .user { messages[index - 1].includedScreen = includeScreen }
        }
        answer(handoff.text)
    }

    /// Updates a message by id; does nothing if it was cleared meanwhile.
    private func updateMessage(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func runAgent(goal: String, display: String? = nil, context: String? = nil, showsGoal: Bool = true) {
        guard let client = session.client else { return }
        if showsGoal { messages.append(ChatMessage(role: .user, text: display ?? goal)) }
        let run = AgentRunState(goal: goal, context: context)
        let fullGoal = context.map { "\(goal)\n\($0)" } ?? goal
        stopRequested = false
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
            let outcome = await runner.run(goal: fullGoal)
            run.finishedAt = Date()
            finish(run, with: outcome)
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

    private func finish(_ run: AgentRunState, with outcome: AgentRunner.Outcome) {
        #if DEBUG && os(macOS)
        NotificationCenter.default.post(name: .tourAgentFinished, object: nil)
        #endif
        // A run the user stopped (or that ended with the session) is not a failure worth a buzz.
        if case .stopped = outcome, stopRequested {
            stopRequested = false
            return
        }
        switch outcome {
        case .completed(let message):
            Platform.notify(.success)
            show(Outcome(message: message.isEmpty ? "Done" : message, succeeded: true))
        case .needsInput(let question):
            pendingQuestion = (run.id, run.goal, question)
            Platform.notify(.warning)
            show(Outcome(message: question, succeeded: false))
        case .stopped(let reason), .failed(let reason):
            Platform.notify(.error)
            show(Outcome(message: reason, succeeded: false))
        }
    }

    private func show(_ outcome: Outcome) {
        recentOutcome = outcome
        Task {
            try? await Task.sleep(for: .seconds(6))
            if recentOutcome == outcome { recentOutcome = nil }
        }
    }

    func dismissOutcome() {
        recentOutcome = nil
    }

    private func requestApproval(summary: String, reason: String) async -> Bool {
        Platform.notify(.warning)
        return await withCheckedContinuation { continuation in
            pendingApproval = PendingApproval(summary: summary, reason: reason, continuation: continuation)
        }
    }

    func resolveApproval(_ allowed: Bool) {
        guard let pending = pendingApproval else { return }
        pendingApproval = nil
        if allowed, let run = activeRun { run.status = .acting }
        pending.continuation.resume(returning: allowed)
    }

    // MARK: Control

    /// Stops whatever the assistant is doing.
    func stop() {
        // Leaving or losing the session also turns the microphone off.
        dictation.cancel()
        if runner != nil { stopRequested = true }
        resolveApproval(false)
        runner?.cancel()
        if runner == nil {
            // The Ask task clears `isBusy` itself once it has wound down.
            task?.cancel()
            if let last = messages.last, last.role == .assistant, last.isStreaming {
                updateMessage(last.id) { $0.isStreaming = false }
            }
            askToken = nil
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
        pendingQuestion = nil
        assistant.reset()
    }

    /// Human takeover: any manual input pauses a running agent immediately.
    private func handleHumanInput() {
        // While an approval is pending nothing is sent anyway; keep the question on screen.
        guard pendingApproval == nil, let runner, runner.isRunning, !runner.isPaused else { return }
        runner.pause(reason: "Paused – you took over. Resume when you're ready.")
    }

    private func currentSnapshot() async -> ScreenSnapshot? {
        guard let client = session.client else { return nil }
        return await RFBRemoteDesktop(client: client).snapshot()
    }
}
