import Foundation
import Network

/// Moves boings between two devices on the same Wi-Fi.
///
/// Each device advertises `_boing._tcp` with Bonjour and browses for the other
/// one. Frames are newline-delimited JSON over TCP. A boing stays in the outbox
/// until the other device acknowledges it, so nothing is lost when the other app
/// is closed for a moment.
final class BoingTransport: @unchecked Sendable {
    struct Peer: Identifiable, Hashable {
        var id: String
        var name: String
        var isConnected: Bool
    }

    enum Event {
        case peers([Peer])
        case received(ReceivedBoing)
        /// The other device confirmed a boing, so it is there.
        case delivered(UUID)
        /// The system denied local-network access for this app.
        case localNetworkDenied(Bool)
    }

    /// Delivered on the main queue.
    var onEvent: ((Event) -> Void)?

    private final class Link {
        let connection: NWConnection
        let key: String
        var buffer = Data()
        var peerID: String?
        var peerName: String?
        var isReady = false

        init(connection: NWConnection, key: String) {
            self.connection = connection
            self.key = key
        }
    }

    private let store: SharedStore
    private let queue = DispatchQueue(label: "com.boing.transport")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var links: [String: Link] = [:]
    private var discovered: [String: NWEndpoint] = [:]
    private var heartbeat: DispatchSourceTimer?
    private var isRunning = false
    private var lastPeers: [Peer] = []
    private var browserWasWaiting = false
    private var isLocalNetworkDenied = false
    private var lastReportedDenial = false

    init(store: SharedStore) {
        self.store = store
    }

    // MARK: - Lifecycle

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.startListener()
            self.startBrowser()
            self.startHeartbeat()
        }
    }

    // MARK: - Sending

    /// Queues a boing and pushes everything pending to every connected device.
    /// - Returns: the id of the new boing, so the caller can wait for its ack.
    @discardableResult
    func sendBoing(plan: BoingPlan? = nil) -> UUID {
        let envelope = BoingEnvelope.boing(from: store.deviceID, name: store.deviceName, plan: plan)
        BoingLog.transport.info("queued boing \(envelope.id.uuidString, privacy: .public)")
        store.enqueue(envelope)
        queue.async { [weak self] in
            self?.flush()
        }
        return envelope.id
    }

    /// Hands a freshly picked name to every connected device, so it shows the
    /// new one from the next boing on.
    func announceNameChange() {
        queue.async { [weak self] in
            guard let self else { return }
            for link in self.links.values where link.isReady && link.peerID != nil {
                self.send(.hello(from: self.store.deviceID, name: self.store.deviceName), on: link)
            }
        }
    }

    // MARK: - Listener

    private func startListener() {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        parameters.allowLocalEndpointReuse = true

        do {
            let listener = try NWListener(using: parameters)
            let serviceName = BoingWire.servicePrefix + String(store.deviceID.prefix(8))
            listener.service = NWListener.Service(name: serviceName, type: BoingWire.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                self?.queue.async { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case let .waiting(error):
                    // The system reports a denied local network as a wait.
                    if Self.isPolicyDenied(error) { self.setLocalNetworkDenied(true) }
                case let .failed(error):
                    if Self.isPolicyDenied(error) { self.setLocalNetworkDenied(true) }
                    BoingLog.transport.error("listener failed, restarting")
                    self.queue.asyncAfter(deadline: .now() + 2) {
                        guard self.isRunning else { return }
                        self.listener?.cancel()
                        self.listener = nil
                        self.startListener()
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
            BoingLog.transport.info("listener started as \(serviceName, privacy: .public)")
        } catch {
            BoingLog.transport.error("listener failed: \(error.localizedDescription, privacy: .public)")
            queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.isRunning else { return }
                self.startListener()
            }
        }
    }

    // MARK: - Browser

    private func startBrowser() {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: BoingWire.serviceType, domain: nil)
        let browser = NWBrowser(for: descriptor, using: parameters)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.queue.async { self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                // A browser that leaves `.waiting` works again; `.ready` alone
                // does not prove the permission was granted.
                if self.browserWasWaiting {
                    self.browserWasWaiting = false
                    self.setLocalNetworkDenied(false)
                }
            case let .waiting(error):
                if Self.isPolicyDenied(error) {
                    self.browserWasWaiting = true
                    self.setLocalNetworkDenied(true)
                }
            case let .failed(error):
                if Self.isPolicyDenied(error) { self.setLocalNetworkDenied(true) }
                BoingLog.transport.error("browser failed, restarting")
                self.queue.asyncAfter(deadline: .now() + 2) {
                    guard self.isRunning else { return }
                    self.browser?.cancel()
                    self.browser = nil
                    self.startBrowser()
                }
            default:
                break
            }
        }
        browser.start(queue: queue)
        self.browser = browser
        BoingLog.transport.info("browser started")
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [String: NWEndpoint] = [:]
        let ownService = BoingWire.servicePrefix + String(store.deviceID.prefix(8))

        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            guard !name.hasPrefix(ownService) else { continue }
            found[name] = result.endpoint
        }
        discovered = found
        if !found.isEmpty {
            BoingLog.transport.info("discovered \(found.keys.joined(separator: ", "), privacy: .public)")
            setLocalNetworkDenied(false)
        }

        for (name, endpoint) in found where links[name] == nil {
            connect(to: endpoint, key: name)
        }
        for key in Array(links.keys) where !key.hasPrefix("in-") && found[key] == nil {
            if let link = links[key] { drop(link) }
        }
        publishPeers()
    }

    // MARK: - Connections

    private func connect(to endpoint: NWEndpoint, key: String) {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let connection = NWConnection(to: endpoint, using: parameters)
        let link = Link(connection: connection, key: key)
        links[key] = link
        start(link)
    }

    private func accept(_ connection: NWConnection) {
        let link = Link(connection: connection, key: "in-" + UUID().uuidString)
        links[link.key] = link
        start(link)
    }

    private func start(_ link: Link) {
        link.connection.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link else { return }
            self.queue.async {
                switch state {
                case .ready:
                    link.isReady = true
                    BoingLog.transport.info("link ready \(link.key, privacy: .public)")
                    self.receive(on: link)
                    self.send(.hello(from: self.store.deviceID, name: self.store.deviceName), on: link)
                    self.flush()
                    self.publishPeers()
                case .failed, .cancelled:
                    self.drop(link)
                default:
                    break
                }
            }
        }
        link.connection.start(queue: queue)
    }

    private func drop(_ link: Link) {
        link.connection.cancel()
        links.removeValue(forKey: link.key)
        publishPeers()
    }

    private func receive(on link: Link) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self, weak link] data, _, isComplete, error in
            guard let self, let link else { return }
            self.queue.async {
                if let data, !data.isEmpty {
                    link.buffer.append(data)
                    for envelope in BoingFraming.drain(from: &link.buffer) {
                        self.handle(envelope, on: link)
                    }
                }
                if isComplete || error != nil {
                    self.drop(link)
                } else {
                    self.receive(on: link)
                }
            }
        }
    }

    private func handle(_ envelope: BoingEnvelope, on link: Link) {
        switch envelope.kind {
        case .hello:
            guard envelope.senderID != store.deviceID else {
                drop(link)
                return
            }
            link.peerID = envelope.senderID
            link.peerName = envelope.senderName
            rememberEndpoint(of: link)
            setLocalNetworkDenied(false)
            BoingLog.transport.info("hello from \(envelope.senderName, privacy: .public)")
            flush()
            publishPeers()

        case .boing:
            guard envelope.senderID != store.deviceID else { return }
            BoingLog.transport.info("boing \(envelope.id.uuidString, privacy: .public) from \(envelope.senderName, privacy: .public)")
            if let received = store.record(envelope) {
                DispatchQueue.main.async { [weak self] in
                    self?.onEvent?(.received(received))
                }
            }
            send(.ack(for: envelope, from: store.deviceID, name: store.deviceName), on: link)

        case .ack:
            BoingLog.transport.info("ack \(envelope.id.uuidString, privacy: .public)")
            store.acknowledge(envelope.id)
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(.delivered(envelope.id))
            }
        }
    }

    /// Hands the widget a fast path: the address the peer just answered on.
    /// Incoming links carry an ephemeral port, so only outgoing links count.
    private func rememberEndpoint(of link: Link) {
        guard !link.key.hasPrefix("in-"),
              let endpoint = link.connection.currentPath?.remoteEndpoint,
              case let .hostPort(host, port) = endpoint else { return }
        store.notePeerEndpoint(host: String(describing: host), port: port.rawValue)
    }

    private func flush() {
        let pending = store.pendingBoings()
        let targets = links.values.filter {
            $0.isReady && $0.peerID != nil && $0.peerID != store.deviceID
        }
        guard !pending.isEmpty, !targets.isEmpty else { return }
        BoingLog.transport.info("flush \(pending.count) boing(s) to \(targets.count) peer(s)")
        for link in targets {
            for envelope in pending {
                send(envelope, on: link)
            }
        }
    }

    private func send(_ envelope: BoingEnvelope, on link: Link) {
        let frame = BoingFraming.encode(envelope)
        guard !frame.isEmpty else { return }
        link.connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 4, repeating: 4)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for (key, endpoint) in self.discovered where self.links[key] == nil {
                self.connect(to: endpoint, key: key)
            }
            self.flush()
            self.publishPeers()
        }
        timer.resume()
        heartbeat = timer
    }

    /// `kDNSServiceErr_PolicyDenied`: the user said no to local network access.
    private static let policyDeniedCode: Int32 = -65570

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        switch error {
        case let .dns(code):
            return code == policyDeniedCode
        case let .posix(code):
            return code == .EACCES || code == .EPERM
        default:
            return false
        }
    }

    private func setLocalNetworkDenied(_ denied: Bool) {
        isLocalNetworkDenied = denied
        if !denied { browserWasWaiting = false }
        publishLocalNetworkDenied(force: false)
    }

    private func publishLocalNetworkDenied(force: Bool) {
        guard force || isLocalNetworkDenied != lastReportedDenial else { return }
        lastReportedDenial = isLocalNetworkDenied
        let denied = isLocalNetworkDenied
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(.localNetworkDenied(denied))
        }
    }

    /// Re-publishes the current state, e.g. when the app comes back from
    /// Settings after the user changed the permission.
    func recheckLocalNetwork() {
        queue.async { [weak self] in
            self?.publishLocalNetworkDenied(force: true)
        }
    }

    private func publishPeers() {
        var seen = Set<String>()
        var peers: [Peer] = []
        for link in links.values {
            guard let id = link.peerID, id != store.deviceID, seen.insert(id).inserted else { continue }
            peers.append(Peer(id: id, name: link.peerName ?? "Gerät", isConnected: link.isReady))
        }
        peers.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard peers != lastPeers else { return }
        lastPeers = peers
        store.notePeerCount(peers.filter(\.isConnected).count)

        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(.peers(peers))
        }
    }
}
