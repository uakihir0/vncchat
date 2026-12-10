import SwiftUI

/// Opens a remote session either in place or in a new window.
struct OpenSessionAction {
    var handler: @MainActor (SessionRequest, _ newWindow: Bool) -> Void

    @MainActor
    func callAsFunction(_ request: SessionRequest, newWindow: Bool = false) {
        handler(request, newWindow)
    }
}

extension EnvironmentValues {
    @Entry var openSession = OpenSessionAction { _, _ in }
}
