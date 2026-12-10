import SwiftUI

struct RootView: View {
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
    }

    /// `-OpenSession demo` opens the demo desktop at launch (used by UI tests and screenshots).
    private func openSessionFromLaunchArguments() {
        guard UserDefaults.standard.string(forKey: "OpenSession") == "demo" else { return }
        #if os(macOS)
        openWindow(value: SessionRequest.demo)
        #else
        presentedSession = .demo
        #endif
    }
}
