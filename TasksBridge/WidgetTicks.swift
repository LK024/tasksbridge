import EventKit
import Foundation

/// Listens for the widget's "task ticked" signal (a Darwin notification, the one channel a sandboxed
/// widget can use to reach the app) and calls `handler` on the main queue.
final class DarwinObserver {
    private let name: String
    private let handler: () -> Void

    init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { me.handler() }
            },
            name as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(),
                                           CFNotificationName(name as CFString), nil)
    }
}

extension SyncEngine {
    /// Ticks the reminder linked to a Google task. The usual Reminders → Google path then sends
    /// the completion to Google. Returns false when the task has no reminder (yet).
    func tickReminder(forTask taskID: String) -> Bool {
        guard let reminderID = state.tasks[taskID]?.reminderID,
              let reminder = reminders.store.calendarItem(withIdentifier: reminderID) as? EKReminder else { return false }
        guard !reminder.isCompleted else { return true }
        reminder.isCompleted = true
        do {
            try reminders.store.save(reminder, commit: true)
            return true
        } catch {
            log.error("Ticking reminder failed: \(error.localizedDescription)")
            return false
        }
    }
}
