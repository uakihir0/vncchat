import SwiftUI

/// Subtle animated glow over the remote screen while the AI agent is operating it.
struct AgentScreenEffect: View {
    /// Remote framebuffer size, to place the glow on the visible screen rather than the letterbox.
    let framebufferSize: CGSize
    /// The drawn screen rectangle reported by the screen view (zoom and pan included), if known.
    var displayedRect: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            // Zoomed in, the screen overflows the view: frame what is visible.
            let rect = displayedRect.map { $0.intersection(bounds) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 }
                ?? Self.fittedRect(framebufferSize, in: bounds)
            TimelineView(.animation(paused: reduceMotion)) { context in
                let time = reduceMotion ? 0 : context.date.timeIntervalSince(start)
                Rectangle()
                    .fill(.white)
                    .colorEffect(ShaderLibrary.agentGlow(
                        .float2(rect.size), .float(Float(time)), .float(Platform.isPhone ? 14 : 22)
                    ))
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Aspect-fit rectangle of the remote screen in `bounds`.
    static func fittedRect(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }
}
