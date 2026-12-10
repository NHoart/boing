import Foundation
import UserNotifications

/// Local notifications keep a boing visible when the app is not on screen.
enum BoingNotifications {
    @discardableResult
    static func ensureAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    /// One reminder at a time, so a new answer replaces the old one.
    private static let reminderID = "boing.reminder"

    /// Reminds the user when the time they picked for their own boing is there.
    static func scheduleReminder(for plan: BoingPlan) {
        let interval = plan.dueAt.timeIntervalSinceNow
        guard interval > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "boing jetzt!"
        content.body = "Deine Zeit ist um. Tippe den Punkt für dein Huhu."
        content.sound = .default
        content.threadIdentifier = "boing.reminder"

        // A time in the running minute is only a second or two away.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false)
        let request = UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    static func post(_ boing: ReceivedBoing) {
        let content = UNMutableNotificationContent()
        content.title = boing.text
        content.body = boing.plan == nil
            ? "boing von \(boing.senderName) · tippen zum Antworten"
            : "Antwort von \(boing.senderName)"
        content.sound = .default
        content.threadIdentifier = "boing"
        content.userInfo = ["boingID": boing.id.uuidString]

        let request = UNNotificationRequest(identifier: boing.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
