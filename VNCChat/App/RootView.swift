import SwiftUI

struct RootView: View {
    var body: some View {
        ContentUnavailableView(
            "VNCChat",
            systemImage: "display",
            description: Text("Remote desktop with an on-device AI copilot.")
        )
    }
}

#Preview {
    RootView()
}
