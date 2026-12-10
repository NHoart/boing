import Foundation

/// Fixed copy of the app, kept in one place so app, widget and protocol agree.
enum BoingCopy {
    static let appName = "boing."
    static let message = "Huhu 👋🏼"
    /// Shown instead of the name until the user has picked one.
    static let fallbackDeviceName = "iPhone"

    /// The answer to a boing: "boing in 10 Minuten" / "boing bis 17:30".
    static func planText(_ plan: BoingPlan) -> String {
        switch plan.kind {
        case .minutes:
            let minutes = plan.minutes ?? 0
            if minutes == 60 { return "boing in 1 Stunde" }
            return minutes == 1 ? "boing in 1 Minute" : "boing in \(minutes) Minuten"
        case .clock:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "de_DE")
            formatter.dateFormat = "HH:mm"
            let time = formatter.string(from: plan.dueAt)
            // The other iPhone must not think the time is today.
            let day = Calendar.current.isDateInTomorrow(plan.dueAt) ? "morgen " : ""
            return "boing bis \(day)\(time)"
        }
    }
}

/// When the receiver will boing back, as an answer to a received boing.
struct BoingPlan: Codable, Hashable {
    enum Kind: String, Codable {
        /// "in 10 Minuten" – the chosen duration counts from the send time.
        case minutes
        /// "bis 17:30" – a clock time the sender picked.
        case clock
    }

    var kind: Kind
    /// The chosen duration; `nil` for a clock time.
    var minutes: Int?
    /// The moment the boing is due on the sender's device.
    var dueAt: Date

    static func inMinutes(_ minutes: Int) -> BoingPlan {
        BoingPlan(
            kind: .minutes,
            minutes: minutes,
            dueAt: .now.addingTimeInterval(TimeInterval(minutes) * 60)
        )
    }

    static func until(_ dueAt: Date) -> BoingPlan {
        BoingPlan(kind: .clock, minutes: nil, dueAt: dueAt)
    }
}

/// Bonjour service the two devices use to find each other on the same Wi-Fi.
enum BoingWire {
    static let serviceType = "_boing._tcp"
    static let servicePrefix = "boing-"
}

/// Deep link that asks a running app to send, e.g. from Shortcuts. The widget
/// sends by itself and no longer needs it.
enum BoingLinks {
    static let scheme = "boing"
    static let sendURL = URL(string: "boing://send")!
}

/// A single frame of the little boing protocol.
struct BoingEnvelope: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case hello
        case boing
        case ack
    }

    var kind: Kind
    var id: UUID
    var senderID: String
    var senderName: String
    var sentAt: Date
    var text: String?
    /// Set when this boing answers another one with a time.
    var plan: BoingPlan?

    static func hello(from id: String, name: String) -> BoingEnvelope {
        BoingEnvelope(kind: .hello, id: UUID(), senderID: id, senderName: name, sentAt: .now, text: nil)
    }

    static func boing(from id: String, name: String, plan: BoingPlan? = nil) -> BoingEnvelope {
        BoingEnvelope(
            kind: .boing,
            id: UUID(),
            senderID: id,
            senderName: name,
            sentAt: .now,
            text: plan.map(BoingCopy.planText) ?? BoingCopy.message,
            plan: plan
        )
    }

    static func ack(for envelope: BoingEnvelope, from id: String, name: String) -> BoingEnvelope {
        BoingEnvelope(kind: .ack, id: envelope.id, senderID: id, senderName: name, sentAt: .now, text: nil)
    }
}

/// Frames are JSON objects, one per line.
enum BoingFraming {
    static func encode(_ envelope: BoingEnvelope) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard var data = try? encoder.encode(envelope) else { return Data() }
        data.append(0x0A)
        return data
    }

    /// Returns every complete frame in `buffer` and keeps the unfinished rest.
    static func drain(from buffer: inout Data) -> [BoingEnvelope] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        var envelopes: [BoingEnvelope] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            if let envelope = try? decoder.decode(BoingEnvelope.self, from: line) {
                envelopes.append(envelope)
            }
        }
        return envelopes
    }
}
