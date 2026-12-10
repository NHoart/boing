import UIKit
import XCTest

/// Proves the promises the app is built around: the dot sends, a boing still
/// becomes a notification in the background, a tap opens the answer, and the
/// chosen time is kept.
final class BoingUITests: XCTestCase {
    private var app: XCUIApplication!
    private var springboard: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    override func tearDownWithError() throws {
        if app.state == .runningForeground || app.state == .runningBackground {
            XCUIDevice.shared.press(.home)
        }
    }

    // MARK: - Der Punkt

    func testASendFromDot() throws {
        // The app keeps the real press visible for a moment after the tap, so
        // the sink can be inspected from the outside.
        app.launchArguments = ["-boing-capture-press"]
        launchApp()

        let dot = app.buttons["boing.dot"]
        XCTAssertTrue(dot.waitForExistence(timeout: 10), "Der blaue Punkt ist nicht da: \(dotCandidates())")
        let headline = app.staticTexts["boing.status.headline"]
        let detail = app.staticTexts["boing.status.detail"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Noch kein Gerät im WLAN.")
        XCTAssertTrue(detail.label.contains("Öffne boing."), "Startstatus: \(detail.label)")
        XCTAssertEqual(dot.value as? String, "bereit", "Der Punkt startet nicht in der Ruhelage.")

        let rest = dot.frame
        XCTAssertGreaterThan(rest.width, 180, "Der Punkt ist zu klein: \(rest)")

        // The simulator dims its screen after a long idle stretch, and the
        // first touch only wakes it. Wake it up before taking the rest state
        // and pressing, so neither lands on a dimmed screen.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        Thread.sleep(forTimeInterval: 0.4)

        let restScreenshot = XCUIScreen.main.screenshot()
        let restImage = try XCTUnwrap(restScreenshot.image.cgImage)
        let restShot = XCTAttachment(screenshot: restScreenshot)
        restShot.name = "Punkt in Ruhe"
        restShot.lifetime = .keepAlways
        add(restShot)

        // Click it. The app holds the pressed look for a moment, so the test
        // can see the sink.
        dot.press(forDuration: 0.4)
        // Long enough for the release ripple to fade, so the capture shows
        // only the pressed button.
        Thread.sleep(forTimeInterval: 1.2)

        XCTAssertEqual(dot.value as? String, "gedrückt", "Der Klick setzt den Punkt nicht in den gedrückten Zustand.")

        let pressedScreenshot = XCUIScreen.main.screenshot()
        let pressedImage = try XCTUnwrap(pressedScreenshot.image.cgImage)
        let sinkShot = XCTAttachment(screenshot: pressedScreenshot)
        sinkShot.name = "Punkt beim Drücken"
        sinkShot.lifetime = .keepAlways
        add(sinkShot)

        // A point just inside the top edge is blue at rest and background
        // while pressed, because the whole cap travels down into the surface.
        let window = app.windows.firstMatch.frame
        let sample = CGPoint(x: rest.midX, y: rest.minY + rest.height * 0.035)
        let restPixel = color(in: restImage, at: sample, scale: CGFloat(restImage.width) / window.width)
        let pressPixel = color(in: pressedImage, at: sample, scale: CGFloat(pressedImage.width) / window.width)
        XCTAssertTrue(
            isDotBlue(restPixel),
            "Der Prüfpunkt liegt in der Ruhelage nicht auf dem Punkt: \(String(describing: restPixel))"
        )
        XCTAssertFalse(
            isDotBlue(pressPixel),
            "Der Punkt ist beim Drücken nicht eingesunken: \(String(describing: pressPixel))"
        )

        // The cap must stay exactly as wide while it travels down: a squashed
        // cap would grow sideways. Measured through the middle of the dot.
        let scale = CGFloat(restImage.width) / window.width
        let row = Int(rest.midY * scale)
        let columns = Int(rest.minX * scale)...Int(rest.maxX * scale)
        let restWidth = try XCTUnwrap(
            blueRunWidth(in: restImage, atY: row, columns: columns),
            "Der Punkt fehlt in der Ruheaufnahme."
        )
        let pressedWidth = try XCTUnwrap(
            blueRunWidth(in: pressedImage, atY: row, columns: columns),
            "Der Punkt fehlt beim Drücken."
        )
        XCTAssertEqual(
            pressedWidth, restWidth, accuracy: 20,
            "Der Punkt wird beim Drücken breiter oder schmaler: \(pressedWidth) statt \(restWidth) px"
        )

        // And it comes back up afterwards.
        let back = Date().addingTimeInterval(8)
        while Date() < back, (dot.value as? String) != "bereit" {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertEqual(dot.value as? String, "bereit", "Der Punkt bleibt nach dem Loslassen gedrückt.")
        XCTAssertEqual(dot.frame.height, rest.height, accuracy: 2, "Der Punkt ist nach dem Loslassen nicht wieder in der Ruhelage: \(dot.debugDescription)")
        XCTAssertEqual(dot.frame.width, rest.width, accuracy: 2, "Der Punkt ist nach dem Loslassen nicht wieder rund: \(dot.debugDescription)")

        // The click queues a boing: with no other device around it waits.
        let waiting = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "wartet"),
            evaluatedWith: detail
        )
        wait(for: [waiting], timeout: 8)

        // And it has to leave over the real WLAN protocol once a device shows up.
        let probe = BoingProbe()
        let delivered = expectation(description: "boing over TCP")
        let received = Locked<String?>(nil)
        let sender = Locked<String?>(nil)
        probe.onEnvelope = { envelope in
            guard envelope.kind == .boing, let body = envelope.text else { return }
            probe.acknowledge(envelope)
            // A time answer from an earlier test run can still wait in the
            // outbox; this test is about the dot.
            guard body == "Huhu 👋🏼" else { return }
            sender.withLock { $0 = envelope.senderName }
            let first = received.withLock { value -> Bool in
                guard value == nil else { return false }
                value = body
                return true
            }
            if first { delivered.fulfill() }
        }
        probe.start()
        wait(for: [delivered], timeout: 30)
        XCTAssertEqual(received.withLock { $0 }, "Huhu 👋🏼", "Der Punkt hat kein Huhu verschickt.")
        // The name the app sends is what the other iPhone shows in the
        // notification, so it must be the chosen one, not the device.
        let sentName = try XCTUnwrap(sender.withLock { $0 }, "Das Huhu hat keinen Absendernamen.")
        XCTAssertFalse(sentName.isEmpty, "Das Huhu hat keinen Absendernamen.")
        XCTAssertNotEqual(sentName, "iPhone", "Das Huhu nennt noch das Gerät statt des Namens.")
        XCTAssertTrue(
            app.staticTexts["UITest-Peer"].waitForExistence(timeout: 10),
            "Das andere Gerät erscheint nicht in der App."
        )
        probe.stop()
    }

    // MARK: - Mitteilung

    func testBNotificationWhileBackgrounded() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))
        XCTAssertFalse(
            app.buttons
                .matching(NSPredicate(format: "label CONTAINS %@", "Mitteilungen einschalten"))
                .firstMatch.exists,
            "Mitteilungen sind für boing. nicht erlaubt."
        )

        // The same run proves that a tap queues a boing before the app leaves
        // the foreground.
        let dot = app.buttons["boing.dot"]
        XCTAssertTrue(dot.waitForExistence(timeout: 10))
        dot.press(forDuration: 0.4)
        let queued = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "wartet"),
            evaluatedWith: app.staticTexts["boing.status.detail"]
        )
        wait(for: [queued], timeout: 8)

        let peer = makePeer("UITest-Peer")
        goHome()
        peer.send()
        wait(for: [peer.acked], timeout: 30)

        // The notification has to be visible, not merely scheduled: look at the
        // delivered banner, and fall back to Notification Center. It must name
        // this run's sender, not an earlier one.
        let showsNotification = NSPredicate(
            format: "(label CONTAINS %@ OR value CONTAINS %@) AND (label CONTAINS %@ OR value CONTAINS %@)",
            "Huhu", "Huhu", peer.name, peer.name
        )
        var signal = "Banner"
        let notification = springboard.descendants(matching: .any).matching(showsNotification).firstMatch
        if !notification.waitForExistence(timeout: 10) {
            signal = "Mitteilungszentrale"
            openNotificationCenter()
        }
        XCTAssertTrue(
            notification.waitForExistence(timeout: 10),
            "Keine zugestellte Mitteilung von \(peer.name) sichtbar (\(signal)). Springboard:\n\(springboard.debugDescription)"
        )
        print("boing UI-Test: Mitteilung gefunden über \(signal)")

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Mitteilung über \(signal)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - Antwort

    /// The whole answer chain: a boing arrives in the background, its
    /// notification opens the app and the answer sheet, and the pick leaves as
    /// "boing in 10 Minuten" to the other device.
    func testCNotificationTapOpensAnswer() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))

        let peer = makePeer()
        try openAnswerSheetFromNotification(peer)

        peer.arm()
        app.buttons["boing.reply.minutes.10"].tap()
        wait(for: [peer.answered], timeout: 30)
        XCTAssertEqual(
            peer.answerText, "boing in 10 Minuten",
            "Das andere Gerät bekommt keine Zeit-Antwort."
        )
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForNonExistence(timeout: 5),
            "Das Antwort-Blatt bleibt nach dem Senden offen."
        )
    }

    /// Same chain, but the app is gone when the notification is tapped. iOS
    /// starts it cold, and the sheet must still appear.
    func testDColdStartFromNotification() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))

        let peer = makePeer()
        goHome()
        peer.send()
        wait(for: [peer.acked], timeout: 30)

        // The ack leaves before the notification is handed to iOS; wait until
        // the notification is really there, then close the app for good.
        let shown = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", peer.name, peer.name))
            .firstMatch
            .waitForExistence(timeout: 12)
        XCTAssertTrue(shown, "Die Mitteilung kommt nicht an, solange die App läuft.")

        // The app is gone now; the notification stays in Notification Center.
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "Die App läuft noch.")
        Thread.sleep(forTimeInterval: 1.5)

        try openNotification(named: peer.name)
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 20),
            "Ein Tipp auf die Mitteilung startet die App nicht."
        )
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForExistence(timeout: 20),
            "Kaltstart: „Wann boingst du?“ fehlt:\n\(app.debugDescription)"
        )

        // The other iPhone finds the fresh app instance, like it would on a
        // second device.
        peer.probe.reconnect()
        Thread.sleep(forTimeInterval: 2)

        peer.arm()
        app.buttons["boing.reply.minutes.10"].tap()
        wait(for: [peer.answered], timeout: 30)
        XCTAssertEqual(peer.answerText, "boing in 10 Minuten", "Kaltstart: keine Zeit-Antwort.")
    }

    // MARK: - Erinnerung

    /// The answer also leaves a local reminder at the chosen time.
    func testEReminderWhenTheTimeIsThere() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))

        let peer = makePeer()
        try openAnswerSheetFromNotification(peer)

        // One minute is the shortest preset; the reminder must come by itself.
        app.buttons["boing.reply.minutes.1"].tap()
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForNonExistence(timeout: 5),
            "Das Antwort-Blatt bleibt offen."
        )
        goHome()

        waitForReminder(timeout: 80)
    }

    /// The same reminder, but for a picked clock time: it has to come in that
    /// minute, not earlier and not later.
    func testGClockReminderAtThePickedTime() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))
        openAnswerSheetFromCard(makePeer())

        // Two minutes ahead leaves time to turn the wheels.
        let calendar = Calendar.current
        let target = try XCTUnwrap(calendar.date(byAdding: .minute, value: 2, to: Date()))
        let targetDate = calendar.date(
            bySettingHour: calendar.component(.hour, from: target),
            minute: calendar.component(.minute, from: target),
            second: 0,
            of: Date()
        ) ?? target
        let clockText = String(
            format: "%02d:%02d",
            calendar.component(.hour, from: targetDate),
            calendar.component(.minute, from: targetDate)
        )
        setClock(
            hour: calendar.component(.hour, from: targetDate),
            minute: calendar.component(.minute, from: targetDate)
        )

        let preview = app.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "boing bis \(clockText)"))
            .firstMatch
        XCTAssertTrue(
            preview.waitForExistence(timeout: 5),
            "Die Vorschau zeigt nicht \(clockText):\n\(app.debugDescription)"
        )

        app.buttons["boing.reply.clockSend"].tap()
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForNonExistence(timeout: 5),
            "Das Antwort-Blatt bleibt offen."
        )
        goHome()

        let shownAt = waitForReminder(timeout: 150)
        // The reminder must not come before the picked minute and not after it.
        XCTAssertGreaterThanOrEqual(
            shownAt, targetDate.addingTimeInterval(-5),
            "Die Erinnerung kam zu früh (Ziel \(clockText), angekommen \(Date()))."
        )
        XCTAssertLessThan(
            shownAt, targetDate.addingTimeInterval(65),
            "Die Erinnerung kam zu spät (Ziel \(clockText), angekommen \(Date()))."
        )
        print("boing UI-Test: Erinnerung für \(clockText) gesehen, Abweichung \(shownAt.timeIntervalSince(targetDate)) s")
    }

    // MARK: - Erster Start

    /// The very first start: the name prompt is on screen when the notification
    /// is tapped. The tap must wait behind it and open the question afterwards.
    func testFFirstStartKeepsTheTap() throws {
        app.launchArguments = ["-boing-forget-name"]
        app.launch()
        dismissSystemAlerts()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "boing. startet nicht.")

        let field = app.textFields["boing.onboarding.nameField"]
        XCTAssertTrue(
            field.waitForExistence(timeout: 10),
            "Der Namensdialog fehlt beim ersten Start:\n\(app.debugDescription)"
        )

        let peer = makePeer()
        goHome()
        peer.send()
        wait(for: [peer.acked], timeout: 30)
        try openNotification(named: peer.name)
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 15),
            "Ein Tipp auf die Mitteilung holt die App nicht nach vorn."
        )
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Der Namensdialog ist weg.")

        field.tap()
        field.typeText("UITest")
        app.buttons["boing.onboarding.continue"].tap()

        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForExistence(timeout: 15),
            "Nach dem Namen kommt „Wann boingst du?“ nicht:\n\(app.debugDescription)"
        )
    }

    // MARK: - Uhrzeit heute oder morgen

    /// The running minute counts as now. Only a time that passed today counts
    /// for tomorrow, and the sheet says so before the answer goes out.
    func testHClockMinuteTodayOrTomorrow() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))
        openAnswerSheetFromCard(makePeer())

        let calendar = Calendar.current
        let hint = app.staticTexts["boing.reply.tomorrow"]

        // A time from earlier today belongs to tomorrow, and the sheet says so.
        let past = try XCTUnwrap(calendar.date(byAdding: .minute, value: -5, to: Date()))
        setClock(
            hour: calendar.component(.hour, from: past),
            minute: calendar.component(.minute, from: past)
        )
        XCTAssertTrue(
            hint.waitForExistence(timeout: 5),
            "Der Hinweis auf morgen fehlt:\n\(app.debugDescription)"
        )

        // Wait for a young minute, so turning the wheels fits into it.
        while calendar.component(.second, from: Date()) > 20 {
            Thread.sleep(forTimeInterval: 1)
        }
        let now = Date()
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let clockText = String(format: "%02d:%02d", hour, minute)
        setClock(hour: hour, minute: minute)

        XCTAssertTrue(
            hint.waitForNonExistence(timeout: 5),
            "Der Hinweis auf morgen bleibt bei der laufenden Minute:\n\(app.debugDescription)"
        )
        let preview = app.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "boing bis \(clockText)"))
            .firstMatch
        XCTAssertTrue(
            preview.waitForExistence(timeout: 5),
            "Die Vorschau zeigt nicht \(clockText):\n\(app.debugDescription)"
        )

        app.buttons["boing.reply.clockSend"].tap()

        // The reminder must come right away, not tomorrow.
        waitForReminder(timeout: 45)
    }

    /// An answer that belongs to tomorrow says "morgen" on the other iPhone as
    /// well, not just the clock time.
    func testITomorrowAnswerSaysTomorrow() throws {
        launchApp()
        XCTAssertTrue(app.staticTexts["boing.status.headline"].waitForExistence(timeout: 10))

        let peer = makePeer()
        openAnswerSheetFromCard(peer)

        // A time from earlier today belongs to tomorrow.
        let calendar = Calendar.current
        let past = try XCTUnwrap(calendar.date(byAdding: .minute, value: -5, to: Date()))
        let clockText = String(
            format: "%02d:%02d",
            calendar.component(.hour, from: past),
            calendar.component(.minute, from: past)
        )
        setClock(
            hour: calendar.component(.hour, from: past),
            minute: calendar.component(.minute, from: past)
        )

        let preview = app.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "boing bis morgen \(clockText)"))
            .firstMatch
        XCTAssertTrue(
            preview.waitForExistence(timeout: 5),
            "Die Vorschau nennt morgen nicht:\n\(app.debugDescription)"
        )

        peer.arm()
        app.buttons["boing.reply.clockSend"].tap()
        wait(for: [peer.answered], timeout: 30)
        XCTAssertEqual(
            peer.answerText,
            "boing bis morgen \(clockText)",
            "Der Text an das andere iPhone nennt morgen nicht."
        )
    }

    // MARK: - Helpers

    /// A peer whose name belongs to this run, so an old notification or an old
    /// answer can never pass a check. Its probe stops after the test.
    private func makePeer(_ prefix: String = "Mama") -> Peer {
        let peer = Peer(name: "\(prefix) \(UUID().uuidString.prefix(8))")
        addTeardownBlock { peer.probe.stop() }
        return peer
    }

    /// Leaves the app for SpringBoard.
    private func goHome() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 10))
        Thread.sleep(forTimeInterval: 2)
    }

    /// Sends a boing while the app is in the background and opens its answer
    /// sheet through the notification.
    private func openAnswerSheetFromNotification(_ peer: Peer) throws {
        goHome()
        peer.send()
        wait(for: [peer.acked], timeout: 30)
        try openNotification(named: peer.name)
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 15),
            "Ein Tipp auf die Mitteilung holt die App nicht nach vorn."
        )
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForExistence(timeout: 15),
            "Die Frage „Wann boingst du?“ fehlt:\n\(app.debugDescription)"
        )
    }

    /// Opens the answer sheet through the card that shows an incoming boing.
    /// The notification tap has its own tests, so the card keeps these tests
    /// about the answer and the reminder simple.
    private func openAnswerSheetFromCard(_ peer: Peer) {
        peer.send()
        wait(for: [peer.acked], timeout: 30)
        let card = app.descendants(matching: .any)
            .matching(identifier: "boing.incoming.card")
            .firstMatch
        XCTAssertTrue(
            card.waitForExistence(timeout: 15),
            "Die Karte für das ankommende boing fehlt:\n\(app.debugDescription)"
        )
        card.tap()
        XCTAssertTrue(
            app.staticTexts["boing.reply.title"].waitForExistence(timeout: 10),
            "Die Frage „Wann boingst du?“ fehlt:\n\(app.debugDescription)"
        )
    }

    /// Waits for the local reminder and returns the moment it was seen. The
    /// banner is the normal case; the notification centre is the fallback.
    @discardableResult
    private func waitForReminder(timeout: TimeInterval) -> Date {
        let reminder = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "boing jetzt", "boing jetzt"))
            .firstMatch
        if !reminder.waitForExistence(timeout: timeout) { openNotificationCenter() }
        let seen = Date()
        XCTAssertTrue(
            reminder.waitForExistence(timeout: 15),
            "Keine Erinnerung. Springboard:\n\(springboard.debugDescription)"
        )
        return seen
    }

    /// Opens the compact time picker and turns it to `hour`:`minute`.
    private func setClock(hour: Int, minute: Int) {
        let clock = app.descendants(matching: .any)
            .matching(identifier: "boing.reply.clock")
            .firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 10), "Die Uhrzeit-Auswahl fehlt.")
        clock.tap()
        Thread.sleep(forTimeInterval: 1)

        let wheels = app.pickerWheels
        XCTAssertGreaterThan(wheels.count, 1, "Die Zeit-Räder fehlen:\n\(app.debugDescription)")
        set(wheels.element(boundBy: 0), to: hour)
        set(wheels.element(boundBy: 1), to: minute)

        let done = app.buttons["Fertig"].firstMatch
        if done.exists { done.tap() } else { app.staticTexts["boing.reply.title"].tap() }
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// Turns a time wheel to `value`. The wheel shows "20 Uhr", but the value
    /// to adjust to is the plain two-digit number.
    private func set(_ wheel: XCUIElement, to value: Int) {
        wheel.adjust(toPickerWheelValue: String(format: "%02d", value))
    }

    private func dotCandidates() -> String {
        app.descendants(matching: .any)
            .matching(identifier: "boing.dot")
            .allElementsBoundByIndex
            .map { "\($0.elementType.rawValue) \($0.frame) '\($0.label)' value=\(String(describing: $0.value))" }
            .joined(separator: " | ")
    }

    private func launchApp() {
        app.launch()
        dismissSystemAlerts()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "boing. startet nicht.")
        giveNameIfAsked()
    }

    /// The first start asks what the user is called; a test gives a name so the
    /// dot is reachable.
    private func giveNameIfAsked() {
        let field = app.textFields["boing.onboarding.nameField"]
        guard field.waitForExistence(timeout: 6) else { return }
        field.tap()
        field.typeText("UITest")
        app.buttons["boing.onboarding.continue"].tap()
        XCTAssertTrue(
            field.waitForNonExistence(timeout: 5),
            "Der Namensdialog geht nicht zu: \n\(app.debugDescription)"
        )
    }

    /// Taps "Erlauben" on whatever permission prompt the app shows (local
    /// network, notifications) until things stay quiet.
    private func dismissSystemAlerts() {
        var lastAlert = Date()
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let alert = currentAlert(), let button = allowButton(in: alert) {
                button.tap()
                lastAlert = Date()
            } else if Date().timeIntervalSince(lastAlert) > 5 {
                return
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    private func currentAlert() -> XCUIElement? {
        let system = springboard.alerts.firstMatch
        if system.exists { return system }
        let local = app.alerts.firstMatch
        if local.exists { return local }
        return nil
    }

    private func allowButton(in alert: XCUIElement) -> XCUIElement? {
        for title in ["Erlauben", "Allow", "Zulassen", "OK"] {
            let button = alert.buttons[title]
            if button.exists { return button }
        }
        return nil
    }

    /// Opens the notification. A tap on a grouped notification may only expand
    /// the group, so a second tap follows when the app stays away.
    private func openNotification(named senderName: String) throws {
        try tapNotification(named: senderName)
        if app.wait(for: .runningForeground, timeout: 8) { return }
        try tapNotification(named: senderName)
    }

    /// Taps the notification that names this run's sender. Prefers the banner,
    /// then Notification Center. Taps the small text of the notification, not a
    /// container that covers the whole screen.
    private func tapNotification(named senderName: String) throws {
        let predicate = NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", senderName, senderName
        )
        let query = springboard.descendants(matching: .any).matching(predicate)

        var target = smallestHittable(in: query)
        var tries = 0
        while target == nil, tries < 12 {
            Thread.sleep(forTimeInterval: 0.25)
            target = smallestHittable(in: query)
            tries += 1
        }
        if target == nil {
            openNotificationCenter()
            var ncTries = 0
            while target == nil, ncTries < 12 {
                target = smallestHittable(in: query)
                if target == nil {
                    Thread.sleep(forTimeInterval: 0.5)
                    ncTries += 1
                }
            }
        }

        let found = try XCTUnwrap(
            target,
            "Keine Mitteilung von \(senderName) sichtbar. Springboard:\n\(springboard.debugDescription)"
        )
        found.tap()
    }

    /// The notification line itself is the smallest element that carries the
    /// sender name; a container would swallow the tap.
    private func smallestHittable(in query: XCUIElementQuery) -> XCUIElement? {
        var best: XCUIElement?
        var bestArea = CGFloat.greatestFiniteMagnitude
        for index in 0..<min(query.count, 40) {
            let element = query.element(boundBy: index)
            guard element.exists, element.isHittable else { continue }
            let frame = element.frame
            guard frame.height > 12, frame.width > 40 else { continue }
            let area = frame.width * frame.height
            if area < bestArea {
                bestArea = area
                best = element
            }
        }
        return best
    }

    private func openNotificationCenter() {
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.005))
        let end = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8))
        start.press(forDuration: 0.05, thenDragTo: end)
        Thread.sleep(forTimeInterval: 1.0)
    }

    /// The widest uninterrupted blue run in one screenshot row, in pixels.
    /// The white rim of the cap splits the run from the backdrop glow.
    private func blueRunWidth(in image: CGImage, atY y: Int, columns: ClosedRange<Int>) -> Int? {
        let width = image.width
        guard y >= 0, y < image.height, columns.lowerBound >= 0, columns.upperBound < width else {
            return nil
        }
        var row = [UInt8](repeating: 0, count: width * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &row,
                  width: width,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(
            image,
            in: CGRect(
                x: 0,
                y: CGFloat(-(image.height - y)),
                width: CGFloat(width),
                height: CGFloat(image.height)
            )
        )
        var longest = 0
        var current = 0
        for x in columns {
            let index = x * 4
            let r = Double(row[index]) / 255
            let g = Double(row[index + 1]) / 255
            let b = Double(row[index + 2]) / 255
            if b > 0.45, b - r > 0.25, b - g > 0.12 {
                current += 1
                longest = max(longest, current)
            } else {
                current = 0
            }
        }
        return longest > 0 ? longest : nil
    }

    private func color(
        in image: CGImage,
        at point: CGPoint,
        scale: CGFloat
    ) -> (r: Double, g: Double, b: Double)? {
        let x = Int((point.x * scale).rounded())
        let y = Int((point.y * scale).rounded())
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixel,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(
            image,
            in: CGRect(
                x: CGFloat(-x),
                y: CGFloat(-(image.height - y)),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    /// The dot is the only saturated blue on screen; the glow behind it is not
    /// bright enough to pass.
    private func isDotBlue(_ pixel: (r: Double, g: Double, b: Double)?) -> Bool {
        guard let pixel else { return false }
        return pixel.b > 0.7 && pixel.b - pixel.r > 0.3
    }
}

/// The other iPhone for one test. It acknowledges every boing the app sends
/// and records the first answer that arrives after `arm()`.
private final class Peer {
    let name: String
    let probe = BoingProbe()
    /// Fulfilled when the app acknowledged this peer's boing.
    let acked = XCTestExpectation(description: "ack from app")
    /// Fulfilled by the first answer after `arm()`.
    let answered = XCTestExpectation(description: "answer over TCP")

    private let boingID = UUID()
    private let gotAck = Locked(false)
    private let answer = Locked<String?>(nil)
    private let armed = Locked(false)

    init(name: String) {
        self.name = name
        probe.peerName = name
        probe.onEnvelope = { [weak self] envelope in
            guard let self else { return }
            switch envelope.kind {
            case .boing:
                self.probe.acknowledge(envelope)
                guard self.armed.withLock({ $0 }),
                      let text = envelope.text,
                      text != "Huhu 👋🏼" else { return }
                let first = self.answer.withLock { value -> Bool in
                    guard value == nil else { return false }
                    value = text
                    return true
                }
                if first { self.answered.fulfill() }

            case .ack:
                guard envelope.id == self.boingID else { return }
                let first = self.gotAck.withLock { value -> Bool in
                    guard !value else { return false }
                    value = true
                    return true
                }
                if first { self.acked.fulfill() }

            case .hello:
                break
            }
        }
    }

    /// Sends a boing from this peer and finds the app.
    func send() {
        probe.start()
        probe.sendBoing(id: boingID, senderName: name)
    }

    /// Starts recording answers. Call right before the sheet sends one.
    func arm() {
        armed.withLock { $0 = true }
    }

    var answerText: String? {
        answer.withLock { $0 }
    }
}

/// Small thread-safe box for state the probe writes on its own queue.
private final class Locked<Value> {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
