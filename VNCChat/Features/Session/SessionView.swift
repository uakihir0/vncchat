import RFB
import SwiftData
import SwiftUI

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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            screen
            statusOverlay
        }
        .overlay(alignment: .top) {
            if showsControls {
                SessionToolbar(model: model, screen: screenController, onClose: close)
                    .padding(.top, 8)
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        #if os(iOS)
        .safeAreaInset(edge: .bottom) {
            if model.isConnected, !model.viewOnly, showsControls {
                KeyBar(model: model, controller: screenController)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #endif
        .animation(.smooth, value: showsControls)
        .animation(.smooth, value: model.phase)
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
        }
        .task {
            model.clipboardSyncEnabled = clipboardSync
            model.connect()
        }
        .onChange(of: clipboardSync) { model.clipboardSyncEnabled = clipboardSync }
        .onChange(of: model.phase) { _, phase in
            if phase == .connected { recordConnection() }
        }
        .onDisappear {
            saveThumbnail()
            model.disconnect()
        }
        #if os(iOS)
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(.hidden)
        #endif
        .navigationTitle(model.title)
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
            .ignoresSafeArea(edges: .bottom)
            .accessibilityLabel("Remote screen of \(model.title)")
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch model.phase {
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
    var onClose: () -> Void

    var body: some View {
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

                HStack(spacing: 8) {
                    Circle()
                        .fill(model.isConnected ? .green : .orange)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if model.isConnected {
                            Text("\(Int(model.framebufferSize.width))×\(Int(model.framebufferSize.height)) · \(Int(model.framesPerSecond)) fps")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)

                Spacer(minLength: 0)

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
                    Button { model.sendLocalClipboard() } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .help("Send clipboard to remote")
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh screen")
                }
                .buttonStyle(.glass)
                .disabled(!model.isConnected)
            }
        }
    }
}
