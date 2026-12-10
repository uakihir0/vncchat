import SwiftData
import SwiftUI

/// Resolves a `SessionRequest` into a running session view.
struct SessionContainer: View {
    let request: SessionRequest
    var onClose: () -> Void = {}

    @Query private var profiles: [ConnectionProfile]
    @State private var model: SessionModel?

    var body: some View {
        Group {
            if let model {
                SessionView(model: model, onClose: onClose)
            } else if case .saved = request, profile == nil {
                ContentUnavailableView("Connection Not Found", systemImage: "questionmark.square.dashed",
                                       description: Text("This connection was deleted."))
            } else {
                ProgressView()
            }
        }
        .onAppear(perform: makeModelIfNeeded)
        .onChange(of: profiles.count) { makeModelIfNeeded() }
    }

    private var profile: ConnectionProfile? {
        guard case .saved(let id) = request else { return nil }
        return profiles.first { $0.id == id }
    }

    private func makeModelIfNeeded() {
        guard model == nil else { return }
        switch request {
        case .demo:
            model = SessionModel(connection: .demo)
        case .address(let host, let port, let username):
            model = SessionModel(connection: .adHoc(host: host, port: port, username: username))
        case .saved:
            if let profile { model = SessionModel(connection: ConnectionSnapshot(profile: profile)) }
        }
    }
}
