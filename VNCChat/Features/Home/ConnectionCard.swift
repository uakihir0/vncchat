import SwiftUI

/// A connection with its last-seen screen. Colour is limited to a small tag dot.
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
                    .frame(height: 164)
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: Theme.cornerRadius - 8))
                    .padding(8)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.headline)
                                .lineLimit(1)
                            if isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Favorite")
                            }
                        }
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let badge {
                        Text(badge)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            .contentShape(.rect(cornerRadius: Theme.cornerRadius))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Theme.cornerRadius))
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
                Rectangle().fill(.quaternary)
                Rectangle().fill(tint.opacity(0.08))
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .ultraLight))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ConnectionCard(title: "Studio Mac", subtitle: "studio.local", thumbnail: nil, tint: Theme.profileColor(0), badge: "Yesterday") {}
        .frame(width: 320)
        .padding()
        .background(AppBackground())
}
