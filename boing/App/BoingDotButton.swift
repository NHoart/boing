import SwiftUI

/// The big blue dot, built like a real push button seen from above: a solid
/// round cap stands proud in a socket, and pressing moves the cap straight
/// down into the app by its own height. The cap never changes shape — only how
/// deep it sits.
struct BoingDotButton: View {
    var diameter: CGFloat
    var label = "boing senden"
    var hint = "Schickt Huhu an das andere Gerät."
    var onTap: () -> Void

    @State private var isPressed = false
    /// Set for the short moment a quick tap needs to finish its sink, so the
    /// push is seen even when the finger is already gone.
    @State private var isFinishingTap = false
    @State private var pressDownAt: Date?
    @State private var touchLeftButton = false
    @State private var burst = 0

    /// How long the cap must stay down so a quick tap still reads as a push.
    private let sinkTime: TimeInterval = 0.1

    /// True while the button is held down, by a finger or by a tap finishing.
    private var isDown: Bool { isPressed || isFinishingTap }

    /// 0 at rest, 1 pressed all the way in.
    private var press: CGFloat { isDown ? 1 : 0 }

    /// How high the cap stands above the surface at rest. Pressing it travels
    /// exactly this far, so it ends up flush with the socket.
    private var lift: CGFloat { diameter * 0.06 }
    private var groundY: CGFloat { diameter * 0.5 }

    /// Fast and firm going in, one short pop coming back out — a sprung
    /// mechanical button, not a rubber ball.
    private var pressAnimation: Animation {
        isDown
            ? .spring(response: 0.09, dampingFraction: 1, blendDuration: 0.02)
            : .spring(response: 0.25, dampingFraction: 0.74, blendDuration: 0.04)
    }

    var body: some View {
        ZStack {
            plateShadow
            plate
            socket
            dropShadow
            rim
            base
            seam
            if burst > 0 {
                RippleBurst(diameter: diameter)
                    .id(burst)
                    .accessibilityHidden(true)
            }
            face
        }
        .frame(width: diameter * 1.34, height: diameter * 1.34)
    }

    // MARK: - Press paint

    /// The shadow the plate itself sits on, so the whole button is in the app.
    private var plateShadow: some View {
        Ellipse()
            .fill(BoingPalette.contactShadow.opacity(0.7))
            .frame(width: diameter * 1.22, height: diameter * 0.22)
            .blur(radius: diameter * 0.04)
            .offset(y: groundY + diameter * 0.02)
            .allowsHitTesting(false)
    }

    /// The round plate the cap sits in, like the base of a real button. It
    /// stays put while the cap travels.
    private var plate: some View {
        Circle()
            .fill(BoingPalette.buttonPlate)
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.22), .clear, .black.opacity(0.12)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.45), .clear, .black.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: diameter * 0.012
                    )
            }
            .frame(width: diameter * 1.24, height: diameter * 1.24)
            .allowsHitTesting(false)
    }

    /// The soft shadow the raised cap throws under itself. It goes away as the
    /// cap comes down.
    private var socket: some View {
        Ellipse()
            .fill(
                RadialGradient(
                    colors: [BoingPalette.contactShadow, .clear],
                    center: .center,
                    startRadius: 1,
                    endRadius: diameter * 0.55
                )
            )
            .frame(width: diameter * 1.16, height: diameter * 0.26)
            .offset(y: groundY - diameter * 0.015)
            // The cast shadow of a raised cap. It goes away when the cap sits
            // flush; the socket seam takes over.
            .opacity(0.45 * (1 - Double(press)))
            .scaleEffect(1 - 0.04 * press)
            .blur(radius: diameter * 0.025)
            .animation(pressAnimation, value: isDown)
            .allowsHitTesting(false)
    }

    /// The cast shadow under the cap. Once the cap is in, it must not throw a
    /// shadow over the surface any more — only the seam of the socket remains.
    private var dropShadow: some View {
        Ellipse()
            .fill(BoingPalette.contactShadow)
            .frame(width: diameter * 0.78, height: diameter * 0.15)
            .blur(radius: diameter * 0.068)
            .offset(y: groundY)
            .opacity(isDown ? 0 : 1)
            .animation(pressAnimation, value: isDown)
            .allowsHitTesting(false)
    }

    /// The edge of the hole the cap sits in: a dark groove around the base,
    /// which becomes the rim of the hole when the cap is in.
    private var rim: some View {
        Circle()
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: BoingPalette.socketEdge.opacity(0.55), location: 0),
                        .init(color: BoingPalette.socketEdge.opacity(0.2), location: 0.55),
                        .init(color: BoingPalette.socketEdge.opacity(0.3), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: diameter * 0.01
            )
            .frame(width: diameter * 1.02, height: diameter * 1.02)
            .allowsHitTesting(false)
    }

    /// The side of the cap. It is only visible as a crescent under the top
    /// face while the cap stands proud.
    private var base: some View {
        Circle()
            .fill(BoingPalette.dotEdge)
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.black.opacity(0.02), .black.opacity(0.22)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)
    }

    /// The dark line of the gap between the cap and the wall of the hole. It
    /// only appears once the cap is down in it.
    private var seam: some View {
        Circle()
            .strokeBorder(BoingPalette.socketEdge.opacity(0.9), lineWidth: diameter * 0.014)
            .blur(radius: diameter * 0.004)
            .frame(width: diameter * 1.012, height: diameter * 1.012)
            .opacity(Double(press))
            .animation(pressAnimation, value: isDown)
            .allowsHitTesting(false)
    }

    /// The top face. It keeps its exact round shape while it travels down.
    private var face: some View {
        BoingDot(size: diameter)
            .overlay { pressShade }
            .offset(y: -lift * (1 - press))
            .animation(pressAnimation, value: isDown)
            .contentShape(PressShape(diameter: diameter, lift: lift))
            .gesture(pressGesture)
            .sensoryFeedback(
                .impact(flexibility: .rigid, intensity: 0.85),
                trigger: isDown,
                condition: { _, pressed in pressed }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("boing.dot")
            .accessibilityLabel(label)
            .accessibilityHint(hint)
            .accessibilityValue(isDown ? "gedrückt" : "bereit")
            .accessibilityAction { onTap() }
    }

    /// What the socket does to the light: its far lip cuts the light from
    /// above, so the top of the cap sits in shadow.
    private var pressShade: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.05))
            Circle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.34), location: 0),
                            .init(color: .black.opacity(0.10), location: 0.3),
                            .init(color: .clear, location: 0.58)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            Circle()
                .strokeBorder(.black.opacity(0.14), lineWidth: diameter * 0.014)
                .blur(radius: diameter * 0.012)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.1)],
                        startPoint: .center,
                        endPoint: .bottom
                    ),
                    lineWidth: max(1, diameter * 0.006)
                )
        }
        .opacity(Double(press))
        .allowsHitTesting(false)
    }

    // MARK: - Gesture

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let inside = isInsidePressArea(value.location)
                if inside {
                    touchLeftButton = false
                    if !isPressed {
                        pressDownAt = Date()
                        isPressed = true
                    }
                } else {
                    touchLeftButton = true
                    isPressed = false
                }
            }
            .onEnded { value in
                guard isInsidePressArea(value.location), !touchLeftButton else {
                    isPressed = false
                    return
                }
                burst += 1
                onTap()
                finishTap()
                PressCapture.holdPressed($isPressed)
            }
    }

    /// A quick tap must still show the cap going in. If the finger came off
    /// before the sink had time to travel, the cap finishes the sink and only
    /// then springs back up.
    private func finishTap() {
        isPressed = false
        let elapsed = pressDownAt.map { Date().timeIntervalSince($0) } ?? 0
        let remaining = sinkTime - elapsed
        guard remaining > 0 else { return }
        isFinishingTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
            isFinishingTap = false
        }
    }

    /// A little larger than the visible cap, so a small wobble while pressing
    /// does not cancel it, but sliding off the button does — like a real one.
    /// The side wall counts as the button, too.
    private func isInsidePressArea(_ location: CGPoint) -> Bool {
        let radius = diameter * 0.56
        let onFace = distance(from: location, to: CGPoint(x: diameter / 2, y: diameter / 2))
        let onSide = distance(from: location, to: CGPoint(x: diameter / 2, y: diameter / 2 + lift))
        return onFace <= radius || onSide <= radius
    }

    private func distance(from point: CGPoint, to center: CGPoint) -> CGFloat {
        let dx = point.x - center.x
        let dy = point.y - center.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// The touch area of the cap: the raised top face plus the side wall under it.
private struct PressShape: Shape {
    var diameter: CGFloat
    var lift: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let face = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        path.addEllipse(in: face)
        path.addEllipse(in: face.offsetBy(dx: 0, dy: lift))
        return path
    }
}

/// Test hook, compiled in Debug only: with `-boing-capture-press` the dot keeps
/// the pressed look for a moment after the tap, so a UI test can see the sink.
/// The value it re-arms is the one the real gesture just set.
private enum PressCapture {
    static var isEnabled: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-boing-capture-press")
        #else
        return false
        #endif
    }

    static func holdPressed(_ isPressed: Binding<Bool>) {
        guard isEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            isPressed.wrappedValue = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                isPressed.wrappedValue = false
            }
        }
    }
}

/// Rings that run outwards after a tap.
private struct RippleBurst: View {
    var diameter: CGFloat
    @State private var animate = false

    var body: some View {
        ZStack {
            ring(delay: 0)
            ring(delay: 0.12)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) { animate = true }
        }
    }

    private func ring(delay: Double) -> some View {
        Circle()
            .strokeBorder(BoingPalette.dotMid.opacity(0.5), lineWidth: 1.5)
            .frame(width: diameter, height: diameter)
            .scaleEffect(animate ? 1.55 : 0.98)
            .opacity(animate ? 0 : 0.7)
            .animation(.easeOut(duration: 0.95).delay(delay), value: animate)
    }
}
