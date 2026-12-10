import SwiftUI

struct RootView: View {
    @MainActor private static var didHandleLaunchArguments = false

    @Environment(\.openWindow) private var openWindow
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var presentedSession: SessionRequest?
    /// A session requested by a `vnc://` link, waiting for the user's confirmation.
    @State private var linkRequest: SessionRequest?

    var body: some View {
        HomeView()
            .environment(\.openSession, OpenSessionAction { request, newWindow in
                #if os(macOS)
                openWindow(value: request)
                #else
                if newWindow {
                    openWindow(value: request)
                } else {
                    presentedSession = request
                }
                #endif
            })
            #if os(iOS)
            .fullScreenCover(item: $presentedSession) { request in
                SessionContainer(request: request) { presentedSession = nil }
            }
            #endif
            .onAppear(perform: openSessionFromLaunchArguments)
            #if DEBUG && os(macOS)
            .task {
                if ScreenshotTour.directory != nil, !Self.didHandleLaunchArguments {
                    Self.didHandleLaunchArguments = true
                    await ScreenshotTour.run(openWindow: openWindow, openSettings: openSettings)
                }
            }
            #endif
            .onOpenURL { url in
                // Never connect to a host from a link without asking: links can come from any web page.
                if let request = SessionRequest(link: url.absoluteString) { linkRequest = request }
            }
            .handlesExternalEvents(preferring: ["vnc"], allowing: ["*"])
            .confirmationDialog(
                "Connect to \(linkRequest?.displayName ?? "")?",
                isPresented: Binding(get: { linkRequest != nil }, set: { if !$0 { linkRequest = nil } }),
                titleVisibility: .visible
            ) {
                Button("Connect") {
                    if let request = linkRequest { open(request) }
                    linkRequest = nil
                }
                Button("Cancel", role: .cancel) { linkRequest = nil }
            } message: {
                Text(presentedSession == nil
                     ? "A link asked VNCChat to open a remote desktop. Only connect to computers you trust."
                     : "A link asked VNCChat to open a remote desktop. Your current session will end.")
            }
    }

    private func open(_ request: SessionRequest) {
        #if os(macOS)
        openWindow(value: request)
        #else
        presentedSession = request
        #endif
    }

    /// `-OpenSession demo` or `-OpenSession vnc://host:port` opens a session at launch
    /// (used by UI tests, screenshots and multi-display simulators).
    private func openSessionFromLaunchArguments() {
        guard !Self.didHandleLaunchArguments,
              let link = UserDefaults.standard.string(forKey: "OpenSession"),
              let request = SessionRequest(link: link) else { return }
        Self.didHandleLaunchArguments = true
        open(request)
    }
}
