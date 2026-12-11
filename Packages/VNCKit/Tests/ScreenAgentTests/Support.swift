import CoreGraphics
import Foundation
import Testing
@testable import RFB
@testable import RFBDemoServer
@testable import ScreenAgent

/// A demo desktop session the agent can drive.
struct DemoAgentHarness {
    let client: RFBClient
    let session: RFBServerSession
    let desktop: RFBRemoteDesktop

    static func start() async throws -> DemoAgentHarness {
        let (transport, session) = DemoServer.makeLocalTransport()
        let client = RFBClient(transport: transport)
        try await client.connect()
        // Wait for the first frame.
        for await _ in client.frames { break }
        return DemoAgentHarness(client: client, session: session, desktop: RFBRemoteDesktop(client: client))
    }

    func stop() async {
        await client.disconnect()
    }
}

/// Model whose decisions come from a closure (deterministic tests without AI).
struct ScriptedModel: AgentModel {
    let script: @Sendable (DecisionRequest) -> AgentDecision
    var verdict: @Sendable (ScreenObservation) -> GoalVerdict = { _ in GoalVerdict(achieved: false, evidence: "not yet") }

    func decide(_ request: DecisionRequest) async throws -> AgentDecision { script(request) }
    func verify(goal: String, observation: ScreenObservation) async throws -> GoalVerdict { verdict(observation) }
}

extension ScreenObservation {
    func elementID(containing text: String) -> Int? {
        elements.first { $0.text.localizedCaseInsensitiveContains(text) }?.id
    }
}

/// Collects runner events.
@MainActor
final class EventLog {
    var events: [AgentRunner.Event] = []
    var executed: [String] { events.compactMap { if case .executed(let r) = $0 { r.summary } else { nil } } }
    var rejections: [String] { events.compactMap { if case .rejected(_, let reason) = $0 { reason } else { nil } } }
}

extension AgentRunner.Configuration {
    static var fast: Self {
        var c = Self()
        c.actionPreview = .zero
        c.settleTimeout = .seconds(1)
        return c
    }
}

/// Records every action before passing it on to the wrapped desktop.
final class RecordingDesktop: RemoteDesktop, @unchecked Sendable {
    let base: any RemoteDesktop
    private let lock = NSLock()
    private var recorded: [DesktopAction] = []
    /// Runs after each action, e.g. to stop the runner mid-sequence.
    var afterPerform: (@Sendable (DesktopAction) async -> Void)?

    init(_ base: any RemoteDesktop) { self.base = base }

    var actions: [DesktopAction] { lock.withLock { recorded } }

    func snapshot() async -> ScreenSnapshot? { await base.snapshot() }
    func perform(_ action: DesktopAction) async {
        lock.withLock { recorded.append(action) }
        await base.perform(action)
        await afterPerform?(action)
    }
}
