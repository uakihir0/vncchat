import CoreGraphics
import Foundation
import RFB

/// Runs the Observe → Reason → Act → Verify loop for one goal.
///
/// The model only proposes actions; this runner validates them, applies the `ActionPolicy`,
/// asks for approval, executes them and decides when to stop.
@MainActor
public final class AgentRunner {
    public struct Configuration: Sendable {
        public var maxSteps = 20
        public var maxDuration: Duration = .seconds(300)
        public var policy = ActionPolicy()
        public var platform = RemotePlatform.unknown
        /// Pause between highlighting a target and acting on it, so the user can follow along.
        public var actionPreview: Duration = .milliseconds(350)
        public var settleTimeout: Duration = .seconds(3)

        public init() {}
    }

    public enum Outcome: Sendable, Equatable {
        case completed(String)
        case needsInput(String)
        case stopped(String)
        case failed(String)
    }

    public enum Event: Sendable {
        case observing(step: Int)
        case thinking(step: Int)
        case decided(step: Int, decision: AgentDecision, summary: String, target: CGPoint?)
        case awaitingApproval(step: Int, summary: String, reason: String)
        case executed(ActionRecord)
        case rejected(step: Int, reason: String)
        case verifying
        case verified(GoalVerdict)
        case paused(String)
        case resumed
        case finished(Outcome)
    }

    public let desktop: any RemoteDesktop
    public let model: any AgentModel
    public var observer = ScreenObserver()
    public var configuration: Configuration

    /// Receives progress events on the main actor.
    public var onEvent: (Event) -> Void = { _ in }
    /// Asked before risky actions; return `true` to allow.
    public var approvalHandler: (_ summary: String, _ reason: String) async -> Bool = { _, _ in false }

    public private(set) var isRunning = false
    public private(set) var isPaused = false
    private var isCancelled = false
    private var pauseGeneration = 0

    public init(desktop: any RemoteDesktop, model: any AgentModel, configuration: Configuration = .init()) {
        self.desktop = desktop
        self.model = model
        self.configuration = configuration
    }

    // MARK: Control

    /// Stops after the current step; nothing more is sent to the remote computer.
    public func cancel() {
        isCancelled = true
        isPaused = false
    }

    /// Yields control to the user (human takeover). Pending decisions are discarded.
    public func pause(reason: String = "You took over.") {
        guard isRunning, !isPaused else { return }
        isPaused = true
        pauseGeneration += 1
        onEvent(.paused(reason))
    }

    /// Continues from a fresh observation.
    public func resume() {
        guard isRunning, isPaused else { return }
        isPaused = false
        onEvent(.resumed)
    }

    // MARK: Loop

    public func run(goal: String) async -> Outcome {
        guard !isRunning else { return .failed("The agent is already running.") }
        isRunning = true
        isCancelled = false
        isPaused = false
        defer { isRunning = false }
        let outcome = await loop(goal: goal)
        onEvent(.finished(outcome))
        return outcome
    }

    private func loop(goal: String) async -> Outcome {
        let clock = ContinuousClock()
        let deadline = clock.now + configuration.maxDuration
        var history: [ActionRecord] = []
        var feedback: String?
        var rejectedCompletions = 0
        var repeatedCount = 0
        /// The same rejected decision, again and again, means the model is stuck.
        var lastRejected: String?
        var rejectedStreak = 0
        func reject(_ step: Int, _ summary: String, reason: String) -> Outcome? {
            onEvent(.rejected(step: step, reason: reason))
            rejectedStreak = lastRejected == summary ? rejectedStreak + 1 : 1
            lastRejected = summary
            guard rejectedStreak >= 3 else { return nil }
            return .stopped("Stopped: “\(summary)” could not be carried out (\(reason)).")
        }
        var platform: RemotePlatform
        var previousObservation: ScreenObservation?
        var lastVerifiedFrame: Int?

        for step in 1...configuration.maxSteps {
            if let stop = await checkpoint() { return stop }
            guard clock.now < deadline else { return .stopped("Stopped after reaching the time limit.") }

            onEvent(.observing(step: step))
            guard let snapshot = await desktop.settledSnapshot(timeout: configuration.settleTimeout) else {
                return .failed("The remote screen is not available.")
            }
            let observation = await observer.observe(snapshot)
            platform = RemotePlatform.guess(from: observation, fallback: configuration.platform)
            // Describe what the previous action changed, so the model can check its own work.
            if let previous = previousObservation, !history.isEmpty {
                history[history.count - 1].outcome = Self.describeChange(from: previous, to: observation,
                                                                         changed: history[history.count - 1].screenChanged)
            }
            previousObservation = observation

            // Verify: after an action changed the screen, check whether the goal is already met.
            if let last = history.last, last.screenChanged, lastVerifiedFrame != snapshot.frameID {
                lastVerifiedFrame = snapshot.frameID
                onEvent(.verifying)
                do {
                    let verdict = try await model.verify(goal: goal, observation: observation)
                    onEvent(.verified(verdict))
                    if verdict.achieved { return .completed(verdict.evidence) }
                } catch {
                    onEvent(.verified(GoalVerdict(achieved: false, evidence: "verification failed: \(error.localizedDescription)")))
                }
                if let stop = await checkpoint() { return stop }
            }

            onEvent(.thinking(step: step))
            let generation = pauseGeneration
            var decision: AgentDecision
            do {
                decision = try await model.decide(DecisionRequest(
                    goal: goal, observation: observation, history: history, platform: platform,
                    step: step, maxSteps: configuration.maxSteps, feedback: feedback
                ))
            } catch {
                return .failed("The model could not decide: \(error.localizedDescription)")
            }
            feedback = nil
            // An unknown element ID next to usable coordinates: trust the coordinates.
            if let id = decision.elementID, observation.element(id) == nil, decision.x != nil, decision.y != nil {
                decision.elementID = nil
            }
            if let stop = await checkpoint() { return stop }
            // The user took over while the model was thinking: this decision is based on an old screen.
            if generation != pauseGeneration { continue }

            let summary = decision.summary(in: observation)
            let target = targetPoint(for: decision, in: observation)
            onEvent(.decided(step: step, decision: decision, summary: summary, target: target))

            switch decision.action {
            case .askUser:
                return .needsInput(decision.message ?? decision.thought)
            case .done:
                onEvent(.verifying)
                var finalObservation = observation
                if let latest = await desktop.settledSnapshot(timeout: configuration.settleTimeout) {
                    finalObservation = await observer.observe(latest)
                }
                let verdict: GoalVerdict
                do {
                    verdict = try await model.verify(goal: goal, observation: finalObservation)
                } catch {
                    // Without evidence the task is not considered complete.
                    verdict = GoalVerdict(achieved: false, evidence: "the result could not be checked (\(error.localizedDescription))")
                }
                if verdict.achieved {
                    return .completed(decision.message ?? verdict.evidence)
                }
                rejectedCompletions += 1
                if rejectedCompletions >= 2 {
                    return .stopped("I could not confirm the task is complete: \(verdict.evidence)")
                }
                feedback = "You said done, but the screen does not show it yet: \(verdict.evidence). Continue."
                onEvent(.rejected(step: step, reason: feedback!))
                continue
            default:
                break
            }

            // Validate before touching the remote computer.
            guard let action = makeAction(decision, observation: observation, platform: platform, feedback: &feedback) else {
                if let stop = reject(step, summary, reason: feedback ?? "invalid action") { return stop }
                continue
            }
            // Typing text a field already shows is a no-op; tell the model to move on.
            if decision.action == .typeText, let id = decision.elementID, let element = observation.element(id),
               let text = decision.text,
               element.text.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(text.trimmingCharacters(in: .whitespaces)) == .orderedSame {
                feedback = "The field already shows \"\(text)\", so it is filled in. Do the next part of the goal instead."
                if let stop = reject(step, summary, reason: feedback!) { return stop }
                continue
            }
            switch configuration.policy.evaluate(decision, observation: observation, goal: goal) {
            case .allow:
                break
            case .deny(let reason):
                feedback = "That action is not allowed: \(reason). Choose another way or ask the user."
                if let stop = reject(step, summary, reason: reason) { return stop }
                continue
            case .requireApproval(let reason):
                onEvent(.awaitingApproval(step: step, summary: summary, reason: reason))
                guard await approvalHandler(summary, reason) else {
                    return .stopped("Stopped: you declined “\(summary)”.")
                }
            }
            if let stop = await checkpoint() { return stop }
            if generation != pauseGeneration { continue }

            // Refuse to act if the resolution changed since the observation.
            if let current = await desktop.snapshot(), current.displayRevision != snapshot.displayRevision {
                feedback = "The screen resolution changed; look at the new screen before acting."
                onEvent(.rejected(step: step, reason: feedback!))
                continue
            }

            try? await Task.sleep(for: configuration.actionPreview)
            if case .wait = decision.action {
                try? await Task.sleep(for: .seconds(1.5))
            } else if let action {
                switch await perform(action, launchesApp: decision.action == .openApp, from: snapshot, generation: generation) {
                case .finished:
                    break
                case .interrupted:
                    // The user took over or stopped mid-sequence; look again before doing anything else.
                    if let stop = await checkpoint() { return stop }
                    continue
                case .launcherDidNotOpen:
                    feedback = "The app launcher did not open, so nothing was typed. Open the app another way, for example by clicking its icon."
                    if let stop = reject(step, summary, reason: feedback!) { return stop }
                    continue
                }
            }
            let after = await desktop.settledSnapshot(timeout: configuration.settleTimeout)
            // Compare pixels: retyping the same text produces frames but no visible change.
            let changed = after.map { !$0.hasSameContent(as: snapshot) } ?? false
            let record = ActionRecord(step: step, summary: summary,
                                      outcome: changed ? "the screen changed" : "the screen did not change",
                                      screenChanged: changed)
            history.append(record)
            onEvent(.executed(record))
            lastRejected = nil

            // Loop detection: the same ineffective action three times in a row.
            if !changed, let previous = history.dropLast().last, previous.summary == summary, !previous.screenChanged {
                repeatedCount += 1
                if repeatedCount >= 2 { return .stopped("Stopped: “\(summary)” keeps having no effect.") }
                feedback = "“\(summary)” did not change the screen again. Try something different."
            } else {
                repeatedCount = 0
                if !changed, decision.action != .wait {
                    feedback = "Your last action did not visibly change the screen."
                }
            }
        }
        return .stopped("Stopped after \(configuration.maxSteps) steps without finishing.")
    }

    /// Waits while paused; returns an outcome when cancelled.
    private func checkpoint() async -> Outcome? {
        while isPaused, !isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if isCancelled || Task.isCancelled { return .stopped("Stopped.") }
        return nil
    }

    /// Summarises the visible text difference between two observations.
    static func describeChange(from old: ScreenObservation, to new: ScreenObservation, changed: Bool) -> String {
        guard changed else { return "the screen did not change" }
        let before = Set(old.elements.map(\.text)), after = Set(new.elements.map(\.text))
        let appeared = new.elements.map(\.text).filter { !before.contains($0) }.prefix(4)
        let gone = old.elements.map(\.text).filter { !after.contains($0) }.prefix(4)
        var parts = ["the screen changed"]
        if !appeared.isEmpty { parts.append("new text: " + appeared.map { "\"\($0)\"" }.joined(separator: ", ")) }
        if !gone.isEmpty { parts.append("removed text: " + gone.map { "\"\($0)\"" }.joined(separator: ", ")) }
        return parts.joined(separator: "; ")
    }

    func targetPoint(for decision: AgentDecision, in observation: ScreenObservation) -> CGPoint? {
        if let id = decision.elementID, let element = observation.element(id) { return element.center }
        if let x = decision.x, let y = decision.y { return observation.pixelPoint(normalizedX: x, y: y) }
        return nil
    }

    /// Converts a decision into a concrete input action, or explains why it is invalid.
    /// Returns `.some(nil)` for actions that need no input (wait).
    func makeAction(
        _ decision: AgentDecision, observation: ScreenObservation, platform: RemotePlatform = .unknown,
        feedback: inout String?
    ) -> DesktopAction?? {
        let target = targetPoint(for: decision, in: observation)
        func requireTarget() -> CGPoint? {
            if target == nil {
                if let id = decision.elementID {
                    feedback = "Element [\(id)] does not exist. Use an id from the current element list."
                } else {
                    feedback = "\(decision.action.rawValue) needs an elementID or x/y between 0 and 1000."
                }
            }
            return target
        }
        switch decision.action {
        case .click, .doubleClick, .rightClick:
            guard let point = requireTarget() else { return nil }
            let button: MouseButton = decision.action == .rightClick ? .right : .left
            return .some(.click(point, button: button, count: decision.action == .doubleClick ? 2 : 1))
        case .typeText:
            guard let text = decision.text, !text.isEmpty else {
                feedback = "typeText needs the text to type."
                return nil
            }
            if let point = target {
                // Typing into a specific field replaces its contents.
                // ⌘A / Ctrl+A only when the platform is known; triple-click works almost everywhere.
                let selectAll: KeyChord? = switch platform {
                case .macOS: KeyChord(modifiers: [.command], keysym: UInt32(UInt8(ascii: "a")), keyName: "a")
                case .windows, .linux: KeyChord(modifiers: [.control], keysym: UInt32(UInt8(ascii: "a")), keyName: "a")
                case .unknown: nil
                }
                return .some(.fill(point, text: text, selectAll: selectAll))
            }
            return .some(.type(text))
        case .pressKeys:
            // Models often describe a whole sequence ("cmd+space, brave, return"); run it as described.
            guard let keys = decision.keys, let steps = KeyStep.parseSequence(keys) else {
                feedback = "pressKeys needs a key chord like cmd+space or return. To open an app use openApp; to type words use typeText."
                return nil
            }
            if steps.count == 1, case .chord(let chord) = steps[0] { return .some(.keys(chord)) }
            var actions: [DesktopAction] = []
            for step in steps {
                if !actions.isEmpty { actions.append(.pause(Self.sequencePause)) }
                switch step {
                case .chord(let chord): actions.append(.keys(chord))
                case .text(let text): actions.append(.type(text))
                }
            }
            return .some(.sequence(actions))
        case .openApp:
            guard let name = decision.appName else {
                feedback = "openApp needs the app name in text, for example \"Safari\"."
                return nil
            }
            return .some(Self.openAppAction(name, platform: platform))
        case .scroll:
            let point = target ?? CGPoint(x: observation.snapshot.width / 2, y: observation.snapshot.height / 2)
            let steps = max(-15, min(15, decision.scrollAmount ?? 3))
            return .some(.scroll(at: point, steps: steps == 0 ? 3 : steps))
        case .drag:
            guard let from = requireTarget() else { return nil }
            guard let toX = decision.toX, let toY = decision.toY,
                  let to = observation.pixelPoint(normalizedX: toX, y: toY) else {
                feedback = "drag needs toX and toY between 0 and 1000."
                return nil
            }
            return .some(.drag(from: from, to: to))
        case .wait:
            return .some(nil)
        case .done, .askUser:
            return nil
        }
    }

    enum PerformResult { case finished, interrupted, launcherDidNotOpen }

    /// Sends an action. Sequences go part by part, so a takeover or Stop in between sends nothing
    /// more; for `openApp` the launcher must visibly open before the app name is typed.
    func perform(_ action: DesktopAction, launchesApp: Bool, from before: ScreenSnapshot, generation: Int) async -> PerformResult {
        guard case .sequence(let parts) = action else {
            await desktop.perform(action)
            return .finished
        }
        var pressedLauncher = false
        var beforeLauncher = before
        for part in parts {
            if isCancelled || Task.isCancelled || generation != pauseGeneration { return .interrupted }
            if case .pause(let duration) = part {
                try? await Task.sleep(for: duration)
                continue
            }
            if launchesApp, pressedLauncher {
                // Typing into whatever has focus would be worse than not opening the app. A launcher
                // covers a visible area; a blinking caret or a ticking clock does not.
                guard let now = await desktop.snapshot(), now.changedFraction(from: beforeLauncher) >= Self.launcherMinimumChange else {
                    return .launcherDidNotOpen
                }
                pressedLauncher = false
            }
            if launchesApp, part == parts.first, let current = await desktop.snapshot() { beforeLauncher = current }
            await desktop.perform(part)
            if launchesApp, case .keys = part, part == parts.first { pressedLauncher = true }
        }
        return .finished
    }

    /// Share of the screen a launcher must change before the app name is typed.
    nonisolated static let launcherMinimumChange = 0.004

    /// Gap between the parts of a key sequence, so launchers and menus can open in between.
    static let sequencePause: Duration = .milliseconds(700)

    /// Opens an app through the system launcher: type its name and press Return.
    static func openAppAction(_ name: String, platform: RemotePlatform) -> DesktopAction {
        let returnKey = KeyChord(modifiers: [], keysym: KeySym.returnKey, keyName: NamedKey.returnKey.rawValue)
        let launcher: KeyChord = switch platform {
        // Spotlight. Also the best guess for an unknown system: Screen Sharing is the common server.
        case .macOS, .unknown: KeyChord(modifiers: [.command], keysym: KeySym.space, keyName: NamedKey.space.rawValue)
        // The Windows key opens Start; Super opens the launcher on most Linux desktops.
        case .windows, .linux: KeyChord(modifiers: [], keysym: KeySym.superLeft, keyName: "super")
        }
        return .sequence([
            .keys(launcher), .pause(.milliseconds(900)),
            .type(name), .pause(.milliseconds(1200)),
            .keys(returnKey),
        ])
    }
}
