import SwiftUI

/// A glass card showing a connection with its last-seen screen.
struct ConnectionCard: View {
    let title: String
    let subtitle: String
    let thumbnail: Data?
    let tint: Color
    var badge: String?
    var symbol = "display"
    var isFavorite = false
    let onConnect: () -> Void

    var body: some View {
        Button(action: onConnect) {
            VStack(alignment: .leading, spacing: 0) {
                preview
                    .frame(height: 170)
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: 20))
                    .padding(8)
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(tint)
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular.tint(tint.opacity(0.25)), in: .circle)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.headline)
                                .lineLimit(1)
                            if isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.yellow)
                            }
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .glassEffect(.regular.tint(tint.opacity(0.35)), in: .capsule)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .padding(.top, 4)
            }
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Connects to the remote desktop")
    }

    @ViewBuilder
    private var preview: some View {
        if let thumbnail, let image = Image(imageData: thumbnail) {
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(colors: [tint.opacity(0.75), tint.mix(with: .indigo, by: 0.6).opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: symbol)
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(.white.opacity(0.9))
                    .symbolRenderingMode(.hierarchical)
            }
        }
    }
}

#Preview {
    ConnectionCard(title: "Studio Mac", subtitle: "studio.local", thumbnail: nil, tint: .purple, badge: "Recent") {}
        .frame(width: 320)
        .padding()
        .background(GlassBackdrop())
}
