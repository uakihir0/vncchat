import SwiftUI

/// How the remote screen and the assistant share the window.
enum SessionLayoutPreference: String, CaseIterable, Identifiable {
    case automatic, sideBySide, stacked, overlay
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .sideBySide: "Side by Side"
        case .stacked: "Top and Bottom"
        case .overlay: "Full Screen"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "rectangle.3.group"
        case .sideBySide: "rectangle.split.2x1"
        case .stacked: "rectangle.split.1x2"
        case .overlay: "rectangle.inset.filled"
        }
    }
}

/// The layout actually used for the current size and posture.
enum ResolvedSessionLayout: Equatable {
    case sideBySide, stacked, overlay

    static func resolve(_ preference: SessionLayoutPreference, size: CGSize, halfFolded: Bool) -> Self {
        switch preference {
        case .sideBySide: return .sideBySide
        case .stacked: return .stacked
        case .overlay: return .overlay
        case .automatic:
            // Laptop posture on a foldable: screen on top, assistant on the bottom half.
            if halfFolded { return .stacked }
            if size.width >= 820, size.width >= size.height * 0.9 { return .sideBySide }
            if size.height >= 900, size.width >= 600 { return .stacked }
            return .overlay
        }
    }
}

/// Places the screen and the assistant according to the resolved layout, with a draggable divider.
/// On foldables the divider snaps to the hinge (`division` reserved region, iOS 27.1+).
struct SessionSplitView<Screen: View, Assistant: View>: View {
    let layout: ResolvedSessionLayout
    let showsAssistant: Bool
    @Binding var ratio: Double
    @ViewBuilder var screen: Screen
    @ViewBuilder var assistant: Assistant

    @State private var dragStartRatio: Double?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let division = divisionRegion(proxy)
            if !showsAssistant || layout == .overlay {
                screen.frame(width: size.width, height: size.height)
            } else if layout == .sideBySide {
                let split = splitFrames(total: size.width, division: division.map { ($0.minX, $0.maxX) })
                HStack(spacing: 0) {
                    screen.frame(width: split.first).clipped()
                    divider(vertical: true, total: size.width, hidden: division != nil)
                        .frame(width: split.gap)
                    assistantPane.frame(width: split.second)
                }
            } else {
                let split = splitFrames(total: size.height, division: division.map { ($0.minY, $0.maxY) })
                VStack(spacing: 0) {
                    screen.frame(height: split.first).clipped()
                    divider(vertical: false, total: size.height, hidden: division != nil)
                        .frame(height: split.gap)
                    assistantPane.frame(height: split.second)
                }
            }
        }
    }

    private var assistantPane: some View {
        assistant
            .background {
                ZStack {
                    GlassBackdrop(tint: .indigo).opacity(0.55)
                    Rectangle().fill(.background.opacity(0.35))
                }
                .ignoresSafeArea()
            }
    }

    private func divisionRegion(_ proxy: GeometryProxy) -> CGRect? {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division).first(where: \.isActive)?.frame
        }
        #endif
        return nil
    }

    /// Sizes of the two panes and the gap between them.
    private func splitFrames(total: CGFloat, division: (CGFloat, CGFloat)?) -> (first: CGFloat, gap: CGFloat, second: CGFloat) {
        if let division, division.0 > 0, division.1 < total {
            // Align the panes with the physical fold.
            return (division.0, division.1 - division.0, total - division.1)
        }
        let gap: CGFloat = 14
        let first = (total - gap) * min(max(ratio, 0.3), 0.8)
        return (first, gap, total - gap - first)
    }

    private func divider(vertical: Bool, total: CGFloat, hidden: Bool) -> some View {
        ZStack {
            Color.black
            if !hidden {
                Capsule()
                    .fill(.secondary.opacity(0.6))
                    .frame(width: vertical ? 5 : 44, height: vertical ? 44 : 5)
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    guard !hidden else { return }
                    let start = dragStartRatio ?? ratio
                    dragStartRatio = start
                    let delta = vertical ? value.translation.width : value.translation.height
                    ratio = min(max(start + Double(delta / max(total, 1)), 0.3), 0.8)
                }
                .onEnded { _ in dragStartRatio = nil }
        )
        #if os(macOS)
        .onHover { inside in
            if inside { (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
        }
        #endif
        .accessibilityLabel("Resize assistant")
        .accessibilityAdjustableAction { direction in
            ratio = min(max(ratio + (direction == .increment ? 0.05 : -0.05), 0.3), 0.8)
        }
    }
}

extension View {
    /// Tracks whether a foldable device is half open (laptop / tent posture).
    @ViewBuilder
    func trackHalfFold(_ isHalfFolded: Binding<Bool>) -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            self.onHingeChange { _, context in
                isHalfFolded.wrappedValue = context.hinge?.status == .partiallyOpen
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
