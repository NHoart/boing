import AppIntents
import WidgetKit

/// The action behind the widget's blue dot.
///
/// It runs inside the widget extension in the background: `openAppWhenRun` is
/// false, so a tap sends over the network without bringing the app up.
struct BoingSendIntent: AppIntent {
    static let title: LocalizedStringResource = "boing senden"
    static let description = IntentDescription("Schickt ein Huhu direkt aus dem Widget.")
    static var openAppWhenRun: Bool { false }
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        await BoingQuickSend.send()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
