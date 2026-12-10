import SwiftUI

/// Quiet, neutral visual language: warm paper in light mode, graphite in dark mode,
/// one muted ink-blue accent, and colour used only where it carries meaning.
enum Theme {
    /// Desaturated tones for tagging connections.
    static let palette: [(name: String, color: Color)] = [
        ("Slate", Color(red: 0.42, green: 0.49, blue: 0.58)),
        ("Sage", Color(red: 0.47, green: 0.56, blue: 0.48)),
        ("Clay", Color(red: 0.66, green: 0.50, blue: 0.42)),
        ("Sand", Color(red: 0.66, green: 0.60, blue: 0.47)),
        ("Plum", Color(red: 0.55, green: 0.47, blue: 0.56)),
        ("Stone", Color(red: 0.52, green: 0.52, blue: 0.50)),
    ]

    static func profileColor(_ index: Int) -> Color {
        palette[((index % palette.count) + palette.count) % palette.count].color
    }

    static let cornerRadius: CGFloat = 22
}

/// Static, barely-there background that lets Liquid Glass read without competing with content.
struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.09, green: 0.094, blue: 0.10), Color(red: 0.125, green: 0.13, blue: 0.14)]
                : [Color(red: 0.965, green: 0.96, blue: 0.95), Color(red: 0.925, green: 0.92, blue: 0.905)],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

#Preview {
    AppBackground()
}

extension View {
    /// Solid sheet background: nothing behind the sheet shows through.
    func opaqueSheetBackground() -> some View {
        presentationBackground {
            AppBackground()
        }
    }
}
