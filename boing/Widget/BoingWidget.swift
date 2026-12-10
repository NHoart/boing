import SwiftUI
import WidgetKit

struct BoingWidgetEntry: TimelineEntry {
    var date: Date
    var lastBoing: ReceivedBoing?
    var isConnected: Bool
    var lastSend: WidgetSendOutcome?
}

struct BoingWidgetProvider: TimelineProvider {
    /// How long the widget shows that a tap sent or queued a boing.
    private static let sendNoticeDuration: TimeInterval = 12

    func placeholder(in context: Context) -> BoingWidgetEntry {
        BoingWidgetEntry(date: .now, lastBoing: nil, isConnected: true, lastSend: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BoingWidgetEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoingWidgetEntry>) -> Void) {
        let now = Date()
        var entries = [currentEntry(at: now)]
        if let send = entries[0].lastSend {
            let clearAt = send.sentAt.addingTimeInterval(Self.sendNoticeDuration)
            if clearAt > now {
                var cleared = currentEntry(at: clearAt)
                cleared.lastSend = nil
                entries.append(cleared)
            }
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }

    private func currentEntry(at date: Date = .now) -> BoingWidgetEntry {
        let store = SharedStore.shared
        let send = store.lastWidgetSend.flatMap {
            date.timeIntervalSince($0.sentAt) < Self.sendNoticeDuration ? $0 : nil
        }
        return BoingWidgetEntry(
            date: date,
            lastBoing: store.latestReceived(),
            isConnected: store.peerCount > 0,
            lastSend: send
        )
    }
}

struct BoingWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: BoingWidgetEntry

    var body: some View {
        content
            .containerBackground(for: .widget) {
                ZStack {
                    LinearGradient(
                        colors: [BoingPalette.backdropTop, BoingPalette.backdropBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    RadialGradient(
                        colors: [BoingPalette.glow, .clear],
                        center: UnitPoint(x: 0.5, y: 0.6),
                        startRadius: 4,
                        endRadius: 110
                    )
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium:
            medium
        default:
            small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                wordmark
                Spacer(minLength: 0)
                statusDot
            }

            Spacer(minLength: 0)

            boingButton(size: 82)
                .frame(maxWidth: .infinity, alignment: .center)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                deliveredCheck
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(BoingPalette.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            boingButton(size: 92)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    wordmark
                    Spacer(minLength: 0)
                    statusDot
                }

                Spacer(minLength: 0)

                if let boing = entry.lastBoing {
                    Text(boing.text)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(BoingPalette.ink)
                        .lineLimit(1)
                } else {
                    Text("Tippe den Punkt.")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(BoingPalette.ink)
                }
                HStack(spacing: 5) {
                    deliveredCheck
                    Text(mediumStatus)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(BoingPalette.inkMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 0)
            }
        }
    }

    /// Green check after a tap reached the other iPhone: the text alone was
    /// easy to miss. Shown only for a delivered send, never for a queued one.
    @ViewBuilder
    private var deliveredCheck: some View {
        if entry.lastSend?.delivered == true {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(BoingPalette.online)
                .accessibilityLabel("Huhu ist angekommen")
        }
    }

    private var wordmark: some View {
        Text(BoingCopy.appName)
            .font(.system(size: 13, weight: .heavy, design: .rounded))
            .foregroundStyle(BoingPalette.ink)
    }

    private var statusDot: some View {
        Circle()
            .fill(entry.isConnected ? BoingPalette.online : BoingPalette.inkMuted.opacity(0.45))
            .frame(width: 7, height: 7)
    }

    private var subtitle: String {
        if let send = entry.lastSend {
            return send.delivered ? "Gesendet" : "Wartet"
        }
        if let boing = entry.lastBoing {
            return "von \(boing.senderName)"
        }
        return entry.isConnected ? "Bereit" : "Kein Gerät im WLAN"
    }

    private var mediumStatus: String {
        if let send = entry.lastSend {
            return send.delivered ? "Huhu ist raus." : "Wartet auf das andere iPhone."
        }
        if let boing = entry.lastBoing {
            return "von \(boing.senderName)"
        }
        return entry.isConnected ? "Das andere Gerät ist bereit." : "Noch kein Gerät im WLAN."
    }

    /// A button with an app intent sends from the widget extension itself, so
    /// a tap never opens the app.
    private func boingButton(size: CGFloat) -> some View {
        Button(intent: BoingSendIntent()) {
            BoingDot(size: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("boing senden")
        .accessibilityHint("Schickt sofort ein Huhu, ohne die App zu öffnen.")
    }
}

struct BoingWidget: Widget {
    let kind = "BoingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BoingWidgetProvider()) { entry in
            BoingWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("boing.")
        .description("Der blaue Punkt als Widget.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
