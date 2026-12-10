import Foundation
import Network

/// A small boing peer for the UI tests. It finds the app over Bonjour, speaks
/// the same newline-delimited JSON protocol and reports every frame it gets.
///
/// The probe is what a second iPhone would be: the tests use it to prove that a
/// tap really leaves the device over the WLAN path, and to deliver a boing to a
/// backgrounded app.
final class BoingProbe {
    struct Envelope: Codable {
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
    }

    /// Called on the probe's private queue for every complete frame.
    var onEnvelope: ((Envelope) -> Void)?

    let peerID = UUID().uuidString
    var peerName = "UITest-Peer"

    private let queue = DispatchQueue(label: "com.boing.uitest.probe")
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var buffer = Data()
    private var pending: [Envelope] = []
    private var isReady = false
    /// A closed link only re-browses while the test still wants a peer.
    private var isStopped = false

    func start() {
        queue.async { [weak self] in
            guard let self, self.browser == nil, self.connection == nil else { return }
            self.isStopped = false
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let browser = NWBrowser(
                for: .bonjour(type: "_boing._tcp", domain: nil),
                using: parameters
            )
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.queue.async { self?.restartBrowserSoon() }
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self else { return }
                for result in results {
                    guard case let .service(name, _, _, _) = result.endpoint,
                          name.hasPrefix("boing-") else { continue }
                    self.queue.async {
                        guard self.connection == nil else { return }
                        self.browser?.cancel()
                        self.browser = nil
                        self.connect(to: result.endpoint)
                    }
                    return
                }
            }
            browser.start(queue: self.queue)
            self.browser = browser
        }
    }

    func sendBoing(id: UUID, senderName: String) {
        let envelope = Envelope(
            kind: .boing,
            id: id,
            senderID: peerID,
            senderName: senderName,
            sentAt: .now,
            text: "Huhu 👋🏼"
        )
        queue.async { [weak self] in
            guard let self else { return }
            if self.isReady {
                self.send(envelope)
            } else {
                self.pending.append(envelope)
            }
        }
    }

    /// Confirms a boing, like the app does for its peer. The app then stops
    /// re-sending it from the outbox.
    func acknowledge(_ envelope: Envelope) {
        queue.async { [weak self] in
            guard let self else { return }
            self.send(Envelope(
                kind: .ack,
                id: envelope.id,
                senderID: self.peerID,
                senderName: self.peerName,
                sentAt: .now,
                text: nil
            ))
        }
    }

    /// Drops the current link and looks for the app again, e.g. after the app
    /// was closed and started again by a notification tap. The other iPhone
    /// finds the new instance the same way.
    func reconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.connection?.cancel()
            self.connection = nil
            self.isReady = false
            self.browser?.cancel()
            self.browser = nil
            self.isStopped = false
            self.start()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.isStopped = true
            self?.connection?.cancel()
            self?.connection = nil
            self?.browser?.cancel()
            self?.browser = nil
        }
    }

    // MARK: - Private

    private func restartBrowserSoon() {
        guard connection == nil else { return }
        browser = nil
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.start()
        }
    }

    private func connect(to endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.isReady = true
                self.receive()
                self.send(self.hello())
                for envelope in self.pending { self.send(envelope) }
                self.pending.removeAll()
            case .failed:
                self.isReady = false
                self.connection = nil
                if !self.isStopped { self.restartBrowserSoon() }
            case .cancelled, .waiting:
                // The app was closed; a new app instance listens on a new
                // port, so the probe has to look again. A closed link often
                // ends in .waiting, not in .failed.
                self.isReady = false
                self.connection?.cancel()
                self.connection = nil
                if !self.isStopped { self.restartBrowserSoon() }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func hello() -> Envelope {
        Envelope(
            kind: .hello,
            id: UUID(),
            senderID: peerID,
            senderName: peerName,
            sentAt: .now,
            text: nil
        )
    }

    private func send(_ envelope: Envelope) {
        guard let connection else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard var data = try? encoder.encode(envelope) else { return }
        data.append(0x0A)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.drain()
                }
                if isComplete || error != nil { return }
                self.receive()
            }
        }
    }

    private func drain() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty,
                  let envelope = try? decoder.decode(Envelope.self, from: line) else { continue }
            onEnvelope?(envelope)
        }
    }
}
