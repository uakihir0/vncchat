#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// Commands the screenshot tour sends to views (debug builds only).
enum TourCommand: Equatable {
    case showEditor, hideEditor
    case search(String)
    case showGuide, hideGuide
    case agent(String)
    case ask(String)
}

extension Notification.Name {
    static let tourCommand = Notification.Name("VNCChat.tourCommand")
    static let tourAgentFinished = Notification.Name("VNCChat.tourAgentFinished")
}

extension View {
    /// Reacts to screenshot tour commands.
    func onTourCommand(_ action: @escaping (TourCommand) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .tourCommand)) { note in
            if let command = note.object as? TourCommandBox { action(command.command) }
        }
    }
}

final class TourCommandBox: NSObject {
    let command: TourCommand
    init(_ command: TourCommand) { self.command = command }
}

/// Walks the Mac app through its main screens without touching the mouse or keyboard.
///
/// Launch with `-ScreenshotTour YES`: for every screen the app writes
/// `<name>.request` containing a window number, and waits until `Scripts/capture-mac-windows.sh`
/// (running `screencapture -l`) has produced `<name>.png`.
@MainActor
enum ScreenshotTour {
    /// The app is sandboxed, so requests live in its container's temporary directory:
    /// `~/Library/Containers/io.github.uakihir0.vncchat/Data/tmp/ScreenshotTour`.
    static var directory: URL? {
        guard UserDefaults.standard.bool(forKey: "ScreenshotTour") else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotTour")
    }

    static func run(openWindow: OpenWindowAction, openSettings: OpenSettingsAction) async {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prefix = UserDefaults.standard.string(forKey: "ScreenshotPrefix") ?? "mac"
        func send(_ command: TourCommand) {
            NotificationCenter.default.post(name: .tourCommand, object: TourCommandBox(command))
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func capture(_ name: String, window title: String) async {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) else { return }
            if UserDefaults.standard.bool(forKey: "ScreenshotTourStdout") {
                // For shells that can't reach the app container: the capturer reads requests from stdout.
                print("TOUR-CAPTURE \(prefix)-\(name) \(window.windowNumber)")
                fflush(stdout)
                await pause(2)
                return
            }
            let image = directory.appendingPathComponent("\(prefix)-\(name).png")
            try? FileManager.default.removeItem(at: image)
            let request = directory.appendingPathComponent("\(prefix)-\(name).request")
            try? "\(window.windowNumber)".write(to: request, atomically: true, encoding: .utf8)
            for _ in 0..<150 where !FileManager.default.fileExists(atPath: image.path) {
                await pause(0.2)
            }
        }
        /// Starts listening for the agent's completion; await the result after starting the run.
        func agentFinished(timeout: Double) -> Task<Void, Never> {
            let finished = NotificationCenter.default.notifications(named: .tourAgentFinished)
            let waiter = Task { for await _ in finished { return } }
            Task { try? await Task.sleep(for: .seconds(timeout)); waiter.cancel() }
            return waiter
        }

        await pause(2)
        await capture("01-library", window: "Connections")
        send(.showEditor); await pause(1.5)
        await capture("02-new-connection", window: "Connections")
        send(.hideEditor); await pause(1)
        openSettings(); await pause(1.5)
        await capture("03-settings", window: "Settings")
        NSApp.windows.first { $0.title.contains("Settings") }?.close()
        send(.search("192.168.1.20")); await pause(1.5)
        await capture("15-quick-connect", window: "Connections")
        send(.search(""))

        openWindow(value: SessionRequest.demo); await pause(4)
        await capture("05-assistant-agent", window: "VNCChat Demo")
        send(.showGuide); await pause(1.5)
        await capture("10-gestures", window: "VNCChat Demo")
        send(.hideGuide); await pause(1)
        // Listen before starting, so a fast run can't finish unnoticed.
        let agentDone = agentFinished(timeout: 150)
        send(.agent("Create an account named Alice with alice@example.com")); await pause(8)
        await capture("06-agent-running", window: "VNCChat Demo")
        await agentDone.value; await pause(2)
        await capture("07-agent-done", window: "VNCChat Demo")
        send(.ask("What's on this screen?")); await pause(20)
        await capture("08-ask", window: "VNCChat Demo")
        send(.ask("Open the Notes app")); await pause(1.5)
        await capture("16-ask-handoff", window: "VNCChat Demo")
        NSApp.windows.first { $0.title.contains("VNCChat Demo") }?.close()

        openWindow(value: SessionRequest.address(host: "127.0.0.1", port: 1, username: "")); await pause(5)
        await capture("11-connection-failed", window: "127.0.0.1")
        NSApp.windows.first { $0.title.contains("127.0.0.1") }?.close()
        openWindow(value: SessionRequest.address(host: "127.0.0.1", port: 5901, username: "")); await pause(4)
        await capture("12-sign-in", window: "127.0.0.1")

        try? "done".write(to: directory.appendingPathComponent("\(prefix).done"), atomically: true, encoding: .utf8)
        print("TOUR-DONE")
        fflush(stdout)
        NSApp.terminate(nil)
    }
}
#endif
