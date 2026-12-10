import BackgroundTasks
import Foundation

/// Asks iOS for a short background window so a boing can still arrive while the
/// app is closed. iOS decides when (and whether) that window happens.
enum BackgroundRefresh {
    static let identifier = "com.noahsapps.Boing.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 10 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator does not support background refresh. The app still
            // works there, it just cannot be woken up while closed.
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()

        let completion = Completion()
        let work = Task {
            let model = await BoingModel.shared
            await model.performBackgroundRefresh()
            completion.finish(task, success: true)
        }
        task.expirationHandler = {
            work.cancel()
            completion.finish(task, success: false)
        }
    }

    /// Guards against completing a task twice.
    private final class Completion: @unchecked Sendable {
        private let lock = NSLock()
        private var isDone = false

        func finish(_ task: BGTask, success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !isDone else { return }
            isDone = true
            task.setTaskCompleted(success: success)
        }
    }
}
