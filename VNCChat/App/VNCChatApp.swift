import SwiftData
import SwiftUI
import TipKit

@main
struct VNCChatApp: App {
    let container: ModelContainer
    @AppStorage(SettingsKey.appearance) private var appearance = AppAppearance.system.rawValue

    private var colorScheme: ColorScheme? { AppAppearance(rawValue: appearance)?.colorScheme }

    init() {
        do {
            container = try ModelContainer(for: ConnectionProfile.self)
        } catch {
            fatalError("Could not open the connection store: \(error)")
        }
        // `-HideTips YES` keeps UI tests and screenshots free of popovers.
        if UserDefaults.standard.bool(forKey: "HideTips") { Tips.hideAllTipsForTesting() }
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(colorScheme)
        }
        .modelContainer(container)
        #if os(macOS)
        .defaultSize(width: 1100, height: 720)
        #endif

        WindowGroup("Session", id: "session", for: SessionRequest.self) { $request in
            if let request {
                SessionWindow(request: request)
                    .preferredColorScheme(colorScheme)
            }
        }
        .modelContainer(container)
        // `vnc://` links are handled by the main window, which asks before connecting.
        .handlesExternalEvents(matching: [])
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .preferredColorScheme(colorScheme)
        }
        #endif
    }
}

/// A session hosted in its own window (macOS, and iPad when requested).
struct SessionWindow: View {
    let request: SessionRequest
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        SessionContainer(request: request) {
            dismissWindow()
        }
    }
}
