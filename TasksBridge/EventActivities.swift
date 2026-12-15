import ActivityKit
import AppKit

/// What the menu bar shows for an event in progress.
struct OngoingEvent {
    let id: String
    let title: String
    let time: String
    let endTime: String
    let status: String
    let calendar: String
    let colorHex: String
    let location: String?
    let notes: String?
    let callButton: String?
}

/// Live Activities need macOS 27.3, the app runs from macOS 15: the rest of the app uses this protocol.
@MainActor
protocol LiveEvents: AnyObject {
    /// Events that need no menu bar icon: shown as an activity, or dismissed by hand.
    var covered: Set<String> { get }
    var onChange: (() -> Void)? { get set }
    var onJoin: ((String) -> Void)? { get set }
    func show(_ events: [OngoingEvent])
    /// Tries again the events whose activity could not start.
    func retry()
    func endAll() async
}

@MainActor
func makeLiveEvents() -> LiveEvents? {
    if #available(macOS 27.3, *) { return EventActivities() }
    return nil
}

/// Starts, updates and ends one Live Activity per event in progress.
///
/// macOS refuses to start one from an app with no visible window ("Target is not foreground"), and a
/// menu bar item doesn't count. So each start comes with a short on-screen notice, which is enough;
/// updating and ending work in the background.
@available(macOS 27.3, *)
@MainActor
final class EventActivities: LiveEvents {
    private typealias State = EventActivityAttributes.ContentState

    var onChange: (() -> Void)?
    var onJoin: ((String) -> Void)? { didSet { JoinCallIntent.join = onJoin } }

    private var wanted: [String: State] = [:]
    private var shown: [String: Activity<EventActivityAttributes>] = [:]
    private var starting: Set<String> = []
    private var dismissed: Set<String> = []
    private var failed: Set<String> = []

    var covered: Set<String> { starting.union(shown.keys).union(dismissed) }

    init() {
        // Left from a previous run (a crash: a normal quit ends them).
        for activity in Activity<EventActivityAttributes>.activities where activity.activityState == .active {
            shown[activity.attributes.eventID] = activity
            watch(activity)
        }
        if !shown.isEmpty { log.info("Live Activity: \(self.shown.count) found from a previous run") }
    }

    func show(_ events: [OngoingEvent]) {
        wanted = Dictionary(events.map { ($0.id, Self.state(of: $0)) }, uniquingKeysWith: { first, _ in first })
        dismissed.formIntersection(wanted.keys)
        failed.formIntersection(wanted.keys)

        for (id, activity) in shown {
            if let state = wanted[id] {
                if activity.content.state != state {
                    Task { await activity.update(Self.content(state)) }
                    log.info("Live Activity: now \(state.time, privacy: .public)")
                }
            } else {
                shown[id] = nil
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
                log.info("Live Activity: ended")
            }
        }

        let missing = events.filter { !covered.contains($0.id) && !failed.contains($0.id) }
        guard !missing.isEmpty, !Self.screenIsLocked, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        start(missing)
    }

    func retry() { failed = [] }

    func endAll() async {
        let activities = Array(shown.values)
        shown = [:]
        for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func start(_ events: [OngoingEvent]) {
        let ids = events.map(\.id)
        starting.formUnion(ids)
        let title = events[0].title
        let short = title.count > 40 ? title.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : title
        SyncToast.shared.show(events.count == 1 ? "In corso: \(short)" : "\(events.count) eventi in corso", style: .event)
        Task {
            try? await Task.sleep(for: .seconds(0.7)) // the notice must be on screen
            var left = request(ids)
            if !left.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                left = request(left)
            }
            failed.formUnion(left)
            starting.subtract(ids)
            onChange?()
        }
    }

    /// Returns the events whose activity did not start.
    private func request(_ ids: [String]) -> [String] {
        ids.filter { id in
            guard let state = wanted[id] else { return false } // over, or switched off meanwhile
            do {
                let activity = try Activity.request(attributes: EventActivityAttributes(eventID: id), content: Self.content(state))
                shown[id] = activity
                watch(activity)
                log.info("Live Activity: started, \(state.time, privacy: .public)")
                return false
            } catch {
                log.error("Live Activity: not started, \(String(describing: error), privacy: .public)")
                return true
            }
        }
    }

    /// Notices when the activity goes away on its own: dismissed by hand (then the event stays hidden),
    /// or ended by the system, e.g. after its 8 hours (then the icon takes over).
    private func watch(_ activity: Activity<EventActivityAttributes>) {
        let id = activity.attributes.eventID
        Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .dismissed || state == .ended {
                guard let self, self.shown[id]?.id == activity.id else { return }
                self.shown[id] = nil
                if state == .dismissed { self.dismissed.insert(id) } else { self.failed.insert(id) }
                log.info("Live Activity: \(state == .dismissed ? "dismissed by hand" : "ended by the system", privacy: .public)")
                self.onChange?()
                return
            }
        }
    }

    private static func state(of event: OngoingEvent) -> State {
        State(title: String(event.title.prefix(120)), time: event.time, endTime: event.endTime, status: event.status,
              calendar: String(event.calendar.prefix(120)), colorHex: event.colorHex,
              location: event.location.map { String($0.prefix(120)) }, notes: event.notes.map { String($0.prefix(300)) },
              callButton: event.callButton)
    }

    private static func content(_ state: State) -> ActivityContent<State> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(180)) // updated every minute
    }

    private static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
