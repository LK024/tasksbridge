import Foundation

/// One task as the Google Tasks MCP server reports it. Only the fields TasksBridge
/// needs to enrich the REST data: the scheduled date/time the REST API drops.
/// `deadlineDate` is deliberately not read: Apple Reminders has a single due date,
/// and the scheduled date is the one Google shows in the task list.
struct MCPTask {
    /// MCP-side identifier. NOT interchangeable with REST ids: it is only ever
    /// stored as an annotation on a record matched by other means.
    let id: String
    let title: String?
    let link: String?
    /// "YYYY-MM-DD"
    let scheduledDate: String?
    /// "HH:MM"
    let scheduledTime: String?
    let timeZone: String?
    let isCompleted: Bool?
}

enum GoogleTasksMCPError: LocalizedError {
    case http(Int, String)
    case rpc(String)
    case elicitation
    case badResponse

    var errorDescription: String? {
        switch self {
        case .http(let code, let message): "Server MCP Google Tasks (\(code)): \(message)"
        case .rpc(let message): "Server MCP Google Tasks: \(message)"
        case .elicitation: "Il server MCP Google Tasks chiede un'approvazione interattiva, non possibile durante la sincronizzazione in background."
        case .badResponse: "Risposta non riconosciuta dal server MCP Google Tasks."
        }
    }
}

/// Thin client for Google's official Tasks MCP server, used only to recover the
/// scheduled time of tasks. Everything else (identity, state, completions, lists)
/// keeps coming from the REST API, so a failure here just means all-day reminders.
@MainActor
final class GoogleTasksMCP {
    private let auth: GoogleAuth
    private let endpoint = URL(string: "https://tasksmcp.googleapis.com/mcp/v1")!

    init(auth: GoogleAuth) {
        self.auth = auth
    }

    /// True when the user set up the separate MCP sign-in in Settings.
    var isConfigured: Bool { auth.isSignedIn && auth.clientConfig != nil }

    func listTasks() async throws -> [MCPTask] {
        var tasks: [MCPTask] = []
        var pageToken: String?
        repeat {
            let page = try await fetchPage(pageToken: pageToken)
            tasks += page.tasks
            pageToken = page.nextPageToken
        } while pageToken?.isEmpty == false
        return tasks
    }

    // MARK: Request

    private func fetchPage(pageToken: String?) async throws -> (tasks: [MCPTask], nextPageToken: String?) {
        var arguments: [String: Any] = ["filter": ["state": "ALL"]]
        if let pageToken { arguments["pageToken"] = pageToken }
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": UUID().uuidString,
            "method": "tools/call",
            "params": [
                "name": "list_tasks",
                "arguments": arguments,
                // Required by Google's stateless MCP endpoints on every request.
                "_meta": [
                    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                    "io.modelcontextprotocol/clientInfo": ["name": "TasksBridge", "version": "1.0"],
                    "io.modelcontextprotocol/clientCapabilities": ["elicitation": ["form": [String: Any]()]],
                ],
            ],
        ]
        let data = try await send(body: JSONSerialization.data(withJSONObject: body), retryOnAuthError: true)
        return try Self.parse(data)
    }

    private func send(body: Data, retryOnAuthError: Bool) async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Streamable HTTP: the server may answer with plain JSON or an SSE stream.
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("2026-07-28", forHTTPHeaderField: "MCP-Protocol-Version")
        let token = try await auth.validAccessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retryOnAuthError {
            _ = try await auth.validAccessToken(forceRefresh: true)
            return try await send(body: body, retryOnAuthError: false)
        }
        guard (200..<300).contains(status) else {
            throw GoogleTasksMCPError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    // MARK: Response parsing

    /// Accepts a plain JSON-RPC response or an SSE stream carrying one.
    /// The payload may live in `structuredContent` or as JSON text in `content`.
    private static func parse(_ data: Data) throws -> (tasks: [MCPTask], nextPageToken: String?) {
        let messages = jsonMessages(in: data)
        guard !messages.isEmpty else { throw GoogleTasksMCPError.badResponse }

        // A background sync cannot answer an interactive approval request:
        // fail the enrichment and let the caller fall back to REST-only data.
        if messages.contains(where: { ($0["method"] as? String)?.hasPrefix("elicitation/") == true }) {
            throw GoogleTasksMCPError.elicitation
        }
        for message in messages {
            if let error = message["error"] as? [String: Any] {
                throw GoogleTasksMCPError.rpc(error["message"] as? String ?? "errore sconosciuto")
            }
        }
        guard let result = messages.compactMap({ $0["result"] as? [String: Any] }).first else {
            throw GoogleTasksMCPError.badResponse
        }
        if result["isError"] as? Bool == true {
            throw GoogleTasksMCPError.rpc(textContent(of: result) ?? "errore sconosciuto")
        }

        var payload: [String: Any]?
        if let structured = result["structuredContent"] as? [String: Any] {
            payload = structured
        } else if let text = textContent(of: result),
                  let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
            if let dict = object as? [String: Any] { payload = dict }
            if let array = object as? [[String: Any]] { payload = ["tasks": array] }
        }
        guard let payload else { throw GoogleTasksMCPError.badResponse }

        let rawTasks = (payload["tasks"] as? [[String: Any]])
            ?? (payload["items"] as? [[String: Any]])
            ?? (payload["results"] as? [[String: Any]])
            ?? []
        let next = (payload["nextPageToken"] as? String)
            ?? (payload["pageToken"] as? String)
            ?? (result["nextPageToken"] as? String)
        return (rawTasks.compactMap(task(from:)), next)
    }

    private static func jsonMessages(in data: Data) -> [[String: Any]] {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return [object]
        }
        // Server-sent events: one JSON-RPC message per `data:` line.
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { return nil }
            let json = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
            return try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        }
    }

    private static func textContent(of result: [String: Any]) -> String? {
        let content = result["content"] as? [[String: Any]] ?? []
        return content.first { $0["type"] as? String == "text" }?["text"] as? String
    }

    private static func task(from dict: [String: Any]) -> MCPTask? {
        guard let id = string(dict, ["id", "taskId", "name"]) else { return nil }
        let status = string(dict, ["status", "state"])?.lowercased()
        return MCPTask(
            id: id,
            title: string(dict, ["title", "displayName"]),
            link: string(dict, ["webViewLink", "link", "url", "selfLink"]),
            scheduledDate: dateString(dict["scheduledDate"]),
            scheduledTime: timeString(dict["scheduledTime"]),
            timeZone: timeZoneString(dict["timeZone"] ?? dict["timezone"]),
            isCompleted: (dict["completed"] as? Bool) ?? status.map { $0 == "completed" }
        )
    }

    private static func string(_ dict: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    /// "YYYY-MM-DD", from a string or a google.type.Date object.
    private static func dateString(_ value: Any?) -> String? {
        if let string = value as? String { return String(string.prefix(10)) }
        guard let dict = value as? [String: Any],
              let year = dict["year"] as? Int, let month = dict["month"] as? Int,
              let day = dict["day"] as? Int, year > 0, month > 0, day > 0 else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// "HH:MM", from a string or a google.type.TimeOfDay object.
    private static func timeString(_ value: Any?) -> String? {
        if let string = value as? String {
            let parts = string.split(separator: ":").compactMap { Int($0) }
            guard parts.count >= 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
            return String(format: "%02d:%02d", parts[0], parts[1])
        }
        guard let dict = value as? [String: Any],
              let hours = dict["hours"] as? Int, (0...23).contains(hours) else { return nil }
        let minutes = dict["minutes"] as? Int ?? 0
        guard (0...59).contains(minutes) else { return nil }
        return String(format: "%02d:%02d", hours, minutes)
    }

    /// IANA identifier, from a string or a google.type.TimeZone object.
    private static func timeZoneString(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let dict = value as? [String: Any] { return dict["id"] as? String }
        return nil
    }
}
