import Foundation
import Observation
import SwiftUI
import UIKit
import WidgetKit

/// Owns the connection to the other device and the state the UI shows.
@MainActor
@Observable
final class BoingModel {
    static let shared = BoingModel()

    private(set) var peers: [BoingTransport.Peer] = []
    private(set) var incoming: ReceivedBoing?
    /// The boing the answer sheet is open for.
    private(set) var replyingTo: ReceivedBoing?
    /// Set until the main view is on screen, so a tap on a notification that
    /// starts the app still opens the sheet.
    private var pendingReplyID: UUID?
    private var hasAppeared = false
    private var activationObserver: NSObjectProtocol?
    private var pendingReplyTask: Task<Void, Never>?
    private(set) var sentCount = 0
    private(set) var receivedCount = 0
    private(set) var notificationsAllowed = true
    private(set) var localNetworkDenied = false
    /// True for a moment after the other device confirmed the last boing.
    private(set) var isDelivered = false
    /// Empty until the user has given themselves a name.
    private(set) var userName = ""

    /// The first start asks for the name; afterwards it lives in Settings.
    var needsUserName: Bool { userName.isEmpty }

    var isConnected: Bool {
        peers.contains { $0.isConnected }
    }

    var connectedPeers: [BoingTransport.Peer] {
        peers.filter(\.isConnected)
    }

    private let store = SharedStore.shared
    private let transport: BoingTransport
    private var hideTask: Task<Void, Never>?
    private var deliveredTask: Task<Void, Never>?
    /// The boing of the last press on the dot. Only this one may show a
    /// checkmark: an old boing that waits in the outbox and gets delivered
    /// later is not what the user just sent.
    private var lastSentID: UUID?
    /// The press whose checkmark already showed, so a repeated ack is quiet.
    private var confirmedID: UUID?
    private var lingerTask: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var didStart = false
    private var didAskForNotifications = false

    private init() {
        transport = BoingTransport(store: store)
        #if DEBUG
        // Test hook: `-boing-forget-name` shows the first-start prompt again.
        if ProcessInfo.processInfo.arguments.contains("-boing-forget-name") {
            store.clearUserName()
        }
        #endif
        userName = store.userName ?? ""
    }

    // MARK: - Name

    /// The name the other iPhone shows in its notifications.
    func setUserName(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.setUserName(clean)
        userName = clean
        transport.announceNameChange()
        reloadWidgets()
    }

    // MARK: - Lifecycle

    func start() async {
        if !didStart {
            didStart = true
            transport.onEvent = { [weak self] event in
                Task { @MainActor in
                    self?.apply(event)
                }
            }
            transport.start()
            askForNotificationsSoon()
            // A tapped notification wakes the app; UIKit is still restoring
            // the window at that moment, so the sheet waits until it is done.
            activationObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.openPendingReplySoon() }
            }
        } else if didAskForNotifications {
            notificationsAllowed = await BoingNotifications.ensureAuthorization()
        }
        transport.recheckLocalNetwork()
    }

    /// Asks after the first frame instead of on top of it.
    private func askForNotificationsSoon() {
        guard !didAskForNotifications else { return }
        didAskForNotifications = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self else { return }
            self.notificationsAllowed = await BoingNotifications.ensureAuthorization()
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            Task { await start() }
        case .background:
            beginLinger()
        default:
            break
        }
    }

    // MARK: - Sending

    func send() {
        BoingLog.app.info("send tapped")
        sentCount += 1
        // A new press starts a new search, so the old confirmation goes away.
        deliveredTask?.cancel()
        isDelivered = false
        lastSentID = transport.sendBoing()
        reloadWidgets()
    }

    /// Sends the answer to a boing: when this device will boing back.
    func sendPlan(_ plan: BoingPlan) {
        BoingLog.app.info("planned boing sent")
        sentCount += 1
        deliveredTask?.cancel()
        isDelivered = false
        lastSentID = transport.sendBoing(plan: plan)
        BoingNotifications.scheduleReminder(for: plan)
        reloadWidgets()
    }

    // MARK: - Reply

    /// Opens the answer sheet for a boing, e.g. after a tap on its notification.
    func openReply(for id: UUID) {
        guard hasAppeared, !needsUserName, UIApplication.shared.applicationState == .active else {
            pendingReplyID = id
            openPendingReplySoon()
            return
        }
        guard let boing = store.received(withID: id) ?? store.latestReceived() else { return }
        replyingTo = boing
    }

    /// RootView is on screen; a tap that arrived during launch can open now.
    func viewAppeared() {
        hasAppeared = true
        openPendingReplySoon()
    }

    /// The name prompt is gone. A tap that waited behind it opens now, so a
    /// notification from the very first start is not lost.
    func namePromptDismissed() {
        hasAppeared = true
        openPendingReplySoon()
    }

    /// Gives UIKit a moment to finish restoring the window after the app comes
    /// up from the notification, then shows the question.
    private func openPendingReplySoon() {
        guard pendingReplyID != nil else { return }
        pendingReplyTask?.cancel()
        pendingReplyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flushPendingReply()
        }
    }

    private func flushPendingReply() {
        guard let id = pendingReplyID else { return }
        guard hasAppeared,
              !needsUserName,
              UIApplication.shared.applicationState == .active else { return }
        pendingReplyID = nil
        guard let boing = store.received(withID: id) ?? store.latestReceived() else { return }
        replyingTo = boing
    }

    func endReply() {
        replyingTo = nil
    }


    private func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Events

    private func apply(_ event: BoingTransport.Event) {
        switch event {
        case let .peers(peers):
            self.peers = peers
            BoingLog.app.info("peers: \(peers.map(\.name).joined(separator: ", "), privacy: .public)")
            reloadWidgets()

        case let .delivered(id):
            // Acks for older boings come back on every reconnect; only the
            // press the user just made earns a checkmark.
            guard id == lastSentID, id != confirmedID else { return }
            confirmedID = id
            showDeliveredCheck()

        case let .localNetworkDenied(denied):
            BoingLog.app.info("local network denied: \(denied, privacy: .public)")
            localNetworkDenied = denied

        case let .received(boing):
            BoingLog.app.info("received boing from \(boing.senderName, privacy: .public)")
            incoming = boing
            receivedCount += 1
            reloadWidgets()

            if UIApplication.shared.applicationState != .active {
                BoingNotifications.post(boing)
            }

            hideTask?.cancel()
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
                    self?.incoming = nil
                }
            }
        }
    }

    // MARK: - Delivery

    /// The checkmark means the other device has the boing. It stays for a
    /// moment, then the status text is back in charge.
    private func showDeliveredCheck() {
        deliveredTask?.cancel()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.72)) {
            isDelivered = true
        }
        deliveredTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                self?.isDelivered = false
            }
        }
    }

    // MARK: - Background

    /// Keeps the connection alive for a short while after leaving the app so a
    /// boing can still arrive and become a notification.
    private func beginLinger() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "boing.linger") { [weak self] in
            self?.endLinger()
        }
        lingerTask?.cancel()
        lingerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled else { return }
            self?.endLinger()
        }
    }

    private func endLinger() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Called by the background refresh task: listen for a moment, then stop.
    func performBackgroundRefresh() async {
        await start()
        try? await Task.sleep(for: .seconds(18))
    }
}
