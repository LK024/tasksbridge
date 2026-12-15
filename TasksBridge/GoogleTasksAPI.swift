import Foundation

struct GTaskList: Decodable {
    let id: String
    let title: String
}

struct GTask: Decodable {
    let id: String
    let title: String?
    let notes: String?
    let status: String?
    /// Scheduled date. Google keeps only the date: the time part is always midnight UTC.
    let due: String?
    let completed: String?
    let deleted: Bool?
    let hidden: Bool?
    let parent: String?
    let webViewLink: String?

    var isCompleted: Bool { status == "completed" }
}

struct GCalendar: Decodable {
    let id: String
    let summary: String?
    let summaryOverride: String?
    let primary: Bool?

    var displayName: String { summaryOverride ?? summary ?? id }
}

private struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    let nextPageToken: String?
}

private struct GoogleErrorEnvelope: Decodable {
    struct Body: Decodable { let message: String? }
    let error: Body
}

/// Thin client for the Google Tasks REST API v1.
@MainActor
final class GoogleTasksAPI {
    private let auth: GoogleAuth
    private let base = "https://tasks.googleapis.com/tasks/v1/"

    init(auth: GoogleAuth) {
        self.auth = auth
    }

    func taskLists() async throws -> [GTaskList] {
        try await paged("users/@me/lists", query: ["maxResults": "100"])
    }

    /// All tasks of a list. With `updatedMin` only tasks changed since then, deleted ones included.
    func tasks(listID: String, updatedMin: Date?) async throws -> [GTask] {
        var query = ["showCompleted": "true", "showHidden": "true", "maxResults": "100"]
        if let updatedMin {
            query["updatedMin"] = RFC3339.string(from: updatedMin)
            query["showDeleted"] = "true"
        }
        return try await paged("lists/\(listID)/tasks", query: query)
    }

    func setCompleted(_ completed: Bool, taskID: String, listID: String) async throws -> GTask {
        let body: [String: Any] = completed
            ? ["status": "completed"]
            : ["status": "needsAction", "completed": NSNull()]
        return try await send("PATCH", "lists/\(listID)/tasks/\(taskID)", body: try JSONSerialization.data(withJSONObject: body))
    }

    /// Calendars in the user's list (needs the calendar-list scope).
    func calendarList() async throws -> [GCalendar] {
        try await paged("https://www.googleapis.com/calendar/v3/users/me/calendarList", query: ["maxResults": "250"])
    }

    private func paged<Item: Decodable>(_ path: String, query: [String: String]) async throws -> [Item] {
        var items: [Item] = []
        var pageToken: String?
        repeat {
            var q = query
            if let pageToken { q["pageToken"] = pageToken }
            let page: Page<Item> = try await send("GET", path, query: q)
            items += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return items
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:],
                                    body: Data? = nil, retryOnAuthError: Bool = true) async throws -> T {
        var components = URLComponents(string: path.hasPrefix("https://") ? path : base + path)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        let token = try await auth.validAccessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retryOnAuthError {
            _ = try await auth.validAccessToken(forceRefresh: true)
            return try await send(method, path, query: query, body: body, retryOnAuthError: false)
        }
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(GoogleErrorEnvelope.self, from: data))?.error.message
            throw BridgeError.http(status, message ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
