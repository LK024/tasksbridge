import EventKit
import Foundation

// MARK: - Persistent state

struct GoogleListInfo: Codable, Hashable, Identifiable {
    let id: String
    let title: String
}

struct ListRecord: Codable {
    var calendarID: String
    var title: String
    /// Start time of the last successful fetch, used as `updatedMin` next time.
    var lastFetch: Date?
}

struct TaskRecord: Codable {
    var listID: String
    var reminderID: String?
    var title: String
    var notes: String?
    var parentID: String?
    /// "YYYY-MM-DD"
    var due: String?
    var isCompleted: Bool
    var completedAt: Date?
    /// Stored in the reminder's URL field; also used to find the reminder again if its identifier changes.
    var link: String
    /// Completion state both sides agreed on at the end of the last sync.
    var syncedCompleted: Bool

    init(task: GTask, listID: String, previous: TaskRecord?) {
        self.listID = listID
        reminderID = previous?.reminderID
        title = task.title ?? ""
        notes = task.notes
        parentID = task.parent
        due = task.due.map { String($0.prefix(10)) }
        isCompleted = task.isCompleted
        completedAt = RFC3339.date(from: task.completed)
        link = task.webViewLink ?? "tasksbridge://task/\(task.id)"
        syncedCompleted = previous?.syncedCompleted ?? task.isCompleted
    }
}

struct SyncState: Codable {
    var lists: [String: ListRecord] = [:]
    var tasks: [String: TaskRecord] = [:]
    var googleLists: [GoogleListInfo] = []
    var lastFullSync: Date?

    private static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TasksBridge", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    static func load() -> SyncState {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else { return SyncState() }
        return state
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: Self.fileURL, options: .atomic)
        } catch {
            log.error("Saving state failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Engine

/// Google Tasks → Reminders, plus completion changes made in Reminders → Google.
/// Google is the source of truth for everything else: edits made in Reminders are overwritten.
@MainActor
final class SyncEngine {
    struct Summary {
        let lists: Int
        let openTasks: Int
        let pushedToGoogle: Int
        /// True when nothing had changed and the local pass was skipped.
        let light: Bool
    }

    /// Set whenever the Reminders database changes (by us, the user or iCloud).
    /// While false and Google has nothing new, a sync skips reading and rewriting reminders.
    var remindersChanged = true

    private let api: GoogleTasksAPI
    let reminders: RemindersStore
    private(set) var state = SyncState.load()
    private let fullSyncInterval: TimeInterval = 6 * 3600

    init(api: GoogleTasksAPI, reminders: RemindersStore) {
        self.api = api
        self.reminders = reminders
    }

    func run(excludedListIDs: Set<String>) async throws -> Summary {
        guard reminders.hasAccess else { throw BridgeError.remindersAccessDenied }

        let started = Date()
        let googleLists = try await api.taskLists()
        let listInfo = googleLists.map { GoogleListInfo(id: $0.id, title: $0.title) }
        let listInfoChanged = listInfo != state.googleLists
        state.googleLists = listInfo
        let enabled = googleLists.filter { !excludedListIDs.contains($0.id) }

        do {
            let (calendars, listsChanged) = try syncLists(enabled)
            // The list mapping must survive even if the task phase fails.
            if listsChanged || listInfoChanged { state.save() }
            let summary = try await syncTasks(enabled, calendars: calendars, force: listsChanged)
            log.info("Sync done in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s, light: \(summary.light)")
            return summary
        } catch {
            reminders.rollback()
            remindersChanged = true // make sure the next run does the full local pass
            throw error
        }
    }

    /// True when a reminder's completion was toggled in Reminders and not yet sent to Google.
    func hasPendingAppleChanges() async -> Bool {
        let calendars = state.lists.values.compactMap { reminders.list(withID: $0.calendarID) }
        let byID = Dictionary(await reminders.reminders(in: calendars).map { ($0.calendarItemIdentifier, $0) },
                              uniquingKeysWith: { first, _ in first })
        return state.tasks.values.contains { record in
            guard let id = record.reminderID, let reminder = byID[id] else { return false }
            return reminder.isCompleted != record.syncedCompleted
        }
    }

    // MARK: Lists

    /// Returns the Reminders list for each enabled Google list, and whether any list was added, removed or renamed.
    private func syncLists(_ enabled: [GTaskList]) throws -> ([String: EKCalendar], Bool) {
        let enabledIDs = Set(enabled.map(\.id))
        var changed = false

        // Lists deleted on Google or excluded in settings: remove the Reminders list we created.
        for (listID, record) in state.lists where !enabledIDs.contains(listID) {
            if let calendar = reminders.list(withID: record.calendarID) { try reminders.removeList(calendar) }
            state.lists[listID] = nil
            state.tasks = state.tasks.filter { $0.value.listID != listID }
            changed = true
        }

        var calendars: [String: EKCalendar] = [:]
        for list in enabled {
            if let record = state.lists[list.id], let calendar = reminders.list(withID: record.calendarID) {
                if calendar.title != list.title {
                    calendar.title = list.title
                    try reminders.saveList(calendar)
                    state.lists[list.id]?.title = list.title
                    changed = true
                }
                calendars[list.id] = calendar
            } else {
                // New list, or the user deleted ours in Reminders: (re)create it and refetch everything.
                changed = true
                let calendar = try reminders.makeList(title: list.title)
                state.lists[list.id] = ListRecord(calendarID: calendar.calendarIdentifier, title: list.title, lastFetch: nil)
                for (taskID, record) in state.tasks where record.listID == list.id {
                    state.tasks[taskID]?.reminderID = nil
                }
                calendars[list.id] = calendar
            }
        }
        return (calendars, changed)
    }

    // MARK: Tasks

    private func syncTasks(_ enabled: [GTaskList], calendars: [String: EKCalendar], force: Bool) async throws -> Summary {
        var s = state
        let now = Date()
        let fullSync = s.lastFullSync.map { now.timeIntervalSince($0) > fullSyncInterval } ?? true

        // 1. Fetch from Google (only what changed since the last fetch, except on a full sync).
        var fetchedAnything = false
        var removed: [String: TaskRecord] = [:]
        var googleToggled = Set<String>()
        func remove(_ taskID: String) {
            if let record = s.tasks.removeValue(forKey: taskID) { removed[taskID] = record }
        }

        for list in enabled {
            guard let listRecord = s.lists[list.id] else { continue }
            let full = fullSync || listRecord.lastFetch == nil
            let fetchStart = Date()
            let since = full ? nil : listRecord.lastFetch?.addingTimeInterval(-120)
            let tasks = try await api.tasks(listID: list.id, updatedMin: since)
            if full || !tasks.isEmpty { fetchedAnything = true }

            if full {
                let seen = Set(tasks.map(\.id))
                for (taskID, record) in s.tasks where record.listID == list.id && !seen.contains(taskID) {
                    remove(taskID)
                }
            }
            for task in tasks {
                if task.deleted == true { remove(task.id); continue }
                let previous = s.tasks[task.id] ?? removed.removeValue(forKey: task.id)
                let record = TaskRecord(task: task, listID: list.id, previous: previous)
                if let previous, record.isCompleted != previous.syncedCompleted { googleToggled.insert(task.id) }
                s.tasks[task.id] = record
            }
            s.lists[list.id]?.lastFetch = fetchStart
        }
        if fullSync { s.lastFullSync = now }

        // Nothing new on Google and nothing touched in Reminders: skip the local pass and the disk write.
        // (Only `lastFetch` moved; losing it on quit just means a slightly larger fetch next launch.)
        guard force || fetchedAnything || remindersChanged else {
            state = s
            return summary(of: s, lists: calendars.count, pushed: 0, light: true)
        }
        remindersChanged = false // set before reading, so changes made from now on trigger another pass

        // 2. Current reminders in our lists.
        let existing = await reminders.reminders(in: Array(calendars.values))
        let byID = Dictionary(existing.map { ($0.calendarItemIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let byURL = Dictionary(existing.compactMap { r in r.url.map { ($0.absoluteString, r) } }, uniquingKeysWith: { first, _ in first })
        func reminder(for record: TaskRecord) -> EKReminder? {
            if let id = record.reminderID, let r = byID[id] { return r }
            return byURL[record.link]
        }

        // 3. Completion toggled in Reminders since the last sync.
        //    (Fetching from Google never changes `syncedCompleted`, so this still compares against the last agreed state.)
        var applePending: [String: Bool] = [:]
        for (taskID, record) in s.tasks {
            if let r = reminder(for: record), r.isCompleted != record.syncedCompleted {
                applePending[taskID] = r.isCompleted
            }
        }

        // 4. Send Reminders completions to Google. If Google changed the same task too, Google wins.
        var pushed = 0
        for (taskID, completed) in applePending where !googleToggled.contains(taskID) {
            guard let record = s.tasks[taskID] else { continue } // deleted on Google meanwhile
            if record.isCompleted != completed {
                let updated = try await api.setCompleted(completed, taskID: taskID, listID: record.listID)
                s.tasks[taskID] = TaskRecord(task: updated, listID: record.listID, previous: record)
                pushed += 1
            }
        }

        // 5. Write to Reminders.
        var written: [(String, EKReminder)] = []
        for (taskID, record) in s.tasks {
            guard let calendar = calendars[record.listID] else { continue }
            let r = reminder(for: record) ?? reminders.newReminder(in: calendar)
            apply(record, title: displayTitle(record, in: s), calendar: calendar, to: r)
            if r.isNew || r.hasChanges { try reminders.save(r) }
            written.append((taskID, r))
        }
        for (taskID, record) in removed where s.tasks[taskID] == nil {
            if let r = reminder(for: record) { try reminders.remove(r) }
        }
        try reminders.commit()

        for (taskID, r) in written {
            s.tasks[taskID]?.reminderID = r.calendarItemIdentifier
            if let completed = s.tasks[taskID]?.isCompleted { s.tasks[taskID]?.syncedCompleted = completed }
        }
        state = s
        state.save()
        return summary(of: s, lists: calendars.count, pushed: pushed, light: false)
    }

    private func summary(of s: SyncState, lists: Int, pushed: Int, light: Bool) -> Summary {
        Summary(lists: lists, openTasks: s.tasks.values.filter { !$0.isCompleted }.count, pushedToGoogle: pushed, light: light)
    }

    /// Open tasks with a date before `end`, as agenda items. Overdue ones are placed on today.
    func agendaTasks(until end: Date) -> [AgendaEvent] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let listTitles = Dictionary(state.googleLists.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return state.tasks.compactMap { taskID, record in
            guard !record.isCompleted, let due = record.due, let day = Self.localDay(due), day < end else { return nil }
            let overdue = day < today
            let start = overdue ? today : day
            return AgendaEvent(
                id: "task|" + taskID,
                title: displayTitle(record, in: state),
                start: start,
                end: calendar.date(byAdding: .day, value: 1, to: start) ?? start,
                isAllDay: true,
                calendarTitle: listTitles[record.listID] ?? "Tasks",
                colorHex: "#1A73E8",
                link: record.link,
                isTask: true,
                overdueNote: overdue ? "Scaduta · " + day.formatted(.dateTime.day().month(.abbreviated)) : nil
            )
        }
    }

    private static func localDay(_ ymd: String) -> Date? {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private func displayTitle(_ record: TaskRecord, in state: SyncState) -> String {
        let title = record.title.isEmpty ? "(senza titolo)" : record.title
        guard let parentID = record.parentID, let parent = state.tasks[parentID], !parent.title.isEmpty else { return title }
        return "\(parent.title) › \(title)"
    }

    /// Sets only the fields that differ, so unchanged reminders are not rewritten.
    private func apply(_ record: TaskRecord, title: String, calendar: EKCalendar, to r: EKReminder) {
        if r.calendar?.calendarIdentifier != calendar.calendarIdentifier { r.calendar = calendar }
        if r.title != title { r.title = title }

        let notes = record.notes.flatMap { $0.isEmpty ? nil : $0 }
        if (r.notes ?? "") != (notes ?? "") { r.notes = notes }

        let url = URL(string: record.link)
        if r.url != url { r.url = url }

        let due = record.due.flatMap(Self.dayComponents)
        if !Self.sameDay(r.dueDateComponents, due) { r.dueDateComponents = due }

        if r.isCompleted != record.isCompleted { r.isCompleted = record.isCompleted }
        if record.isCompleted, let completedAt = record.completedAt,
           abs((r.completionDate ?? .distantPast).timeIntervalSince(completedAt)) > 1 {
            r.completionDate = completedAt
        }
    }

    /// All-day date components (no hour), as Reminders uses for date-only reminders.
    private static func dayComponents(_ day: String) -> DateComponents? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return DateComponents(calendar: Calendar(identifier: .gregorian), year: parts[0], month: parts[1], day: parts[2])
    }

    private static func sameDay(_ a: DateComponents?, _ b: DateComponents?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return a.year == b.year && a.month == b.month && a.day == b.day && a.hour == nil
        default: return false
        }
    }
}
