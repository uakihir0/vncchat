import RFB
import SwiftData
import SwiftUI
import TipKit

/// Full-screen remote desktop with floating Liquid Glass controls.
struct SessionView: View {
    @Bindable var model: SessionModel
    var onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.clipboardSync) private var clipboardSync = true
    @AppStorage(SettingsKey.touchMode) private var touchMode = TouchInputMode.direct.rawValue
    @AppStorage(SettingsKey.naturalScrolling) private var naturalScrolling = true
    @AppStorage(SettingsKey.showRemoteCursor) private var showRemoteCursor = true
    @State private var showsControls = true
    @State private var screenController = RemoteScreenController()

    @AppStorage(SettingsKey.sessionLayout) private var layoutPreference = SessionLayoutPreference.automatic.rawValue
    @AppStorage(SettingsKey.aiUsePrivateCloud) private var usePrivateCloud = false
    @AppStorage(SettingsKey.aiConfirmActions) private var confirmActions = false
    @AppStorage(SettingsKey.aiMaxSteps) private var maxSteps = 20
    @AppStorage(SettingsKey.aiIncludeScreen) private var includeScreen = true
    @SceneStorage("session.paneRatio") private var paneRatio = 0.62
    /// Phones keep the screen small (it is wide and short) and give the assistant more room.
    @SceneStorage("session.paneRatio.compact") private var compactPaneRatio = 0.42
    @State private var showsAssistant = true
    @State private var assistant: AssistantModel?
    @State private var containerSize: CGSize = .zero
    @State private var isHalfFolded = false
    @State private var didApplyInitialLayout = false
    @State private var showsGestureGuide = false
    private let hardwareKeyboard = HardwareKeyboardMonitor.shared
    @AppStorage(SettingsKey.keyBarWithHardwareKeyboard) private var keyBarWithHardwareKeyboard = false

    var body: some View {
        SessionSplitView(layout: effectiveLayout, showsAssistant: showsAssistant,
                         ratio: Platform.isPhone ? $compactPaneRatio : $paneRatio) {
            screenArea
        } assistant: {
            if let assistant {
                ChatPanel(assistant: assistant) { showsAssistant = false }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            containerSize = size
            // Small screens start with the assistant tucked away; large ones (iPad, unfolded Duo) show it.
            if !didApplyInitialLayout, size.width > 0 {
                didApplyInitialLayout = true
                if layout == .overlay { showsAssistant = false }
            }
        }
        .trackHalfFold($isHalfFolded)
        .animation(.smooth, value: layout)
        .animation(.smooth, value: showsAssistant)
        #if os(macOS)
        .overlay(alignment: .trailing) {
            if layout == .overlay, showsAssistant, let assistant {
                ChatPanel(assistant: assistant) { showsAssistant = false }
                    .frame(width: 380)
                    .frame(maxHeight: .infinity)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                    .padding(16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        #endif
        .onAppear(perform: makeAssistant)
        #if DEBUG && os(macOS)
        .onTourCommand { command in
            switch command {
            case .showGuide: showsGestureGuide = true
            case .hideGuide: showsGestureGuide = false
            case .agent(let goal): assistant?.send(suggestion: goal, mode: .agent)
            case .ask(let question): assistant?.send(suggestion: question, mode: .ask)
            default: break
            }
        }
        #endif
        .onChange(of: usePrivateCloud) { applyAssistantSettings() }
        .onChange(of: confirmActions) { applyAssistantSettings() }
        .onChange(of: maxSteps) { applyAssistantSettings() }
        .onChange(of: includeScreen) { assistant?.includeScreen = includeScreen }
        .onChange(of: layout) { _, newLayout in
            // Folding a phone back to its compact screen hides the panel instead of covering the desktop.
            if newLayout == .overlay, Platform.isPhone { showsAssistant = false }
        }
        .task {
            model.clipboardSyncEnabled = clipboardSync
            model.connect()
        }
        .onChange(of: clipboardSync) { model.clipboardSyncEnabled = clipboardSync }
        .onChange(of: model.phase) { _, phase in
            if phase == .connected { recordConnection() }
            if phase != .connected { assistant?.stop() }
        }
        .onDisappear {
            assistant?.stop()
            saveThumbnail()
            model.disconnect()
        }
        #if os(iOS)
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(.hidden)
        #endif
        .navigationTitle(model.title)
    }

    #if os(iOS)
    static let bottomStripHeight: CGFloat = 48
    #else
    static let bottomStripHeight: CGFloat = 52
    #endif

    private var layout: ResolvedSessionLayout {
        ResolvedSessionLayout.resolve(
            SessionLayoutPreference(rawValue: layoutPreference) ?? .automatic,
            size: containerSize, halfFolded: isHalfFolded
        )
    }

    /// On iOS the assistant never floats over the remote screen: in full-screen layout it docks
    /// below the screen when shown, so nothing shows through or around it.
    private var effectiveLayout: ResolvedSessionLayout {
        #if os(iOS)
        if layout == .overlay, showsAssistant, assistant != nil, model.isConnected { return .stacked }
        #endif
        return layout
    }

    private var screenArea: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            screen
            statusOverlay
        }
        // Controls live in their own safe-area strips: SwiftUI views overlaid on the UIKit
        // screen view would lose their touches to its gesture recognizers.
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsControls {
                SessionToolbar(
                    model: model, screen: screenController,
                    showsAssistant: $showsAssistant, layoutPreference: $layoutPreference,
                    onShowGuide: { showsGestureGuide = true },
                    onClose: close
                )
                .padding(.top, 8)
                .padding(.bottom, 6)
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // A fixed-height strip, so the remote screen keeps its size when the agent pill
            // replaces the key bar while the agent works.
            if model.isConnected {
                ZStack {
                    if let assistant, assistant.isAgentRunning {
                        AgentActivityPill(assistant: assistant) { showsAssistant = true }
                            .transition(.opacity)
                    } else if let assistant, let outcome = assistant.recentOutcome, !showsAssistant {
                        AgentOutcomePill(outcome: outcome) {
                            showsAssistant = true
                            assistant.dismissOutcome()
                        } onDismiss: {
                            assistant.dismissOutcome()
                        }
                        .transition(.opacity)
                    } else {
                        #if os(iOS)
                        if !model.viewOnly, showsControls, !hardwareKeyboard.isConnected || keyBarWithHardwareKeyboard {
                            KeyBar(model: model, controller: screenController)
                                .transition(.opacity)
                        }
                        #endif
                    }
                }
                .frame(height: Self.bottomStripHeight)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
        }
        .animation(.smooth, value: showsControls)
        .animation(.smooth, value: model.phase)
        .animation(.smooth, value: assistant?.isAgentRunning)
        // The remote screen always sits on black, so its chrome always uses the dark appearance.
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showsGestureGuide) {
            GestureGuideView()
                .opaqueSheetBackground()
        }
        .sheet(isPresented: needsCredentials) {
            CredentialsSheet(
                serverName: model.connection.name,
                message: credentialsMessage,
                canSave: model.connection.id != nil,
                initialUsername: model.currentUsername,
                onSubmit: { username, password, save in
                    if save { profile?.username = username }
                    model.retry(username: username, password: password, save: save)
                },
                onCancel: close
            )
            .interactiveDismissDisabled()
            .opaqueSheetBackground()
        }
    }

    private func makeAssistant() {
        guard assistant == nil else { return }
        assistant = AssistantModel(session: model, screen: screenController)
        assistant?.includeScreen = includeScreen
        applyAssistantSettings()
    }

    private func applyAssistantSettings() {
        guard let assistant else { return }
        assistant.modelChoice = usePrivateCloud ? .privateCloud : .onDevice
        assistant.confirmEveryAction = confirmActions
        assistant.maxSteps = maxSteps
    }

    @ViewBuilder
    private var screen: some View {
        if model.frame != nil {
            RemoteScreen(
                model: model,
                controller: screenController,
                frame: model.frame,
                frameSequence: model.frameSequence,
                framebufferSize: model.framebufferSize,
                cursor: model.remoteCursor,
                keyboardVisible: screenController.softwareKeyboardVisible,
                highlight: screenController.agentHighlight,
                resetRequests: screenController.resetZoomRequests,
                touchMode: TouchInputMode(rawValue: touchMode) ?? .direct,
                naturalScrolling: naturalScrolling,
                showsRemoteCursor: showRemoteCursor
            )
            .accessibilityLabel("Remote screen of \(model.title)")
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch model.phase {
        case .reconnecting(let attempt, let total):
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("Connection lost")
                    .font(.headline)
                Text("Reconnecting… (\(attempt) of \(total))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Stop", action: close)
                    .buttonStyle(.glass)
            }
            .padding(28)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
        case .idle, .connecting:
            VStack(spacing: 16) {
                ProgressView()
                    .controlSize(.large)
                Text("Connecting to \(model.connection.name)…")
                    .font(.headline)
            }
            .padding(32)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
        case .failed(let message):
            statusCard(
                symbol: "exclamationmark.triangle.fill", tint: .orange,
                title: "Connection Failed", message: message
            )
        case .disconnected:
            statusCard(
                symbol: "powerplug.portrait", tint: .secondary,
                title: "Disconnected", message: "The session has ended."
            )
        case .connected, .needsCredentials:
            EmptyView()
        }
    }

    private func statusCard(symbol: String, tint: Color, title: String, message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(tint)
            Text(title).font(.title3.bold())
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button("Close", action: close)
                        .buttonStyle(.glass)
                    Button("Reconnect") { model.retry() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding()
    }

    private var needsCredentials: Binding<Bool> {
        Binding(
            get: { if case .needsCredentials = model.phase { true } else { false } },
            set: { _ in }
        )
    }

    private var credentialsMessage: String? {
        if case .needsCredentials(let message) = model.phase { message } else { nil }
    }

    private func close() {
        saveThumbnail()
        model.disconnect()
        onClose()
    }

    private var profile: ConnectionProfile? {
        guard let id = model.connection.id else { return nil }
        var descriptor = FetchDescriptor<ConnectionProfile>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func recordConnection() {
        profile?.lastConnectedAt = Date()
    }

    private func saveThumbnail() {
        guard let profile, let data = model.thumbnailData() else { return }
        profile.thumbnail = data
    }
}

/// Floating glass control strip shown above the remote screen.
struct SessionToolbar: View {
    @Bindable var model: SessionModel
    @Bindable var screen: RemoteScreenController
    @Binding var showsAssistant: Bool
    @Binding var layoutPreference: String
    var onShowGuide: () -> Void = {}
    var onClose: () -> Void

    /// Shows the controls tip first, then the assistant tip.
    @State private var tips = TipGroup(.ordered) {
        ControlsTip()
        AssistantTip()
    }

    var body: some View {
        // Wide screens show every control; narrow ones fold the secondary controls into a menu.
        ViewThatFits(in: .horizontal) {
            toolbar(compact: false)
            toolbar(compact: true)
        }
    }

    private func toolbar(compact: Bool) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .help("Disconnect (⇧⌘W)")
                .accessibilityLabel("Disconnect")

                statusPill(compact: compact)

                Spacer(minLength: 0)

                if compact {
                    Menu {
                        secondaryActions
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("More")
                } else {
                    HStack(spacing: 4) {
                        Button { model.viewOnly.toggle() } label: {
                            Image(systemName: model.viewOnly ? "eye" : "cursorarrow.rays")
                        }
                        .help(model.viewOnly ? "View only – tap to allow control" : "Controlling – tap for view only")
                        .accessibilityLabel(model.viewOnly ? "View only" : "Control enabled")
                        Button { screen.resetZoom() } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                        }
                        .help("Fit to window")
                        .accessibilityLabel("Fit to window")
                        Button { model.sendLocalClipboard() } label: {
                            Image(systemName: "doc.on.clipboard")
                        }
                        .help("Send clipboard to remote")
                        .accessibilityLabel("Send clipboard")
                        Button { model.refresh() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Refresh screen")
                        .accessibilityLabel("Refresh screen")
                    }
                    .buttonStyle(.glass)
                    .disabled(!model.isConnected)

                    Menu {
                        layoutPicker
                    } label: {
                        Image(systemName: (SessionLayoutPreference(rawValue: layoutPreference) ?? .automatic).symbol)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .help("Layout")
                    .accessibilityLabel("Layout")

                    Button(action: onShowGuide) {
                        Image(systemName: "questionmark").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help("Gestures & Shortcuts")
                    .accessibilityLabel("Gestures and shortcuts")
                }

                Button { showsAssistant.toggle() } label: {
                    Label("Assistant", systemImage: "sparkles")
                        .labelStyle(.iconOnly)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.glass)
                .foregroundStyle(showsAssistant ? Color.accentColor : Color.secondary)
                .accessibilityValue(showsAssistant ? "Shown" : "Hidden")
                .popoverTip(tips.currentTip as? AssistantTip, arrowEdge: .top)
                .keyboardShortcut("j", modifiers: [.command])
                .help("Show or hide the assistant (⌘J)")
            }
        }
    }

    private func statusPill(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isConnected ? .green : .orange)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if model.isConnected, !compact {
                    Text("\(Int(model.framebufferSize.width))×\(Int(model.framebufferSize.height)) · \(Int(model.framesPerSecond)) fps")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: !compact, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .popoverTip(tips.currentTip as? ControlsTip, arrowEdge: .top)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        Group {
            Button { model.viewOnly.toggle() } label: {
                Label(model.viewOnly ? "Allow Control" : "View Only", systemImage: model.viewOnly ? "cursorarrow.rays" : "eye")
            }
            Button { screen.resetZoom() } label: {
                Label("Fit to Screen", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            Button { model.sendLocalClipboard() } label: {
                Label("Send Clipboard", systemImage: "doc.on.clipboard")
            }
            Button { model.refresh() } label: {
                Label("Refresh Screen", systemImage: "arrow.clockwise")
            }
        }
        .disabled(!model.isConnected)
        Divider()
        Menu {
            layoutPicker
        } label: {
            Label("Layout", systemImage: "rectangle.3.group")
        }
        Button(action: onShowGuide) {
            Label("Gestures & Shortcuts", systemImage: "questionmark.circle")
        }
    }

    private var layoutPicker: some View {
        Picker("Layout", selection: $layoutPreference) {
            ForEach(SessionLayoutPreference.allCases) { option in
                Label(option.title, systemImage: option.symbol).tag(option.rawValue)
            }
        }
    }
}

/// Floating status shown on the remote screen while the agent works.
struct AgentActivityPill: View {
    let assistant: AssistantModel
    var onShowAssistant: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onShowAssistant) {
                    HStack(spacing: 8) {
                        Image(systemName: assistant.isAgentPaused ? "hand.raised.fill" : "sparkles")
                            .symbolEffect(.pulse, isActive: !assistant.isAgentPaused)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(assistant.isAgentPaused ? "Agent paused" : (assistant.activeRun?.statusText ?? "Agent working"))
                                .font(.subheadline.weight(.semibold))
                            Text(assistant.isAgentPaused ? "Resume when you're ready" : "Touch the screen to take over")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                if assistant.isAgentPaused {
                    Button { assistant.resumeAgent() } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Resume agent")
                }
                Button { assistant.stop() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Stop agent")
            }
        }
    }
}
