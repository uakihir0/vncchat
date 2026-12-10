import SwiftUI
import TipKit
#if canImport(GameController)
import GameController
#endif

/// First-session hint about controlling the remote computer.
struct ControlsTip: Tip {
    var title: Text { Text("Control the remote computer") }
    var message: Text? {
        #if os(iOS)
        Text("Tap to click, long-press for a right-click, drag with two fingers to scroll and pinch to zoom.")
        #else
        Text("Click, scroll and type as usual. Shortcuts go to the remote computer; ⇧⌘W disconnects.")
        #endif
    }
    var image: Image? { Image(systemName: "hand.tap") }
}

/// Points out the assistant once the user knows the basics (ordered after `ControlsTip`).
struct AssistantTip: Tip {
    var title: Text { Text("Let the assistant help") }
    var message: Text? {
        #if os(iOS)
        Text("Ask about what's on screen, or have the agent click and type for you. Touch the screen any time to take over.")
        #else
        Text("Ask about what's on screen, or have the agent click and type for you. Click or type any time to take over.")
        #endif
    }
    var image: Image? { Image(systemName: "sparkles") }
}

/// Reference of gestures and shortcuts, opened from the session toolbar.
struct GestureGuideView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    private var pointer: [Item] {
        #if os(iOS)
        [
            Item(symbol: "hand.tap", title: "Click", detail: "Tap. Tap twice quickly to double-click."),
            Item(symbol: "hand.tap.fill", title: "Right-click", detail: "Long-press, or tap with two fingers."),
            Item(symbol: "hand.draw", title: "Drag", detail: "Touch and move one finger."),
            Item(symbol: "arrow.up.and.down.and.arrow.left.and.right", title: "Scroll", detail: "Drag with two fingers. When zoomed in, this moves the view."),
            Item(symbol: "plus.magnifyingglass", title: "Zoom", detail: "Pinch. Double-tap with two fingers to fit the screen."),
            Item(symbol: "rectangle.and.hand.point.up.left", title: "Trackpad mode", detail: "Settings → Touch Mode moves the pointer relatively, like a laptop trackpad."),
        ]
        #else
        [
            Item(symbol: "cursorarrow.click", title: "Click and drag", detail: "Use the mouse or trackpad as usual. Control-click is a right-click."),
            Item(symbol: "arrow.up.and.down", title: "Scroll", detail: "Scroll as usual. When zoomed in, scrolling moves the view; hold ⌥ to scroll the remote."),
            Item(symbol: "plus.magnifyingglass", title: "Zoom", detail: "Pinch, or double-tap with two fingers."),
        ]
        #endif
    }

    private let keyboard: [Item] = [
        Item(symbol: "keyboard", title: "Typing", detail: "Keys go to the remote computer while the screen has focus."),
        Item(symbol: "command", title: "Shortcuts", detail: "⌘ shortcuts are sent to the remote. On the key bar, tap ⇧ ⌃ ⌥ ⌘ to hold them for the next key."),
        Item(symbol: "doc.on.clipboard", title: "Clipboard", detail: "Text copied remotely appears here automatically. Use Send Clipboard to paste local text remotely."),
    ]

    private let assistant: [Item] = [
        Item(symbol: "bubble.left.and.text.bubble.right", title: "Ask", detail: "Questions about the screen, answered on device."),
        Item(symbol: "cursorarrow.click.2", title: "Agent", detail: "Describe a task; the agent clicks and types for you and checks the result."),
        Item(symbol: "hand.raised", title: "Take over", detail: "Touch, click or type to pause the agent instantly. Risky actions always ask first."),
    ]

    var body: some View {
        NavigationStack {
            List {
                section("Pointer", pointer)
                section("Keyboard", keyboard)
                section("Assistant", assistant)
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Gestures & Shortcuts")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }

    private func section(_ title: String, _ items: [Item]) -> some View {
        Section(title) {
            ForEach(items) { item in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body.weight(.medium))
                        Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: item.symbol).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }
}

/// Whether a hardware keyboard is attached (the key bar is then hidden by default).
@MainActor
@Observable
final class HardwareKeyboardMonitor {
    /// One app-wide instance, so observers are registered exactly once.
    static let shared = HardwareKeyboardMonitor()

    private(set) var isConnected = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        #if os(iOS)
        isConnected = GCKeyboard.coalesced != nil
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isConnected = GCKeyboard.coalesced != nil }
            })
        }
        #else
        isConnected = true
        #endif
    }
}

/// Brief result of an agent run, shown over the screen while the panel is hidden.
struct AgentOutcomePill: View {
    let outcome: AssistantModel.Outcome
    var onOpen: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(outcome.succeeded ? .green : .orange)
                    Text(outcome.message)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityHint("Shows the assistant")
            Button(action: onDismiss) { Image(systemName: "xmark") }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 16)
    }
}
