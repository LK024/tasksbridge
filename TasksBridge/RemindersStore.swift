import EventKit

/// Wrapper around EventKit limited to what TasksBridge needs.
/// TasksBridge only touches the Reminders lists it created itself.
@MainActor
final class RemindersStore {
    let store = EKEventStore()

    var authorizationStatus: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .reminder) }
    var hasAccess: Bool { authorizationStatus == .fullAccess }

    func requestAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToReminders()
        } catch {
            log.error("Reminders access request failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Account where new lists go: the one of the default Reminders list (normally iCloud).
    var preferredSource: EKSource? {
        if let source = store.defaultCalendarForNewReminders()?.source { return source }
        return store.sources.first { $0.sourceType == .calDAV && !$0.calendars(for: .reminder).isEmpty }
            ?? store.sources.first { $0.sourceType == .local }
    }

    func list(withID id: String) -> EKCalendar? {
        guard let calendar = store.calendar(withIdentifier: id), calendar.allowedEntityTypes.contains(.reminder) else { return nil }
        return calendar
    }

    func makeList(title: String) throws -> EKCalendar {
        guard let source = preferredSource else { throw BridgeError.noReminderSource }
        let calendar = EKCalendar(for: .reminder, eventStore: store)
        calendar.title = title
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    func saveList(_ calendar: EKCalendar) throws {
        try store.saveCalendar(calendar, commit: true)
    }

    func removeList(_ calendar: EKCalendar) throws {
        try store.removeCalendar(calendar, commit: true)
    }

    func reminders(in calendars: [EKCalendar]) async -> [EKReminder] {
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForReminders(in: calendars)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
        }
    }

    func newReminder(in calendar: EKCalendar) -> EKReminder {
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        return reminder
    }

    func save(_ reminder: EKReminder) throws {
        try store.save(reminder, commit: false)
    }

    func remove(_ reminder: EKReminder) throws {
        try store.remove(reminder, commit: false)
    }

    func commit() throws {
        try store.commit()
    }

    /// Drops uncommitted changes left behind by a failed sync.
    func rollback() {
        store.reset()
    }
}
