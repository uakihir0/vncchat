import SwiftUI

struct RootView: View {
    @MainActor private static var didHandleLaunchArguments = false

    @Environment(\.openWindow) private var openWindow
    @State private var presentedSession: SessionRequest?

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
            .onOpenURL { url in
                if let request = SessionRequest(link: url.absoluteString) { open(request) }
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
