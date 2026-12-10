import Foundation

/// A boing that arrived on this device.
struct ReceivedBoing: Codable, Identifiable, Hashable {
    var id: UUID
    var text: String
    var senderID: String
    var senderName: String
    var receivedAt: Date
    /// When the sender will boing back, for an answer to this boing.
    var plan: BoingPlan?

    init(
        id: UUID,
        text: String,
        senderID: String,
        senderName: String,
        receivedAt: Date,
        plan: BoingPlan? = nil
    ) {
        self.id = id
        self.text = text
        self.senderID = senderID
        self.senderName = senderName
        self.receivedAt = receivedAt
        self.plan = plan
    }

    init(envelope: BoingEnvelope) {
        self.init(
            id: envelope.id,
            text: envelope.text ?? BoingCopy.message,
            senderID: envelope.senderID,
            senderName: envelope.senderName,
            receivedAt: .now,
            plan: envelope.plan
        )
    }
}

/// Where the app last reached the other device, so the widget can try a direct
/// connection before browsing for it.
struct StoredPeerEndpoint: Codable, Hashable {
    var host: String
    var port: UInt16
}

/// Result of the last tap on the widget, shown there for a moment.
struct WidgetSendOutcome: Codable, Hashable {
    var delivered: Bool
    var sentAt: Date
}

/// Persistence shared by the app and its widget.
///
/// Everything lives in the App Group so the widget can show what happened while
/// the app was closed. Without the group container the store falls back to the
/// app's own defaults, which keeps an unsigned build usable.
final class SharedStore: @unchecked Sendable {
    static let shared = SharedStore()
    static let appGroup = "group.com.noahsapps.Boing"

    private enum Key {
        static let deviceID = "boing.device.id"
        static let deviceName = "boing.device.name"
        /// One key per pending boing. The app and the widget both write the
        /// outbox, so a single array would lose whichever write came second.
        static let outboxPrefix = "boing.outbox."
        /// The array used before the widget could send on its own.
        static let legacyOutbox = "boing.outbox"
        static let inbox = "boing.inbox"
        static let seen = "boing.seen"
        static let peerCount = "boing.peers.count"
        static let peerEndpoint = "boing.peer.endpoint"
        static let widgetSend = "boing.widget.send"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    private init() {
        let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup)
        defaults = container.flatMap { _ in UserDefaults(suiteName: Self.appGroup) } ?? .standard
    }

    // MARK: - Identity

    var deviceID: String {
        locked {
            if let id = defaults.string(forKey: Key.deviceID) { return id }
            let id = UUID().uuidString
            defaults.set(id, forKey: Key.deviceID)
            return id
        }
    }

    /// The name the user gave themselves. `nil` until they have entered one.
    var userName: String? {
        locked {
            guard let raw = defaults.string(forKey: Key.deviceName) else { return nil }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
    }

    /// The name this device sends along: the other iPhone shows it in every
    /// notification.
    var deviceName: String {
        locked {
            guard let raw = defaults.string(forKey: Key.deviceName) else {
                return BoingCopy.fallbackDeviceName
            }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? BoingCopy.fallbackDeviceName : clean
        }
    }

    func setUserName(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        locked { defaults.set(clean, forKey: Key.deviceName) }
    }

    /// Brings the first-start prompt back, e.g. for a UI test.
    func clearUserName() {
        locked { defaults.removeObject(forKey: Key.deviceName) }
    }

    // MARK: - Outbox

    /// Boings this device wants to hand over, oldest first, until acknowledged.
    func pendingBoings() -> [BoingEnvelope] {
        locked {
            outboxEntriesLocked()
                .map(\.envelope)
                .sorted {
                    if $0.sentAt != $1.sentAt { return $0.sentAt < $1.sentAt }
                    return $0.id.uuidString < $1.id.uuidString
                }
        }
    }

    func enqueue(_ envelope: BoingEnvelope) {
        locked {
            migrateLegacyOutboxLocked()
            let key = Key.outboxPrefix + envelope.id.uuidString
            guard defaults.object(forKey: key) == nil else { return }
            defaults.set(encode(envelope), forKey: key)
            trimOutboxLocked()
        }
    }

    func acknowledge(_ id: UUID) {
        locked { defaults.removeObject(forKey: Key.outboxPrefix + id.uuidString) }
    }

    private func outboxEntriesLocked() -> [(key: String, envelope: BoingEnvelope)] {
        migrateLegacyOutboxLocked()
        return defaults.dictionaryRepresentation().compactMap { key, value in
            guard key.hasPrefix(Key.outboxPrefix),
                  let data = value as? Data,
                  let envelope = decode(BoingEnvelope.self, from: data) else { return nil }
            return (key, envelope)
        }
    }

    /// Older builds kept the outbox in one array; move it over on first use.
    private func migrateLegacyOutboxLocked() {
        guard let data = defaults.data(forKey: Key.legacyOutbox) else { return }
        if let pending = decode([BoingEnvelope].self, from: data) {
            for envelope in pending {
                defaults.set(
                    encode(envelope),
                    forKey: Key.outboxPrefix + envelope.id.uuidString
                )
            }
        }
        defaults.removeObject(forKey: Key.legacyOutbox)
    }

    private func trimOutboxLocked() {
        let entries = outboxEntriesLocked()
        guard entries.count > 100 else { return }
        let oldest = entries
            .sorted { $0.envelope.sentAt < $1.envelope.sentAt }
            .prefix(entries.count - 100)
        for entry in oldest { defaults.removeObject(forKey: entry.key) }
    }

    // MARK: - Inbox

    func latestReceived() -> ReceivedBoing? {
        locked { inboxLocked().first }
    }

    /// The boing a tapped notification points at.
    func received(withID id: UUID) -> ReceivedBoing? {
        locked { inboxLocked().first { $0.id == id } }
    }

    /// Stores an incoming boing. Returns `nil` when it was already delivered.
    @discardableResult
    func record(_ envelope: BoingEnvelope) -> ReceivedBoing? {
        locked {
            var seen = decode([String].self, from: defaults.data(forKey: Key.seen)) ?? []
            let key = envelope.id.uuidString
            guard !seen.contains(key) else { return nil }
            seen.append(key)
            if seen.count > 300 { seen.removeFirst(seen.count - 300) }
            defaults.set(encode(seen), forKey: Key.seen)

            var inbox = inboxLocked()
            let received = ReceivedBoing(envelope: envelope)
            inbox.insert(received, at: 0)
            if inbox.count > 60 { inbox.removeLast(inbox.count - 60) }
            defaults.set(encode(inbox), forKey: Key.inbox)
            return received
        }
    }

    private func inboxLocked() -> [ReceivedBoing] {
        decode([ReceivedBoing].self, from: defaults.data(forKey: Key.inbox)) ?? []
    }

    // MARK: - Widget bridge

    func notePeerCount(_ count: Int) {
        locked { defaults.set(count, forKey: Key.peerCount) }
    }

    var peerCount: Int {
        locked { defaults.integer(forKey: Key.peerCount) }
    }

    func notePeerEndpoint(host: String, port: UInt16) {
        guard port > 0, !host.isEmpty else { return }
        locked {
            defaults.set(encode(StoredPeerEndpoint(host: host, port: port)), forKey: Key.peerEndpoint)
        }
    }

    var peerEndpoint: StoredPeerEndpoint? {
        locked { decode(StoredPeerEndpoint.self, from: defaults.data(forKey: Key.peerEndpoint)) }
    }

    func forgetPeerEndpoint() {
        locked { defaults.removeObject(forKey: Key.peerEndpoint) }
    }

    func noteWidgetSend(delivered: Bool, at date: Date = .now) {
        locked {
            defaults.set(
                encode(WidgetSendOutcome(delivered: delivered, sentAt: date)),
                forKey: Key.widgetSend
            )
        }
    }

    var lastWidgetSend: WidgetSendOutcome? {
        locked { decode(WidgetSendOutcome.self, from: defaults.data(forKey: Key.widgetSend)) }
    }

    // MARK: - Helpers

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
