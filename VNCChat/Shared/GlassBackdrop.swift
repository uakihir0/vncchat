import SwiftUI

/// Colourful animated backdrop that gives Liquid Glass surfaces something to refract.
struct GlassBackdrop: View {
    var tint: Color = .blue

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let wobble = Float(sin(t / 6) * 0.12)
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.5 + wobble, 0.5 - wobble], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    tint.mix(with: .indigo, by: 0.4), .indigo, .purple,
                    .cyan.mix(with: tint, by: 0.5), tint, .pink.mix(with: .purple, by: 0.5),
                    .teal, .blue.mix(with: .indigo, by: 0.5), .indigo.mix(with: .black, by: 0.2),
                ]
            )
        }
        .ignoresSafeArea()
        .overlay(Color.black.opacity(0.12).ignoresSafeArea())
    }
}

#Preview {
    GlassBackdrop()
}
