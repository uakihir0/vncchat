import ScreenAgent
import SwiftUI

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
                    Button(item.0) { assistant.send(suggestion: item.0, mode: item.1) }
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

    private var composer: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                if assistant.mode == .ask {
                    Button { assistant.includeScreen.toggle() } label: {
                        Image(systemName: assistant.includeScreen ? "eye.fill" : "eye.slash")
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help(assistant.includeScreen ? "The current screen is attached" : "The screen is not attached")
                    .accessibilityLabel(assistant.includeScreen ? "Screen attached" : "Screen not attached")
                }
                TextField(placeholder, text: $assistant.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .focused($composerFocused)
                .submitLabel(.send)
                .onSubmit { assistant.send() }
                // Return sends; Shift-Return adds a new line.
                .onKeyPress(.return, phases: .down) { press in
                    guard !press.modifiers.contains(.shift) else { return .ignored }
                    assistant.send()
                    return .handled
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                if assistant.isBusy {
                    Button { assistant.stop() } label: {
                        Image(systemName: "stop.fill").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Stop")
                } else {
                    Button { assistant.send() } label: {
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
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
        case .notice:
            Text(message.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Wrapping horizontal layout for suggestion chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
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
