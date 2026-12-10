import CoreGraphics
import Foundation
import FoundationModels

/// Conversational Q&A about the remote screen, streaming its answers.
@MainActor
public final class ScreenAssistant {
    public var choice: AssistantModelChoice {
        didSet { if oldValue != choice { reset() } }
    }
    private var session: LanguageModelSession?
    public var imageMaxDimension = 1280

    public init(choice: AssistantModelChoice = .onDevice) {
        self.choice = choice
    }

    /// Forgets the conversation.
    public func reset() {
        session = nil
    }

    /// Answers `message`, optionally looking at the current screen. Yields the growing answer text.
    public func respond(to message: String, observation: ScreenObservation?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    try await self.stream(message, observation: observation, into: continuation, retry: true)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func stream(
        _ message: String,
        observation: ScreenObservation?,
        into continuation: AsyncThrowingStream<String, Error>.Continuation,
        retry: Bool,
        includeImage: Bool = true
    ) async throws {
        let session = self.session ?? choice.makeSession(instructions: AgentPrompts.assistantInstructions)
        self.session = session
        let image = includeImage ? observation.map { $0.snapshot.image.downscaled(maxDimension: imageMaxDimension) } : nil
        let screenText = observation.map { "Text recognised on the remote screen (positions on a 0-1000 grid):\n\($0.elementList(limit: 70))" }
        do {
            let stream = session.streamResponse {
                message
                if let screenText { screenText }
                if let image { Attachment(image).label("screen") }
            }
            for try await partial in stream {
                continuation.yield(partial.content)
            }
        } catch where retry && AgentPrompts.isContextOverflow(error) {
            // Start a fresh conversation and try once more with just this message.
            self.session = nil
            try await self.stream(message, observation: observation, into: continuation, retry: false, includeImage: includeImage)
        } catch where image != nil && AgentPrompts.isGuardrailViolation(error) {
            // Screenshots occasionally trip the guardrails; answer from the recognised text instead.
            self.session = nil
            try await self.stream(message, observation: observation, into: continuation, retry: retry, includeImage: false)
        }
    }
}
