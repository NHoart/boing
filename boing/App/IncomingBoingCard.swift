import SwiftUI

/// Pops in when the other device sends a boing.
struct IncomingBoingCard: View {
    var boing: ReceivedBoing
    var onReply: () -> Void = {}

    var body: some View {
        Button(action: onReply) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(boing.text)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(BoingPalette.ink)
                    Text("von \(boing.senderName)")
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(BoingPalette.inkMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Text("Antworten")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(BoingPalette.dotMid))
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(BoingPalette.card.opacity(0.55))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(BoingPalette.hairline, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.16), radius: 24, y: 12)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Öffnet die Antwort: wann du boing machst.")
        .accessibilityIdentifier("boing.incoming.card")
    }
}
