import Foundation

/// Shared between the app (which writes) and the widget extension (which reads).
enum AppGroup {
    static let id = "X5GCB9AMNH.com.luigiquitadamo.TasksBridge"

    static var agendaURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)?
            .appendingPathComponent("agenda.json")
    }
}

struct AgendaEvent: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarTitle: String
    var colorHex: String
    /// Page opened when the item is clicked (Google Calendar event, or Google Tasks task).
    var link: String
    /// Google task rather than a calendar event (optional so older snapshots still decode).
    var isTask: Bool? = nil
    /// For a task due before today, shown under today: e.g. "Scaduta · 20 nov".
    var overdueNote: String? = nil

    var task: Bool { isTask ?? false }
}

struct AgendaSnapshot: Codable, Equatable {
    var events: [AgendaEvent]

    static func load() -> AgendaSnapshot? {
        guard let url = AppGroup.agendaURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AgendaSnapshot.self, from: data)
    }

    func save() throws {
        guard let url = AppGroup.agendaURL else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// Widget clicks go through the app: `tasksbridge://open?url=<page>`.
enum AgendaLink {
    static let scheme = "tasksbridge"
    /// A click on the widget outside any item: just show Google Calendar.
    static let showCalendar = URL(string: "tasksbridge://calendar")!

    static func widgetURL(opening page: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "url", value: page)]
        return components.url!
    }

    static func page(from widgetURL: URL) -> URL? {
        guard widgetURL.scheme == scheme, widgetURL.host == "open",
              let value = URLComponents(url: widgetURL, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value,
              let page = URL(string: value), page.scheme == "https",
              ["calendar.google.com", "tasks.google.com"].contains(page.host ?? "") else { return nil }
        return page
    }
}

extension AgendaEvent {
    /// Google task id for task items (their id is "task|<id>").
    var taskID: String? { id.hasPrefix("task|") ? String(id.dropFirst(5)) : nil }
}

/// Tasks ticked in the widget, waiting for the app to complete them.
/// The widget can't reach Google (it is sandboxed and has no login), so it queues the task here
/// and pings the app, which ticks the matching reminder; the normal sync then tells Google.
enum PendingCompletions {
    struct Item: Codable, Equatable {
        var taskID: String
        /// The app has ticked the reminder; the item stays until the task leaves the agenda,
        /// so the widget keeps showing the tick meanwhile.
        var processed: Bool
    }

    static let notificationName = "com.luigiquitadamo.TasksBridge.taskTicked"

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?
            .appendingPathComponent("completions.json")
    }

    static func load() -> [Item] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    static func save(_ items: [Item]) {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: url, options: .atomic)
    }

    static var taskIDs: Set<String> { Set(load().map(\.taskID)) }

    static func add(_ taskID: String) {
        var items = load()
        guard !items.contains(where: { $0.taskID == taskID }) else { return }
        items.append(Item(taskID: taskID, processed: false))
        save(items)
    }

    /// Drops ticks for tasks that are no longer open in the agenda (done, or out of range).
    static func prune(keeping openTaskIDs: Set<String>) {
        let items = load()
        let kept = items.filter { openTaskIDs.contains($0.taskID) }
        if kept != items { save(kept) }
    }

    static func notifyApp() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(notificationName as CFString), nil, nil, true)
    }
}
