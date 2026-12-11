import ScreenAgent
import SwiftUI
import VoiceInput

/// The AI assistant panel: conversation, agent timelines and the composer.
struct ChatPanel: View {
    @Bindable var assistant: AssistantModel
    var onClose: (() -> Void)?

    @FocusState private var composerFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if let reason = assistant.availability.reason, !assistant.availability.isAvailable {
                ContentUnavailableView("Assistant Unavailable", systemImage: "sparkles.slash", description: Text(reason))
                    .frame(maxHeight: .infinity)
            } else {
                conversation
                composer
            }
        }
        .background(.clear)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.body)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Assistant")
                        .font(.headline)
                        .lineLimit(1)
                    Text(assistant.modelChoice == .onDevice ? "Apple Intelligence · On device" : "Apple Intelligence · Private Cloud Compute")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Menu {
                    Button("Clear Conversation", systemImage: "trash") { assistant.clearConversation() }
                        .disabled(assistant.isBusy)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("More")
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Close assistant")
                }
            }
            Picker("Mode", selection: $assistant.mode) {
                ForEach(AssistantModel.Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Assistant mode")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if assistant.messages.isEmpty {
                        suggestions
                    }
                    ForEach(assistant.messages) { message in
                        MessageView(message: message, assistant: assistant)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: assistant.messages.count) { withAnimation { proxy.scrollTo("bottom") } }
            .onChange(of: assistant.messages.last?.text) { proxy.scrollTo("bottom") }
            .onChange(of: assistant.activeRun?.steps.count) { withAnimation { proxy.scrollTo("bottom") } }
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(assistant.mode == .ask ? "Ask about the remote screen" : "Tell the agent what to do")
                .font(.headline)
            Text(assistant.mode == .ask
                 ? "The assistant looks at the current screen and answers on device."
                 : "The agent sees the screen, then clicks and types for you. Touch the screen any time to take over.")
                .font(.callout)
                .foregroundStyle(.secondary)
            let items: [(String, AssistantModel.Mode)] = assistant.mode == .ask
                ? [("What's on this screen?", .ask), ("Summarize the open window", .ask), ("How do I continue from here?", .ask)]
                : assistant.session.connection.isDemo
                    ? [("Create an account named Alice with alice@example.com", .agent), ("Subscribe to the newsletter", .agent), ("Open the Notes app", .agent)]
                    : [("Open the Notes app", .agent), ("Fill in this form with my details", .agent), ("Close the frontmost window", .agent)]
            FlowLayout(spacing: 8) {
                ForEach(items, id: \.0) { item in
                    Button { assistant.send(suggestion: item.0, mode: item.1) } label: {
                        Text(item.0).multilineTextAlignment(.leading)
                    }
                        .buttonStyle(.glass)
                        .font(.callout)
                        .disabled(!assistant.session.isConnected)
                }
            }
        }
        .padding(.top, 12)
    }

    // MARK: Composer

    private var placeholder: String {
        if assistant.mode == .agent, assistant.pendingQuestion != nil { return "Answer the agent…" }
        return assistant.mode == .ask ? "Ask about the screen…" : "Describe a task…"
    }

    @ViewBuilder
    private var dictationStatus: some View {
        let dictation = assistant.dictation
        switch dictation.state {
        case .idle, .finishing:
            EmptyView()
        case .preparing(let message):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
        case .listening:
            HStack(spacing: 10) {
                LevelMeter(level: dictation.level)
                Text(dictation.transcript.isEmpty ? "Listening… speak now" : "Listening…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { assistant.cancelDictation() }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 18)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Listening")
        }
    }

    private var micButton: some View {
        let dictation = assistant.dictation
        return Button { assistant.toggleDictation() } label: {
            Group {
                switch dictation.state {
                case .preparing, .finishing:
                    ProgressView().controlSize(.small)
                case .listening:
                    Image(systemName: "stop.fill")
                        .foregroundStyle(Color.accentColor)
                        .symbolEffect(.pulse, options: .repeating)
                case .idle:
                    Image(systemName: "mic")
                }
            }
        }
        .buttonStyle(ComposerButtonStyle(enabled: assistant.session.isConnected && !assistant.isBusy))
        .disabled(!assistant.session.isConnected || assistant.isBusy)
        .keyboardShortcut("d", modifiers: [.command, .shift])
        .help("Dictate (⇧⌘D)")
        .accessibilityLabel(dictation.isActive ? "Stop dictation" : "Dictate")
    }

    private var composer: some View {
        VStack(spacing: 6) {
            dictationStatus
            composerRow
        }
        .animation(.smooth, value: assistant.dictation.state)
    }

    private var composerRow: some View {
        GlassEffectContainer(spacing: 10) {
            // Every control in the row shares one height (`ComposerButtonStyle.size`).
            HStack(alignment: .center, spacing: 8) {
                if assistant.mode == .ask {
                    Button { assistant.includeScreen.toggle() } label: {
                        Image(systemName: assistant.includeScreen ? "eye.fill" : "eye.slash")
                    }
                    .buttonStyle(ComposerButtonStyle())
                    .help(assistant.includeScreen ? "The current screen is attached" : "The screen is not attached")
                    .accessibilityLabel(assistant.includeScreen ? "Screen attached" : "Screen not attached")
                }
                // Single line on purpose: Return then commits IME composition (Japanese, Chinese…)
                // before it submits, so half-converted text is never sent.
                TextField(placeholder, text: $assistant.draft)
                .textFieldStyle(.plain)
                .focused($composerFocused)
                // Read-only while dictating, so typing can't be overwritten by the transcript.
                .disabled(assistant.dictation.isActive)
                .submitLabel(.send)
                .onSubmit { assistant.send() }
                .padding(.horizontal, 16)
                .frame(height: ComposerButtonStyle.size)
                .glassEffect(.regular.interactive(), in: .capsule)
                micButton
                if assistant.isBusy {
                    Button { assistant.stop() } label: {
                        Image(systemName: "stop.fill").foregroundStyle(.red)
                    }
                    .buttonStyle(ComposerButtonStyle())
                    .accessibilityLabel("Stop")
                } else {
                    Button { assistant.send() } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(ComposerButtonStyle(prominent: true, enabled: assistant.canSend))
                    .disabled(!assistant.canSend)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .accessibilityLabel("Send")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let assistant: AssistantModel

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 18))
                    if message.includedScreen {
                        Label("Screen attached", systemImage: "rectangle.dashed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .assistant:
            HStack {
                Group {
                    if message.text.isEmpty, message.isStreaming {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Looking at the screen…").foregroundStyle(.secondary)
                        }
                    } else {
                        Text(LocalizedStringKey(message.text))
                            .textSelection(.enabled)
                            .foregroundStyle(message.isError ? .red : .primary)
                    }
                }
                .padding(.vertical, 4)
                Spacer(minLength: 40)
            }
        case .agent:
            if let run = message.run {
                AgentRunCard(run: run, assistant: assistant)
            }
        case .handoff:
            HandoffCard(message: message, assistant: assistant)
        case .notice:
            Text(message.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Offers to run an Ask-mode request with the agent, which can click and type.
private struct HandoffCard: View {
    let message: ChatMessage
    let assistant: AssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.isOffer ? "Want the agent to do this?" : "This looks like a task for the agent")
                        .font(.subheadline.weight(.semibold))
                    Text("Ask mode only answers questions about the screen. In Agent mode the assistant clicks and types for you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "cursorarrow.click.2")
                    .foregroundStyle(Color.accentColor)
            }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button { assistant.runInAgentMode(message) } label: {
                        Label("Run in Agent Mode", systemImage: "sparkles")
                    }
                    .buttonStyle(.glassProminent)
                    if !message.isOffer {
                        Button("Answer Here") { assistant.answerInAskMode(message) }
                            .buttonStyle(.glass)
                    }
                }
            }
            .disabled(assistant.isBusy || !assistant.session.isConnected)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// Wrapping horizontal layout for suggestion chips. Chips wider than the row are limited to it.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func sizes(_ subviews: Subviews, maxWidth: CGFloat) -> [CGSize] {
        subviews.map { subview in
            let natural = subview.sizeThatFits(.unspecified)
            guard natural.width > maxWidth else { return natural }
            return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for size in sizes(subviews, maxWidth: width) {
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for (subview, size) in zip(subviews, sizes(subviews, maxWidth: bounds.width)) {
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Five bars that follow the microphone level.
private struct LevelMeter: View {
    let level: Float

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                let weight: [Double] = [0.5, 0.8, 1, 0.8, 0.5]
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 4 + 14 * CGFloat(Double(level) * weight[index]))
            }
        }
        .frame(height: 18)
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// Round composer control whose height matches the text field exactly.
struct ComposerButtonStyle: ButtonStyle {
    /// Height of every control in the composer row.
    static let size: CGFloat = 40
    var prominent = false
    /// Passed explicitly as well: on macOS the style doesn't always see `.disabled`.
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        ComposerButton(configuration: configuration, prominent: prominent, enabled: enabled)
    }

    private struct ComposerButton: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let enabled: Bool
        @Environment(\.isEnabled) private var environmentEnabled
        private var isEnabled: Bool { enabled && environmentEnabled }

        var body: some View {
            // Dim the glyph and fill themselves: glass ignores an outer opacity.
            configuration.label
                .font(.body.weight(prominent ? .semibold : .regular))
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .opacity(isEnabled ? 1 : 0.35)
                .frame(width: ComposerButtonStyle.size, height: ComposerButtonStyle.size)
                .background {
                    if prominent {
                        Circle().fill(isEnabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                    }
                }
                .glassEffect(.regular.interactive(isEnabled), in: .circle)
                .contentShape(.circle)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }
}
