import SwiftUI

/// Timeline of an agent run with live status and controls.
struct AgentRunCard: View {
    @Bindable var run: AgentRunState
    let assistant: AssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !run.steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(run.steps) { step in
                        StepRow(step: step)
                    }
                }
            }
            result
            if assistant.activeRun === run, !run.status.isFinished {
                controls
            } else {
                finishedActions
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .animation(.smooth, value: run.steps)
        .animation(.smooth, value: run.status)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: !run.status.isFinished)
            Text(run.statusText)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if let finished = run.finishedAt {
                Text(Duration.seconds(finished.timeIntervalSince(run.startedAt)).formatted(.units(allowed: [.seconds, .minutes], width: .abbreviated)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else if !run.status.isFinished {
                ProgressView().controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var result: some View {
        switch run.status {
        case .completed(let message), .needsInput(let message), .stopped(let message), .failed(let message):
            if !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .textSelection(.enabled)
            }
        default:
            // Driven by the pending request itself, so the card disappears as soon as it is answered.
            if assistant.activeRun === run, let pending = assistant.pendingApproval {
                ApprovalCard(summary: pending.summary, reason: pending.reason) { allowed in
                    assistant.resolveApproval(allowed)
                }
            }
        }
    }

    @ViewBuilder
    private var finishedActions: some View {
        switch run.status {
        case .needsInput:
            if assistant.pendingQuestion?.goal == run.goal {
                Label("Reply below to continue", systemImage: "arrowshape.turn.up.left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .stopped, .failed:
            Button { assistant.retry(run) } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.glass)
            .font(.callout)
            .disabled(assistant.isBusy || !assistant.session.isConnected)
        default:
            EmptyView()
        }
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if assistant.isAgentPaused {
                    Button { assistant.resumeAgent() } label: {
                        Label("Resume", systemImage: "play.fill")
                    }
                    .buttonStyle(.glassProminent)
                } else {
                    Button { assistant.pauseAgent() } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }
                    .buttonStyle(.glass)
                }
                Button(role: .destructive) { assistant.stop() } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.escape, modifiers: [])
            }
            .font(.callout.weight(.medium))
        }
    }

    private var icon: String {
        switch run.status {
        case .completed: "checkmark.seal.fill"
        case .needsInput: "questionmark.bubble.fill"
        case .stopped: "stop.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .paused: "hand.raised.fill"
        case .awaitingApproval: "hand.raised.fill"
        default: "sparkles"
        }
    }

    private var tint: Color {
        switch run.status {
        case .completed: .green
        case .needsInput, .awaitingApproval, .paused: .orange
        case .stopped, .failed: .red
        default: .secondary
        }
    }
}

private struct StepRow: View {
    let step: AgentRunState.Step

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                switch step.state {
                case .running:
                    ProgressView().controlSize(.mini)
                case .done(let changed):
                    Image(systemName: changed ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(changed ? .green : .secondary)
                case .rejected:
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.summary)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                if case .rejected(let reason) = step.state {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if !step.thought.isEmpty {
                    Text(step.thought)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Asks the user before a risky action runs.
struct ApprovalCard: View {
    let summary: String
    let reason: String
    let onDecision: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Allow this action?")
            } icon: {
                Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
            }
            .font(.subheadline.weight(.semibold))
            Text(summary).font(.callout.weight(.medium))
            Text(reason).font(.caption).foregroundStyle(.secondary)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Don't Allow", role: .cancel) { onDecision(false) }
                        .buttonStyle(.glass)
                    Button("Allow") { onDecision(true) }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(12)
        .background(.orange.opacity(0.08), in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.orange.opacity(0.3), lineWidth: 1)
        }
    }
}
