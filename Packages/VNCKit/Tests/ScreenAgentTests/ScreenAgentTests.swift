import CoreGraphics
import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer
@testable import ScreenAgent

@Suite struct KeyChordTests {
    @Test func parsesChords() throws {
        let spotlight = try #require(KeyChord(parsing: "cmd+space"))
        #expect(spotlight.modifiers == [.command])
        #expect(spotlight.keysym == KeySym.space)
        let goTo = try #require(KeyChord(parsing: "Cmd + Shift + G"))
        #expect(goTo.modifiers == [.command, .shift])
        #expect(goTo.keysym == UInt32(UInt8(ascii: "g")))
        #expect(KeyChord(parsing: "return")?.keysym == KeySym.returnKey)
        #expect(KeyChord(parsing: "ctrl-c")?.description == "control+c")
        #expect(KeyChord(parsing: "hyper+x") == nil)
        #expect(KeyChord(parsing: "") == nil)
    }

    @Test func parsesLenientKeySequences() throws {
        let spotlight = try #require(KeyChord(parsing: "cmd+space"))
        let returnKey = try #require(KeyChord(parsing: "return"))
        #expect(KeyStep.parseSequence("cmd+space, brave, return") == [.chord(spotlight), .text("brave"), .chord(returnKey)])
        #expect(KeyStep.parseSequence("cmd+space then \"Brave Browser\"") == [.chord(spotlight), .text("Brave Browser")])
        // A comma after "+" is the key itself.
        #expect(KeyStep.parseSequence("cmd+,") == [.chord(try #require(KeyChord(parsing: "cmd+,")))])
        #expect(KeyStep.parseSequence(" ;, ") == nil)
        #expect(KeyStep.parseSequence(",") == [.chord(try #require(KeyChord(parsing: ",")))])
        // Nothing is typed unless the parts around it are real chords.
        for keys in ["win", "brave", "fn+f11", "cmd+tab x2", "cmd+space, fn+f11"] {
            #expect(KeyStep.parseSequence(keys) == nil, "\(keys)")
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ObservationTests {
    @Test func recognisesDemoDesktopText() async throws {
        let harness = try await DemoAgentHarness.start()
        let snapshot = try #require(await harness.desktop.snapshot())
        let observation = await ScreenObserver().observe(snapshot)
        let texts = observation.elements.map(\.text)
        #expect(texts.contains("Create Account"))
        #expect(texts.contains { $0.contains("Subscribe to newsletter") })
        #expect(texts.contains("Your full name"))
        // Element centres land on the real controls.
        let create = try #require(observation.elementID(containing: "Create Account").flatMap(observation.element))
        #expect(harness.session.desktop.createButton.contains(create.center))
        await harness.stop()
    }

    @Test func convertsNormalisedCoordinates() async throws {
        let harness = try await DemoAgentHarness.start()
        let observation = await ScreenObserver().observe(try #require(await harness.desktop.snapshot()))
        #expect(observation.pixelPoint(normalizedX: 0, y: 0) == .zero)
        #expect(observation.pixelPoint(normalizedX: 1000, y: 1000) == CGPoint(x: 1279, y: 799))
        #expect(observation.pixelPoint(normalizedX: 1001, y: 0) == nil)
        let n = observation.normalized(CGPoint(x: 1279, y: 799))
        #expect(n.x == 1000 && n.y == 1000)
        await harness.stop()
    }
}

@Suite(.timeLimit(.minutes(1))) struct ActionPolicyTests {
    func observation(_ texts: [String]) async throws -> ScreenObservation {
        let harness = try await DemoAgentHarness.start()
        defer { Task { await harness.stop() } }
        let snapshot = try #require(await harness.desktop.snapshot())
        let elements = texts.enumerated().map {
            ScreenElement(id: $0.offset + 1, text: $0.element, frame: CGRect(x: 10, y: 10 + $0.offset * 30, width: 80, height: 20), confidence: 1)
        }
        return ScreenObservation(snapshot: snapshot, elements: elements)
    }

    @Test func allowsOrdinaryClicks() async throws {
        let obs = try await observation(["Open", "Cancel"])
        #expect(ActionPolicy().evaluate(.init(action: .click, elementID: 1), observation: obs) == .allow)
    }

    @Test func asksBeforeDestructiveClicks() async throws {
        let obs = try await observation(["Move to Trash", "Delete Account", "購入する"])
        for id in 1...3 {
            if case .requireApproval = ActionPolicy().evaluate(.init(action: .click, elementID: id), observation: obs) {} else {
                Issue.record("element \(id) should need approval")
            }
        }
    }

    @Test func blocksInventedPasswords() async throws {
        let obs = try await observation(["Password", "Sign In"])
        let typing = AgentDecision(action: .typeText, text: "hunter22")
        #expect(ActionPolicy().evaluate(typing, observation: obs, goal: "sign in") != .allow)
        if case .deny = ActionPolicy().evaluate(typing, observation: obs, goal: "sign in") {} else { Issue.record("should deny") }
        if case .requireApproval = ActionPolicy().evaluate(typing, observation: obs, goal: "sign in with password hunter22") {} else {
            Issue.record("user-supplied text should need approval")
        }
    }

    @Test func asksBeforeDestructiveShortcutsInAnyOrder() async throws {
        let obs = try await observation(["Finder"])
        for keys in ["cmd+q", "Command+Q", "cmd+backspace", "shift+cmd+backspace", "alt+f4"] {
            if case .requireApproval = ActionPolicy().evaluate(.init(action: .pressKeys, keys: keys), observation: obs) {} else {
                Issue.record("\(keys) should need approval")
            }
        }
        #expect(ActionPolicy().evaluate(.init(action: .pressKeys, keys: "cmd+space"), observation: obs) == .allow)
        // Hiding a destructive chord inside a sequence still needs approval.
        if case .requireApproval = ActionPolicy().evaluate(.init(action: .pressKeys, keys: "cmd+space, cmd+q"), observation: obs) {} else {
            Issue.record("a sequence with cmd+q should need approval")
        }
        #expect(ActionPolicy().evaluate(.init(action: .openApp, text: "Brave Browser"), observation: obs) == .allow)
    }

    @Test func checksRiskyTargetsClickedByCoordinates() async throws {
        let obs = try await observation(["Open", "Delete Account"])
        // Element 2 sits at (10, 40)-(90, 60) in pixels; click its centre via the 0-1000 grid.
        let p = obs.normalized(CGPoint(x: 50, y: 50))
        if case .requireApproval = ActionPolicy().evaluate(.init(action: .click, x: p.x, y: p.y), observation: obs) {} else {
            Issue.record("coordinate click on Delete should need approval")
        }
        if case .requireApproval = ActionPolicy().evaluate(.init(action: .rightClick, elementID: 2), observation: obs) {} else {
            Issue.record("right click on Delete should need approval")
        }
    }

    @Test func passwordsNeedAnExplicitHandOver() async throws {
        let obs = try await observation(["User name", "Password"])
        if case .deny = ActionPolicy().evaluate(.init(action: .typeText, text: "admin"), observation: obs, goal: "log in as admin") {} else {
            Issue.record("a user name in the goal is not a password hand-over")
        }
        if case .deny = ActionPolicy().evaluate(.init(action: .pressKeys, keys: "x"), observation: obs) {} else {
            Issue.record("single characters must not bypass the guard")
        }
        #expect(ActionPolicy().evaluate(.init(action: .pressKeys, keys: "return"), observation: obs) == .allow)
        if case .deny = ActionPolicy().evaluate(.init(action: .openApp, text: "hunter22"), observation: obs) {} else {
            Issue.record("openApp types its text too and must not bypass the guard")
        }
        if case .deny = ActionPolicy().evaluate(.init(action: .pressKeys, keys: "cmd+a, hunter22"), observation: obs) {} else {
            Issue.record("text inside a key sequence must not bypass the guard")
        }
    }

    @Test func rejectsUnknownElements() async throws {
        let obs = try await observation(["Open"])
        if case .deny = ActionPolicy().evaluate(.init(action: .click, elementID: 42), observation: obs) {} else { Issue.record("should deny") }
    }

    @Test func confirmEveryActionMode() async throws {
        let obs = try await observation(["Open"])
        if case .requireApproval = ActionPolicy(confirmEveryAction: true).evaluate(.init(action: .click, elementID: 1), observation: obs) {} else {
            Issue.record("should ask")
        }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct AgentRunnerTests {
    /// A scripted "sign up" plan that looks up element IDs on the live screen, like a real model would.
    static let signUpScript: @Sendable (DecisionRequest) -> AgentDecision = { request in
        let obs = request.observation
        switch request.history.count {
        case 0: return AgentDecision(action: .click, thought: "Focus the name field", elementID: obs.elementID(containing: "Your full name"))
        case 1: return AgentDecision(action: .typeText, thought: "Enter the name", text: "Alice")
        case 2: return AgentDecision(action: .click, thought: "Submit", elementID: obs.elementID(containing: "Create Account"))
        default: return AgentDecision(action: .done, thought: "Account created", message: "Signed up as Alice.")
        }
    }

    @Test func completesMultiStepTaskOnDemoDesktop() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: Self.signUpScript) { obs in
            GoalVerdict(achieved: obs.fullText.contains("Welcome, Alice"), evidence: "welcome message")
        }
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        let log = EventLog()
        runner.onEvent = { log.events.append($0) }
        let outcome = await runner.run(goal: "Create an account named Alice")
        #expect(outcome == .completed("welcome message"))
        #expect(log.executed == ["Click \"Your full name\"", "Type \"Alice\"", "Click \"Create Account\""])
        let state = await harness.session.desktopState()
        #expect(state.accountCreated && state.name == "Alice")
        await harness.stop()
    }

    @Test func rejectsUnverifiedCompletion() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: { _ in AgentDecision(action: .done, message: "Done!") }) { _ in
            GoalVerdict(achieved: false, evidence: "no welcome message")
        }
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        let outcome = await runner.run(goal: "Create an account")
        guard case .stopped(let message) = outcome else { Issue.record("expected stop, got \(outcome)"); return }
        #expect(message.contains("no welcome message"))
        await harness.stop()
    }

    @Test func verifierErrorsAreNotSuccess() async throws {
        struct FailingVerifier: AgentModel {
            func decide(_ request: DecisionRequest) async throws -> AgentDecision { AgentDecision(action: .done, message: "Done") }
            func verify(goal: String, observation: ScreenObservation) async throws -> GoalVerdict { throw CancellationError() }
        }
        let harness = try await DemoAgentHarness.start()
        let runner = AgentRunner(desktop: harness.desktop, model: FailingVerifier(), configuration: .fast)
        guard case .stopped = await runner.run(goal: "Anything") else { Issue.record("expected stop"); return }
        await harness.stop()
    }

    @Test func fillsFieldsWithTripleClickOnUnknownPlatforms() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: { request in
            let obs = request.observation
            switch request.history.count {
            case 0: return AgentDecision(action: .typeText, elementID: obs.elementID(containing: "Your full name"), text: "Bob")
            case 1: return AgentDecision(action: .typeText, elementID: obs.elementID(containing: "Bob"), text: "Alice")
            default: return AgentDecision(action: .askUser, message: "check")
            }
        })
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        _ = await runner.run(goal: "Replace the name")
        #expect(await harness.session.desktopState().name == "Alice")
        await harness.stop()
    }

    @Test func feedsBackInvalidElements() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: { request in
            request.feedback == nil
                ? AgentDecision(action: .click, elementID: 999)
                : AgentDecision(action: .askUser, message: request.feedback)
        })
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        let outcome = await runner.run(goal: "Click something")
        guard case .needsInput(let message) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(message.contains("999"))
        await harness.stop()
    }

    @Test func stopsWhenAnActionKeepsFailing() async throws {
        let harness = try await DemoAgentHarness.start()
        // Clicking the empty wallpaper never changes anything.
        let model = ScriptedModel(script: { _ in AgentDecision(action: .click, x: 50, y: 500) })
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        let outcome = await runner.run(goal: "Do something impossible")
        guard case .stopped(let message) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(message.contains("no effect"))
        await harness.stop()
    }

    @Test func declinedApprovalStopsTheRun() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: { req in AgentDecision(action: .click, elementID: req.observation.elementID(containing: "Cancel")) })
        var configuration = AgentRunner.Configuration.fast
        configuration.policy = ActionPolicy(confirmEveryAction: true)
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: configuration)
        var asked = 0
        runner.approvalHandler = { _, _ in asked += 1; return false }
        let outcome = await runner.run(goal: "Clear the form")
        #expect(asked == 1)
        guard case .stopped = outcome else { Issue.record("got \(outcome)"); return }
        #expect(await harness.session.desktopState().status == nil)
        await harness.stop()
    }

    @Test func humanTakeoverPausesUntilResumed() async throws {
        let harness = try await DemoAgentHarness.start()
        let runner = AgentRunner(desktop: harness.desktop, model: ScriptedModel(script: Self.signUpScript) { obs in
            GoalVerdict(achieved: obs.fullText.contains("Welcome"), evidence: "")
        }, configuration: .fast)
        let log = EventLog()
        runner.onEvent = { event in
            log.events.append(event)
            // The user grabs control right after the first action.
            if case .executed(let record) = event, record.step == 1 { runner.pause() }
        }
        let task = Task { await runner.run(goal: "Sign up as Alice") }
        try await Task.sleep(for: .seconds(2))
        #expect(runner.isPaused)
        #expect(log.executed.count == 1)
        runner.resume()
        let outcome = await task.value
        guard case .completed = outcome else { Issue.record("got \(outcome)"); return }
        #expect(log.events.contains { if case .paused = $0 { true } else { false } })
        await harness.stop()
    }

    @Test func runsKeySequencesAndOpensApps() async throws {
        let harness = try await DemoAgentHarness.start()
        let runner = AgentRunner(desktop: harness.desktop, model: ScriptedModel(script: { _ in AgentDecision(action: .wait) }))
        let observation = await ScreenObserver().observe(try #require(await harness.desktop.snapshot()))
        let spotlight = try #require(KeyChord(parsing: "cmd+space"))
        var feedback: String?
        let sequence = runner.makeAction(.init(action: .pressKeys, keys: "cmd+space, brave"), observation: observation, feedback: &feedback)
        #expect(sequence == .some(.sequence([.keys(spotlight), .pause(AgentRunner.sequencePause), .type("brave")])))
        #expect(feedback == nil)

        let open = runner.makeAction(.init(action: .openApp, text: "Brave Browser"), observation: observation, platform: .macOS, feedback: &feedback)
        guard case .sequence(let steps)?? = open else { Issue.record("got \(String(describing: open))"); return }
        #expect(steps.first == .keys(spotlight))
        #expect(steps.contains(.type("Brave Browser")))
        #expect(steps.last == .keys(try #require(KeyChord(parsing: "return"))))
        let windows = runner.makeAction(.init(action: .openApp, text: "Edge"), observation: observation, platform: .windows, feedback: &feedback)
        guard case .sequence(let windowsSteps)?? = windows, case .keys(let start) = windowsSteps.first else { Issue.record("got \(String(describing: windows))"); return }
        #expect(start.keysym == KeySym.superLeft && start.modifiers.isEmpty)

        #expect(runner.makeAction(.init(action: .openApp), observation: observation, feedback: &feedback) == nil)
        #expect(feedback?.contains("app name") == true)
        // The name may come in `message`; the summary shows it either way.
        let fromMessage = AgentDecision(action: .openApp, message: "Terminal")
        #expect(fromMessage.summary(in: observation) == "Open \"Terminal\"")
        guard case .sequence(let messageSteps)?? = runner.makeAction(fromMessage, observation: observation, feedback: &feedback) else {
            Issue.record("openApp with a message should work"); return
        }
        #expect(messageSteps.contains(.type("Terminal")))
        await harness.stop()
    }

    @Test func openAppTypesNothingWhenTheLauncherDoesNotOpen() async throws {
        let harness = try await DemoAgentHarness.start()
        let desktop = RecordingDesktop(harness.desktop)
        // The demo desktop has no launcher: cmd+space changes nothing.
        let model = ScriptedModel(script: { request in
            request.feedback == nil ? AgentDecision(action: .openApp, text: "Notes") : AgentDecision(action: .askUser, message: request.feedback)
        })
        let runner = AgentRunner(desktop: desktop, model: model, configuration: .fast)
        let outcome = await runner.run(goal: "Open Notes")
        #expect(desktop.actions == [.keys(try #require(KeyChord(parsing: "cmd+space")))])
        guard case .needsInput(let message) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(message.contains("launcher did not open"))
        await harness.stop()
    }

    @Test func stopInTheMiddleOfASequenceSendsNothingMore() async throws {
        let harness = try await DemoAgentHarness.start()
        let desktop = RecordingDesktop(harness.desktop)
        let runner = AgentRunner(desktop: desktop, model: ScriptedModel(script: { _ in
            AgentDecision(action: .pressKeys, keys: "cmd+a, hello, return")
        }), configuration: .fast)
        desktop.afterPerform = { _ in await MainActor.run { runner.cancel() } }
        let outcome = await runner.run(goal: "Type hello")
        #expect(outcome == .stopped("Stopped."))
        #expect(desktop.actions == [.keys(try #require(KeyChord(parsing: "cmd+a")))])
        await harness.stop()
    }

    @Test func stopsWhenTheModelRepeatsAnInvalidAction() async throws {
        let harness = try await DemoAgentHarness.start()
        let model = ScriptedModel(script: { _ in AgentDecision(action: .pressKeys, keys: "fn+f11") })
        let runner = AgentRunner(desktop: harness.desktop, model: model, configuration: .fast)
        let log = EventLog()
        runner.onEvent = { log.events.append($0) }
        let outcome = await runner.run(goal: "Open Brave")
        guard case .stopped(let message) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(message.contains("could not be carried out"))
        #expect(log.rejections.count == 3)
        await harness.stop()
    }

    @Test func cancelStopsImmediately() async throws {
        let harness = try await DemoAgentHarness.start()
        let runner = AgentRunner(desktop: harness.desktop, model: ScriptedModel(script: { _ in AgentDecision(action: .wait) }), configuration: .fast)
        let task = Task { await runner.run(goal: "Wait forever") }
        try await Task.sleep(for: .milliseconds(300))
        runner.cancel()
        #expect(await task.value == .stopped("Stopped."))
        await harness.stop()
    }
}

/// Exercises the real on-device model. Run with `VNCCHAT_LIVE_MODEL=1 swift test --filter LiveModel`.
@MainActor
@Suite(.timeLimit(.minutes(5)), .enabled(if: ProcessInfo.processInfo.environment["VNCCHAT_LIVE_MODEL"] == "1"))
struct LiveModelTests {
    @Test func onDeviceModelSignsUpOnDemoDesktop() async throws {
        try #require(AssistantModelChoice.onDevice.availability.isAvailable)
        let harness = try await DemoAgentHarness.start()
        var configuration = AgentRunner.Configuration()
        configuration.maxSteps = 12
        let runner = AgentRunner(desktop: harness.desktop, model: FoundationModelAgent(), configuration: configuration)
        runner.approvalHandler = { _, _ in true }
        runner.onEvent = { event in
            switch event {
            case .decided(let step, let decision, let summary, _): print("step \(step): \(summary) — \(decision.thought)")
            case .rejected(_, let reason): print("rejected: \(reason)")
            case .verified(let verdict): print("verified: \(verdict.achieved) – \(verdict.evidence)")
            case .finished(let outcome): print("finished: \(outcome)")
            default: break
            }
        }
        let start = Date()
        let outcome = await runner.run(goal: "Create an account with the name Alice and the email alice@example.com.")
        print("took \(Date().timeIntervalSince(start))s")
        let state = await harness.session.desktopState()
        print("state: \(state)")
        #expect(state.accountCreated)
        #expect(state.name == "Alice")
        guard case .completed = outcome else { Issue.record("outcome: \(outcome)"); return }
        await harness.stop()
    }

    @Test func assistantDescribesTheScreen() async throws {
        try #require(AssistantModelChoice.onDevice.availability.isAvailable)
        let harness = try await DemoAgentHarness.start()
        let observation = await ScreenObserver().observe(try #require(await harness.desktop.snapshot()))
        var answer = ""
        for try await partial in ScreenAssistant().respond(to: "What is on this screen? Answer in one sentence.", observation: observation) {
            answer = partial
        }
        print("assistant: \(answer)")
        #expect(!answer.isEmpty)
        await harness.stop()
    }
}

@Suite struct TaskIntentTests {
    @Test func recognisesRequestsToOperateTheComputer() {
        for message in [
            "Brave を起動して、Google ニュースとかで何か新しいニュースを検索して教えてください。",
            "メモアプリを開いてください", "このフォームに名前を入力して", "Open Safari", "Please click Create Account",
            "Can you launch the Notes app?", "search for today's news",
        ] {
            #expect(TaskIntent.looksLikeTask(message), "\(message)")
        }
    }

    @Test func leavesQuestionsInAskMode() {
        for message in [
            "What's on this screen?", "How do I open Notes?", "Summarize the open window", "開いているウィンドウは何？",
            "ここには何て書いてある？", "このボタンを押してもいい？", "画面に何が表示されていますか",
            "ウィンドウが開いてないのはなぜ？", "ファイルを削除してしまったけど復元できる？", "Search results show what?",
        ] {
            #expect(!TaskIntent.looksLikeTask(message), "\(message)")
        }
    }

    @Test func spotsRepliesThatPointToAgentMode() {
        #expect(TaskIntent.suggestsAgentMode("Switch to Agent mode and I can do it for you."))
        #expect(TaskIntent.suggestsAgentMode("エージェントモードに切り替えてください。"))
        #expect(!TaskIntent.suggestsAgentMode("The window shows a sign-up form."))
        #expect(!TaskIntent.suggestsAgentMode("Ask mode answers questions; Agent mode operates the computer."))
    }
}

@Suite struct SnapshotChangeTests {
    static func snapshot(frameID: Int, filled rect: CGRect?) -> ScreenSnapshot {
        let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 1600,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        if let rect {
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(rect)
        }
        return ScreenSnapshot(image: ctx.makeImage()!, frameID: frameID, displayRevision: 0)
    }

    @Test func tellsALauncherFromABlinkingCaret() {
        let base = Self.snapshot(frameID: 1, filled: nil)
        let caret = Self.snapshot(frameID: 2, filled: CGRect(x: 100, y: 100, width: 2, height: 16))
        let launcher = Self.snapshot(frameID: 3, filled: CGRect(x: 100, y: 40, width: 200, height: 30))
        #expect(base.changedFraction(from: base) == 0)
        #expect(caret.changedFraction(from: base) < AgentRunner.launcherMinimumChange)
        #expect(launcher.changedFraction(from: base) > AgentRunner.launcherMinimumChange)
    }
}
