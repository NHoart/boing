import Foundation
import Network
import os

/// Sends a boing straight from the widget, without opening the app.
///
/// A widget button runs its app intent inside the widget extension, in the
/// background. That is enough for a short TCP session: connect, hand over the
/// outbox, wait for the acknowledgement, close. Widgets cannot listen for
/// long, so a tap that finds no reachable device leaves the boing in the
/// shared outbox and the app delivers it on the next contact.
enum BoingQuickSend {
    private static let log = Logger(subsystem: "com.noahsapps.Boing", category: "widget")

    /// Queues a boing and tries to deliver it right away.
    /// - Returns: `true` when the other device acknowledged the boing.
    @discardableResult
    static func send() async -> Bool {
        let store = SharedStore.shared
        let envelope = BoingEnvelope.boing(from: store.deviceID, name: store.deviceName)
        store.enqueue(envelope)
        log.info("widget queued boing \(envelope.id.uuidString, privacy: .public)")

        var delivered = false

        // Fast path: the app remembers where the other device answered last.
        if let hint = store.peerEndpoint, let endpoint = endpoint(from: hint) {
            delivered = await deliver(to: endpoint, store: store, waitingFor: envelope.id)
            if !delivered {
                // The hint is stale, e.g. the other app got a new port.
                store.forgetPeerEndpoint()
            }
        }

        if !delivered, let endpoint = await discoverPeer() {
            delivered = await deliver(to: endpoint, store: store, waitingFor: envelope.id)
        }

        // An ack can land just after the wait gave up and clear the envelope.
        let acknowledged = !store.pendingBoings().contains { $0.id == envelope.id }
        let success = delivered || acknowledged

        if !success {
            log.info("widget found no peer, boing waits in the outbox")
        }
        store.noteWidgetSend(delivered: success)
        return success
    }

    private static func endpoint(from hint: StoredPeerEndpoint) -> NWEndpoint? {
        guard let port = NWEndpoint.Port(rawValue: hint.port) else { return nil }
        return .hostPort(host: NWEndpoint.Host(hint.host), port: port)
    }

    private static func deliver(
        to endpoint: NWEndpoint,
        store: SharedStore,
        waitingFor id: UUID
    ) async -> Bool {
        let link = OneShotLink(to: endpoint, store: store)
        let delivered = await link.run(
            hello: .hello(from: store.deviceID, name: store.deviceName),
            boings: store.pendingBoings(),
            waitingFor: id
        )
        if delivered {
            log.info("widget delivered boing \(id.uuidString, privacy: .public)")
        }
        return delivered
    }

    /// Looks for another boing service. The widget inherits the app's local
    /// network decision; it cannot show the permission alert itself.
    private static func discoverPeer() async -> NWEndpoint? {
        await withCheckedContinuation { continuation in
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let browser = NWBrowser(
                for: .bonjour(type: BoingWire.serviceType, domain: nil),
                using: parameters
            )
            let ownService = BoingWire.servicePrefix + String(SharedStore.shared.deviceID.prefix(8))
            let queue = DispatchQueue(label: "com.boing.widget.browse")
            let discovery = Discovery(continuation: continuation)
            discovery.watch(browser)

            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    guard case let .service(name, _, _, _) = result.endpoint else { continue }
                    guard !name.hasPrefix(ownService) else { continue }
                    discovery.finish(result.endpoint)
                    return
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state { discovery.finish(nil) }
            }
            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + Timeout.discovery) { discovery.finish(nil) }
        }
    }
}

private enum Timeout {
    static let connect: Double = 1.5
    static let acknowledgement: Double = 1.5
    static let discovery: Double = 2.5
}

/// Resumes exactly once, whichever of browse result, failure or timeout comes
/// first, and keeps the browser alive until then.
private final class Discovery: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<NWEndpoint?, Never>?
    private var browser: NWBrowser?

    init(continuation: CheckedContinuation<NWEndpoint?, Never>) {
        self.continuation = continuation
    }

    func watch(_ browser: NWBrowser) {
        lock.lock()
        self.browser = browser
        lock.unlock()
    }

    func finish(_ endpoint: NWEndpoint?) {
        lock.lock()
        let waiter = continuation
        let browser = self.browser
        continuation = nil
        self.browser = nil
        lock.unlock()

        guard let waiter else { return }
        browser?.cancel()
        waiter.resume(returning: endpoint)
    }
}

/// One short connection: ready, send the handshake and the outbox, wait for
/// the acknowledgement of our own boing, then close.
private final class OneShotLink: @unchecked Sendable {
    private let store: SharedStore
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.boing.widget.link")
    private let lock = NSLock()

    private var buffer = Data()
    private var acknowledged = Set<UUID>()
    private var waitingFor: UUID?
    private var readyWaiter: CheckedContinuation<Bool, Never>?
    private var ackWaiter: CheckedContinuation<Bool, Never>?
    private var failed = false

    init(to endpoint: NWEndpoint, store: SharedStore) {
        self.store = store
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        connection = NWConnection(to: endpoint, using: parameters)
    }

    func run(hello: BoingEnvelope, boings: [BoingEnvelope], waitingFor id: UUID) async -> Bool {
        setWaitingFor(id)

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.rememberEndpoint()
                self.settleReady(true)
                self.receive()
            case .failed, .cancelled:
                self.settleReady(false)
                self.settleAck(false)
            default:
                break
            }
        }
        connection.start(queue: queue)

        guard await waitUntilReady() else {
            connection.cancel()
            return false
        }

        send(hello)
        for envelope in boings { send(envelope) }

        let delivered = await waitForAck()
        connection.cancel()
        return delivered
    }

    // MARK: - Waiting

    private func setWaitingFor(_ id: UUID) {
        lock.lock()
        waitingFor = id
        lock.unlock()
    }

    private func waitUntilReady() async -> Bool {
        await withCheckedContinuation { continuation in
            lock.lock()
            if connection.state == .ready {
                lock.unlock()
                continuation.resume(returning: true)
                return
            }
            if failed {
                lock.unlock()
                continuation.resume(returning: false)
                return
            }
            readyWaiter = continuation
            lock.unlock()

            queue.asyncAfter(deadline: .now() + Timeout.connect) { [weak self] in
                self?.settleReady(false, onlyIfStillWaiting: true)
            }
        }
    }

    private func waitForAck() async -> Bool {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let id = waitingFor, acknowledged.contains(id) {
                lock.unlock()
                continuation.resume(returning: true)
                return
            }
            if failed {
                lock.unlock()
                continuation.resume(returning: false)
                return
            }
            ackWaiter = continuation
            lock.unlock()

            queue.asyncAfter(deadline: .now() + Timeout.acknowledgement) { [weak self] in
                self?.settleAck(false)
            }
        }
    }

    private func settleReady(_ value: Bool, onlyIfStillWaiting: Bool = false) {
        lock.lock()
        // The connect timeout fires after a successful connect too; it must not
        // turn that link into a failure.
        if onlyIfStillWaiting, readyWaiter == nil {
            lock.unlock()
            return
        }
        if !value { failed = true }
        let waiter = readyWaiter
        readyWaiter = nil
        lock.unlock()
        waiter?.resume(returning: value)
    }

    private func settleAck(_ value: Bool) {
        lock.lock()
        let waiter = ackWaiter
        ackWaiter = nil
        lock.unlock()
        waiter?.resume(returning: value)
    }

    // MARK: - Traffic

    private func rememberEndpoint() {
        guard let endpoint = connection.currentPath?.remoteEndpoint,
              case let .hostPort(host, port) = endpoint,
              port.rawValue > 0 else { return }
        let address = String(describing: host)
        guard address != "0.0.0.0", address != "::" else { return }
        store.notePeerEndpoint(host: address, port: port.rawValue)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.handle(data)
            }
            if isComplete || error != nil {
                self.settleAck(false)
            } else {
                self.receive()
            }
        }
    }

    private func handle(_ data: Data) {
        lock.lock()
        buffer.append(data)
        let frames = BoingFraming.drain(from: &buffer)
        var acks: [UUID] = []
        for frame in frames where frame.kind == .ack {
            if acknowledged.insert(frame.id).inserted { acks.append(frame.id) }
        }
        let waiting = waitingFor
        let waitingWasAcknowledged = waiting.map { acknowledged.contains($0) } ?? false
        lock.unlock()

        for id in acks { store.acknowledge(id) }
        if waitingWasAcknowledged { settleAck(true) }
    }

    private func send(_ envelope: BoingEnvelope) {
        let frame = BoingFraming.encode(envelope)
        guard !frame.isEmpty else { return }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }
}
