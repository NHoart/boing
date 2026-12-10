import SwiftUI

/// The blue dot itself, without any interaction. Shared with the widget.
struct BoingDot: View {
    var size: CGFloat

    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    stops: [
                        .init(color: BoingPalette.dotHighlight, location: 0),
                        .init(color: BoingPalette.dotMid, location: 0.52),
                        .init(color: BoingPalette.dotEdge, location: 1)
                    ],
                    center: UnitPoint(x: 0.34, y: 0.26),
                    startRadius: 1,
                    endRadius: size * 0.82
                )
            )
            .overlay {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.55), .white.opacity(0.04), .white.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1, size * 0.007)
                    )
            }
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.22)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                    )
            }
            .overlay(alignment: .top) {
                Ellipse()
                    .fill(.white.opacity(0.20))
                    .frame(width: size * 0.44, height: size * 0.20)
                    .blur(radius: size * 0.05)
                    .offset(y: size * 0.10)
            }
            .frame(width: size, height: size)
    }
}
