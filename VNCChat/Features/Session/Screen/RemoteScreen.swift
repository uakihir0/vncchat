import RFB
import SwiftUI

/// Commands the SwiftUI layer can send to the platform screen view.
@MainActor
@Observable
final class RemoteScreenController {
    private(set) var resetZoomRequests = 0
    var softwareKeyboardVisible = false
    /// Framebuffer point the AI agent is acting on, if any.
    var agentHighlight: CGPoint?
    /// Where the remote screen is drawn in the screen view, including zoom and pan.
    var displayedRect: CGRect?

    func resetZoom() { resetZoomRequests += 1 }

    /// Reported by the screen view during layout; published on the next turn so SwiftUI isn't
    /// changed in the middle of an update.
    func setDisplayedRect(_ rect: CGRect) {
        Task { @MainActor in
            if self.displayedRect != rect { self.displayedRect = rect }
        }
    }
}

/// SwiftUI wrapper around the platform remote screen view.
@MainActor
struct RemoteScreen {
    let model: SessionModel
    let controller: RemoteScreenController
    // Passed explicitly so SwiftUI calls the update method whenever they change.
    var frame: CGImage?
    var frameSequence: Int
    var framebufferSize: CGSize
    var cursor: RemoteCursor?
    var keyboardVisible: Bool
    var highlight: CGPoint?
    var resetRequests: Int
    var touchMode: TouchInputMode
    var naturalScrolling: Bool
    var showsRemoteCursor: Bool

    @MainActor
    final class Coordinator: NSObject, RemoteScreenInputHandler {
        let model: SessionModel
        var lastResetRequest = 0
        var lastHighlight: CGPoint?
        var lastKeyboardVisible = false
        weak var controller: RemoteScreenController?
        init(model: SessionModel) { self.model = model }

        func screenPointer(_ point: CGPoint, buttons: PointerButtons) { model.userPointer(point, buttons: buttons) }
        func screenClick(_ point: CGPoint, button: PointerButtons) { model.userClick(point, button: button) }
        func screenScroll(_ point: CGPoint, vertical: Int, horizontal: Int) {
            model.userScroll(at: point, vertical: vertical, horizontal: horizontal)
        }
        func screenKey(_ keysym: UInt32, down: Bool) { model.userKey(keysym, down: down) }
        func screenType(_ text: String) { model.userType(text) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
}

#if os(iOS)
extension RemoteScreen: UIViewRepresentable {
    func makeUIView(context: Context) -> RemoteScreenUIView {
        let view = RemoteScreenUIView()
        view.inputHandler = context.coordinator
        view.onContentRectChange = { [weak controller] rect in controller?.setDisplayedRect(rect) }
        context.coordinator.controller = controller
        view.onSoftwareKeyboardDismissed = { [weak coordinator = context.coordinator] in
            guard let coordinator, coordinator.lastKeyboardVisible else { return }
            coordinator.lastKeyboardVisible = false
            coordinator.controller?.softwareKeyboardVisible = false
        }
        return view
    }

    func updateUIView(_ view: RemoteScreenUIView, context: Context) {
        view.touchMode = touchMode
        view.naturalScrolling = naturalScrolling
        view.showsRemoteCursor = showsRemoteCursor
        view.update(image: frame, framebufferSize: framebufferSize)
        view.update(cursor: cursor)
        if context.coordinator.lastKeyboardVisible != keyboardVisible {
            context.coordinator.lastKeyboardVisible = keyboardVisible
            view.setSoftwareKeyboardVisible(keyboardVisible)
        }
        sync(view, context.coordinator)
    }
}
#else
extension RemoteScreen: NSViewRepresentable {
    func makeNSView(context: Context) -> RemoteScreenNSView {
        let view = RemoteScreenNSView()
        view.inputHandler = context.coordinator
        view.onContentRectChange = { [weak controller] rect in controller?.setDisplayedRect(rect) }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: RemoteScreenNSView, context: Context) {
        view.naturalScrolling = naturalScrolling
        view.showsRemoteCursor = showsRemoteCursor
        view.update(image: frame, framebufferSize: framebufferSize)
        view.update(cursor: cursor)
        sync(view, context.coordinator)
    }
}
#endif

extension RemoteScreen {
    #if os(iOS)
    typealias PlatformScreenView = RemoteScreenUIView
    #else
    typealias PlatformScreenView = RemoteScreenNSView
    #endif

    private func sync(_ view: PlatformScreenView, _ coordinator: Coordinator) {
        if coordinator.lastResetRequest != resetRequests {
            coordinator.lastResetRequest = resetRequests
            view.resetZoom()
        }
        if coordinator.lastHighlight != highlight {
            coordinator.lastHighlight = highlight
            view.highlight(framebufferPoint: highlight)
        }
    }
}
