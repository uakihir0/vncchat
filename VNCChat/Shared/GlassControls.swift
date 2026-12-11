import SwiftUI

/// Round Liquid Glass icon controls for the session and assistant chrome.
///
/// iOS uses the system `.glass` button style. On macOS that style draws a small rounded bezel and
/// puts menu indicators inside the glass, so the controls draw their glass circle themselves.
enum GlassIcon {
    #if os(macOS)
    /// Toolbar controls, matching the status pill and the composer.
    static let size: CGFloat = 38
    /// Controls in panel headers.
    static let smallSize: CGFloat = 30
    #endif
}

#if os(macOS)
/// A glass circle around an icon, with hover and press feedback.
struct GlassIconButtonStyle: ButtonStyle {
    var size: CGFloat = GlassIcon.size

    func makeBody(configuration: Configuration) -> some View {
        GlassIconLabel(size: size, isPressed: configuration.isPressed) { configuration.label }
    }
}

/// The circle drawn by `GlassIconButtonStyle`, shared with menus (which ignore button styles).
struct GlassIconLabel<Label: View>: View {
    var size: CGFloat = GlassIcon.size
    var isPressed = false
    @ViewBuilder var label: Label
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        label
            .font(.system(size: size * 0.4, weight: .medium))
            .imageScale(.medium)
            .opacity(isEnabled ? 1 : 0.4)
            .frame(width: size, height: size)
            .background {
                // Glass ignores an outer highlight, so hover is a fill beneath the glyph.
                if isHovered, isEnabled { Circle().fill(.primary.opacity(0.08)) }
            }
            .glassEffect(.regular.interactive(isEnabled), in: .circle)
            .contentShape(.circle)
            .scaleEffect(isPressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.15), value: isPressed)
            .onHover { isHovered = $0 }
    }
}

/// An icon inside a `GlassIconGroup`: no glass of its own, a soft circle on hover.
struct GlassGroupItemStyle: ButtonStyle {
    var size: CGFloat = GlassIcon.size

    func makeBody(configuration: Configuration) -> some View {
        Item(configuration: configuration, size: size)
    }

    private struct Item: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.4, weight: .medium))
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: size, height: size)
                .background {
                    if isEnabled, isHovered || configuration.isPressed {
                        Circle().fill(.primary.opacity(configuration.isPressed ? 0.14 : 0.08))
                    }
                }
                .contentShape(.circle)
                .onHover { isHovered = $0 }
        }
    }
}
#endif

/// Several icon buttons sharing one glass capsule, like a toolbar group.
struct GlassIconGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        HStack(spacing: 0) { content }
            .buttonStyle(GlassGroupItemStyle())
            .padding(.horizontal, 2)
            .glassEffect(.regular, in: .capsule)
        #else
        HStack(spacing: 4) { content }
            .buttonStyle(.glass)
        #endif
    }
}

/// A menu shown as a round glass icon, without a menu indicator.
struct GlassIconMenu<Content: View>: View {
    let systemImage: String
    var small = false
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        Menu {
            content
        } label: {
            GlassIconLabel(size: small ? GlassIcon.smallSize : GlassIcon.size) { Image(systemName: systemImage) }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        #else
        Menu {
            content
        } label: {
            Image(systemName: systemImage).iconFrame(small: small)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        #endif
    }
}

extension View {
    /// A round glass icon button.
    func glassIconButton(small: Bool = false) -> some View {
        #if os(macOS)
        buttonStyle(GlassIconButtonStyle(size: small ? GlassIcon.smallSize : GlassIcon.size))
        #else
        buttonStyle(.glass).buttonBorderShape(.circle)
        #endif
    }

    /// Glyph size inside a glass icon control. On macOS the style itself sizes the circle.
    @ViewBuilder
    func iconFrame(small: Bool = false) -> some View {
        #if os(macOS)
        self
        #else
        frame(width: small ? 20 : 22, height: small ? 20 : 22)
        #endif
    }
}
