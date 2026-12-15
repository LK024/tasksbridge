import ActivityKit
import AppIntents
import Foundation

/// The Live Activity of an event in progress (macOS 27.3 and later). Everything shown is in the state,
/// so an event edited while it is on changes in place.
@available(macOS 27.3, *)
struct EventActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        /// Next to the title in the menu bar: "55 min" or "fino alle 16:00".
        var time: String
        /// Shown instead of `time` if the app stops updating the activity.
        var endTime: String
        /// "15:00 – 16:00 · termina tra 55 min"
        var status: String
        var calendar: String
        var colorHex: String
        var location: String?
        /// The beginning of the description, as plain text: an activity can hold 4 KB in all.
        var notes: String?
        /// "Partecipa con Google Meet", when the event has a call.
        var callButton: String?
    }

    let eventID: String
}

/// tasksbridge://evento?id=… opens the full panel of an event.
enum EventLink {
    static func details(_ id: String) -> URL {
        var components = URLComponents()
        components.scheme = "tasksbridge"
        components.host = "evento"
        components.queryItems = [URLQueryItem(name: "id", value: id)]
        return components.url!
    }

    static func eventID(from url: URL) -> String? {
        guard url.scheme == "tasksbridge", url.host() == "evento" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
    }
}

/// The call button of the Live Activity. The system runs it in the app's process, where `join` is set.
@available(macOS 27.3, *)
struct JoinCallIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Partecipa alla chiamata"
    static let isDiscoverable = false
    @MainActor static var join: ((String) -> Void)?

    @Parameter(title: "Evento")
    var eventID: String

    init() {}

    init(eventID: String) {
        self.eventID = eventID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.join?(eventID)
        return .result()
    }
}
