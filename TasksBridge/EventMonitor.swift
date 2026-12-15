import AppKit
import EventKit
import SwiftUI

/// A video call link found in an event.
struct MeetingLink: Equatable {
    enum Kind { case meet, zoom, teams }
    let kind: Kind
    let url: URL

    var buttonTitle: String {
        switch kind {
        case .meet: "Partecipa con Google Meet"
        case .zoom: "Partecipa con Zoom"
        case .teams: "Partecipa con Teams"
        }
    }

    /// The address without "https://" and query, as shown under the button.
    var display: String { (url.host ?? "") + url.path }

    private static let patterns: [(Kind, NSRegularExpression)] = [
        (.meet, try! NSRegularExpression(pattern: #"https?://meet\.google\.com/(?:[a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/[A-Za-z0-9_-]+)"#)),
        (.zoom, try! NSRegularExpression(pattern: #"https?://(?:[\w-]+\.)*zoom\.us/(?:j|my|w|s)/[^\s"'<>)\]]+"#)),
        (.teams, try! NSRegularExpression(pattern: #"https?://teams\.(?:microsoft|live)\.com/(?:l/meetup-join|meet)/[^\s"'<>)\]]+"#)),
    ]

    /// The first call link in the texts, Meet before Zoom before Teams.
    static func find(in texts: [String]) -> MeetingLink? {
        for (kind, regex) in patterns {
            for text in texts {
                let range = NSRange(text.startIndex..., in: text)
                if let match = regex.firstMatch(in: text, range: range), let swiftRange = Range(match.range, in: text),
                   let url = URL(string: String(text[swiftRange]).replacingOccurrences(of: "&amp;", with: "&")) {
                    return MeetingLink(kind: kind, url: url)
                }
            }
        }
        return nil
    }
}

/// An event shown in the menu bar: happening now, or starting within the chosen lead time.
struct NowEvent: Identifiable, Equatable {
    struct Attendee: Equatable, Hashable {
        let name: String
        let status: EKParticipantStatus
    }

    let id: String
    let title: String
    let start: Date
    let end: Date
    let calendarTitle: String
    let accountLabel: String?
    let color: Color
    let location: String?
    let notes: AttributedString?
    let meeting: MeetingLink?
    let attendees: [Attendee]
    /// Google account the event belongs to, for opening Meet with the right account.
    let account: String?
    let calendarPage: URL

    func hasStarted(at now: Date) -> Bool { start <= now }
}

/// Keeps the menu bar's event item up to date: what is on now (or about to start), refreshed every
/// minute while something is shown, and otherwise woken exactly when the next event is due.
@MainActor
final class EventMonitor: ObservableObject {
    @Published private(set) var events: [NowEvent] = []
    /// The ones the calendar icon stands for: about to start, or on now without a Live Activity.
    @Published private(set) var barEvents: [NowEvent] = []
    /// The time the texts refer to; moves every minute while an event is shown.
    @Published private(set) var now = Date()

    /// How much of the title goes next to the icon: a full menu bar may have no room for it.
    enum BarText: Int {
        case full, short, timeOnly
    }

    struct Settings: Equatable {
        var enabled: Bool
        var early: Bool
        var leadMinutes: Int
        var showsEndTime: Bool
        var barText: BarText
        /// Events in progress as a Live Activity (macOS 27.3 and later) instead of the icon.
        var liveActivity: Bool

        static var current: Settings {
            let defaults = UserDefaults.standard
            return Settings(enabled: defaults.object(forKey: Keys.enabled) as? Bool ?? true,
                            early: defaults.object(forKey: Keys.early) as? Bool ?? true,
                            leadMinutes: defaults.object(forKey: Keys.lead) as? Int ?? 5,
                            showsEndTime: defaults.bool(forKey: Keys.showsEnd),
                            barText: BarText(rawValue: defaults.integer(forKey: Keys.barText)) ?? .full,
                            liveActivity: defaults.object(forKey: Keys.liveActivity) as? Bool ?? true)
        }
    }

    enum Keys {
        static let enabled = "menuEventEnabled"
        static let early = "menuEventEarly"
        static let lead = "menuEventLeadMinutes"
        static let showsEnd = "menuEventShowsEndTime"
        static let barText = "menuEventBarText"
        static let liveActivity = "menuEventLiveActivity"
        /// For testing only: shifts "now" by this many seconds (`defaults write … menuEventTestOffset 3600`).
        static let testOffset = "menuEventTestOffset"
    }

    @Published private(set) var settings = Settings.current
    private let store: EKEventStore
    private let agenda: CalendarAgenda
    private let live = makeLiveEvents()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(store: EKEventStore, agenda: CalendarAgenda) {
        self.store = store
        self.agenda = agenda
        let center = NotificationCenter.default
        func observe(_ center: NotificationCenter, _ name: Notification.Name, object: AnyObject? = nil, _ action: @escaping @MainActor (EventMonitor) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }
        observe(center, .EKEventStoreChanged, object: store) { $0.refresh() }
        observe(center, .NSSystemClockDidChange) { $0.refresh() }
        observe(center, .NSSystemTimeZoneDidChange) { $0.refresh() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.refresh() }
        observe(center, UserDefaults.didChangeNotification) { monitor in
            if Settings.current != monitor.settings { monitor.refresh() }
        }
        // An activity can't start behind the lock screen: start it when the Mac is unlocked.
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")) { monitor in
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                monitor.live?.retry()
                monitor.refresh()
            }
        }
        live?.onChange = { [weak self] in self?.updateBar() }
        live?.onJoin = { [weak self] id in
            guard let self, let event = self.events.first(where: { $0.id == id }) else { return }
            log.info("Live Activity: call button clicked")
            self.join(event)
        }
        // The test clock is set from outside (`defaults write`), which posts nothing in the app.
        if UserDefaults.standard.double(forKey: Keys.testOffset) != 0 {
            log.info("Menu bar event: test clock on, \(UserDefaults.standard.double(forKey: Keys.testOffset), privacy: .public) s")
        }
    }

    private var clock: Date { Date().addingTimeInterval(UserDefaults.standard.double(forKey: Keys.testOffset)) }

    func refresh() {
        settings = Settings.current
        let now = clock
        self.now = now
        guard settings.enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            events = []
            updateLive()
            schedule(after: nil)
            return
        }
        let lead = settings.early ? TimeInterval(settings.leadMinutes * 60) : 0
        // Everything on now plus the next day and a half, to know when to look again.
        let horizon = now.addingTimeInterval(lead + 36 * 3600)
        var seen = Set<String>()
        let candidates = store.events(matching: store.predicateForEvents(withStart: now, end: horizon, calendars: nil))
            .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > now && !Self.declined($0) }
            .sorted { ($0.startDate, $0.endDate) < ($1.startDate, $1.endDate) }
            // The same invitation can be in two accounts' calendars.
            .filter { seen.insert(($0.calendarItemExternalIdentifier ?? $0.calendarItemIdentifier) + "\($0.startDate.timeIntervalSince1970)").inserted }
        let shown = candidates
            .filter { $0.startDate.timeIntervalSince(now) <= lead }
            .sorted { ($0.endDate, $0.startDate, $0.title ?? "") < ($1.endDate, $1.startDate, $1.title ?? "") }
        let items = shown.map(makeEvent)
        if items != events {
            let times = items.map { "\($0.start.formatted(date: .omitted, time: .shortened))–\($0.end.formatted(date: .omitted, time: .shortened))\($0.meeting == nil ? "" : " (call)")" }
            log.info("Menu bar event: \(items.count) shown \(times, privacy: .public) at \(now.formatted(date: .omitted, time: .standard), privacy: .public)")
            events = items
        }
        updateLive()

        // Next change: an event appearing (start − lead), starting, or ending; and, while one is shown,
        // the next minute for the countdown.
        var moments: [Date] = candidates.flatMap { event -> [Date] in [event.startDate.addingTimeInterval(-lead), event.startDate!, event.endDate!] }
        if !shown.isEmpty {
            moments.append(Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 + 60))
        }
        let next = moments.filter { $0 > now }.min() ?? horizon
        schedule(after: min(next.timeIntervalSince(now), 3600))
    }

    private func updateLive() {
        if let live {
            let ongoing = settings.liveActivity ? events.filter { $0.hasStarted(at: now) } : []
            live.show(ongoing.map(ongoingEvent))
        }
        updateBar()
    }

    private func updateBar() {
        let covered = live?.covered ?? []
        let items = events.filter { !covered.contains($0.id) }
        if items != barEvents { barEvents = items }
    }

    private func ongoingEvent(_ event: NowEvent) -> OngoingEvent {
        let notes = event.notes.map { String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines) }
        return OngoingEvent(
            id: event.id, title: event.title, time: barTime(for: event),
            endTime: "fino alle " + event.end.formatted(date: .omitted, time: .shortened),
            status: "\(EventDetails.timeRange(event)) · \(status(of: event))",
            calendar: [event.calendarTitle, event.accountLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            colorHex: CalendarAgenda.hex(NSColor(event.color).cgColor), location: event.location,
            notes: notes?.isEmpty == false ? notes : nil, callButton: event.meeting?.buttonTitle)
    }

    /// Before quitting: activities would stay in the menu bar with nobody updating them.
    var hasLiveActivities: Bool { !(live?.covered.isEmpty ?? true) }
    func endLiveActivities() async { await live?.endAll() }

    private func schedule(after delay: TimeInterval?) {
        timer?.invalidate()
        timer = nil
        guard let delay else { return }
        let timer = Timer(timeInterval: max(delay, 0) + 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
    }

    private func makeEvent(_ event: EKEvent) -> NowEvent {
        let rawNotes = event.notes ?? ""
        let meeting = MeetingLink.find(in: [event.location ?? "", event.url?.absoluteString ?? "", rawNotes])
        var location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text = location, text.isEmpty || (meeting != nil && text.contains(meeting!.url.host ?? "-")) { location = nil }
        let people = (event.attendees ?? []).filter { $0.participantType != .room && $0.participantType != .resource }
        return NowEvent(
            id: event.calendarItemIdentifier + "|" + String(event.startDate.timeIntervalSince1970),
            title: event.title?.isEmpty == false ? event.title! : "(senza titolo)",
            start: event.startDate,
            end: event.endDate,
            calendarTitle: event.calendar?.title ?? "",
            accountLabel: agenda.accountLabel(for: event),
            color: event.calendar?.cgColor.flatMap { NSColor(cgColor: $0) }.map(Color.init(nsColor:)) ?? .gray,
            location: location,
            notes: EventNotes.render(rawNotes),
            meeting: meeting,
            attendees: people.map { person in
                let address = person.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
                let name = person.isCurrentUser ? "Tu" : (person.name?.isEmpty == false ? person.name! : address)
                return NowEvent.Attendee(name: name, status: person.participantStatus)
            },
            account: agenda.googleAccount(for: event),
            calendarPage: agenda.page(for: event)
        )
    }

    // MARK: Texts

    /// "25 min", "1 ora", "1 ora 10 min", "2 ore" (rounded up to the minute, so the last one reads "1 min").
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        let text = hours == 1 ? "1 ora" : "\(hours) ore"
        return rest == 0 ? text : "\(text) \(rest) min"
    }

    /// The text next to the calendar icon.
    var barLabel: String {
        guard let event = barEvents.first else { return "" }
        let limit: Int
        switch settings.barText {
        case .full: limit = 18
        case .short: limit = 10
        case .timeOnly: return barTime(for: event)
        }
        var title = event.title
        if title.count > limit { title = String(title.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" }
        return "\(title) · \(barTime(for: event))"
    }

    private func barTime(for event: NowEvent) -> String {
        if !event.hasStarted(at: now) { return "tra " + Self.span(event.start.timeIntervalSince(now)) }
        if settings.showsEndTime { return "fino alle " + event.end.formatted(date: .omitted, time: .shortened) }
        return Self.span(event.end.timeIntervalSince(now))
    }

    /// "inizia tra 5 min" / "termina tra 25 min", for the panel.
    func status(of event: NowEvent) -> String {
        event.hasStarted(at: now) ? "termina tra " + Self.span(event.end.timeIntervalSince(now))
                                  : "inizia tra " + Self.span(event.start.timeIntervalSince(now))
    }

    // MARK: Actions

    /// Joins the call: Meet in its web app with the event's Google account, others in the browser.
    func join(_ event: NowEvent) {
        guard let meeting = event.meeting else { return }
        open(meeting.url, from: event)
    }

    func openInCalendar(_ event: NowEvent) {
        CalendarWebApp.open(event.calendarPage)
    }

    /// Links clicked in the panel: Google Meet and Calendar in their web apps, the rest in the browser.
    func open(_ url: URL, from event: NowEvent) {
        switch url.host {
        case "meet.google.com":
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = components?.queryItems ?? []
            if let account = event.account, !items.contains(where: { $0.name == "authuser" }) {
                components?.queryItems = items + [URLQueryItem(name: "authuser", value: account)]
            }
            let page = components?.url ?? url
            // Reuse the Meet window only when it is on the start page (or already this call), never
            // a window with another call in progress.
            let meeting = "https://meet.google.com" + url.path
            CalendarWebApp.open(page, reusing: ["https://meet.google.com/landing", meeting])
        case "calendar.google.com":
            CalendarWebApp.open(url)
        default:
            NSWorkspace.shared.open(url)
        }
    }
}

/// Turns an event's description into text with clickable links. Google sends descriptions written in
/// its web app as HTML, others as plain text; its block with the call details is left out (the panel
/// shows the call as a button).
enum EventNotes {
    static func render(_ raw: String) -> AttributedString? {
        var text = raw.replacingOccurrences(of: #"-::~[:~]*::-[\s\S]*-::~[:~]*::-"#, with: "", options: .regularExpression)
        let isHTML = text.range(of: #"<(?:br|p|a|b|i|u|ul|ol|li|div|span|strong|em|html)\b[^>]*>|</[a-z]+>"#,
                                options: [.regularExpression, .caseInsensitive]) != nil
        let result = NSMutableAttributedString()
        if isHTML {
            text = text.replacingOccurrences(of: "\r?\n", with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            text = text.replacingOccurrences(of: #"</(?:p|div|ul|ol|h\d)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            text = text.replacingOccurrences(of: #"<li\b[^>]*>"#, with: "\n• ", options: [.regularExpression, .caseInsensitive])
            let anchor = try! NSRegularExpression(pattern: #"<a\b[^>]*?href\s*=\s*["']([^"']*)["'][^>]*>([\s\S]*?)</a>"#, options: .caseInsensitive)
            var cursor = text.startIndex
            for match in anchor.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let whole = Range(match.range, in: text), let href = Range(match.range(at: 1), in: text),
                      let label = Range(match.range(at: 2), in: text) else { continue }
                appendPlain(stripTags(String(text[cursor..<whole.lowerBound])), to: result)
                let shown = stripTags(String(text[label]))
                let target = decodeEntities(String(text[href]))
                if let url = URL(string: target), url.scheme != nil {
                    result.append(NSAttributedString(string: shown.isEmpty ? target : shown, attributes: [.link: url]))
                } else {
                    appendPlain(shown, to: result)
                }
                cursor = whole.upperBound
            }
            appendPlain(stripTags(String(text[cursor...])), to: result)
        } else {
            // Plain text can still carry HTML entities ("l&#39;aula").
            appendPlain(decodeEntities(text), to: result)
        }
        // Tidy up: no blank runs of lines, no spaces at line ends, nothing at the edges.
        let tidy = result.mutableString
        tidy.replaceOccurrences(of: #"[ \t\u{00A0}]+\n"#, with: "\n", options: .regularExpression, range: NSRange(location: 0, length: tidy.length))
        tidy.replaceOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression, range: NSRange(location: 0, length: tidy.length))
        let lead = tidy.range(of: #"^\s+"#, options: .regularExpression)
        if lead.location != NSNotFound { result.deleteCharacters(in: lead) }
        let trail = tidy.range(of: #"\s+$"#, options: .regularExpression)
        if trail.location != NSNotFound { result.deleteCharacters(in: trail) }
        guard result.length > 0 else { return nil }
        return AttributedString(result)
    }

    /// Adds plain text, making the addresses in it clickable.
    private static func appendPlain(_ text: String, to result: NSMutableAttributedString) {
        let piece = NSMutableAttributedString(string: text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        detector?.enumerateMatches(in: text, range: NSRange(location: 0, length: piece.length)) { match, _, _ in
            if let match, let url = match.url { piece.addAttribute(.link, value: url, range: match.range) }
        }
        result.append(piece)
    }

    private static func stripTags(_ html: String) -> String {
        decodeEntities(html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
    }

    private static func decodeEntities(_ text: String) -> String {
        var text = text
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                                ("&egrave;", "è"), ("&eacute;", "é"), ("&agrave;", "à"), ("&ograve;", "ò"), ("&ugrave;", "ù"), ("&igrave;", "ì"),
                                ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&rdquo;", "”"), ("&ldquo;", "“"), ("&hellip;", "…"),
                                ("&ndash;", "–"), ("&mdash;", "—"), ("&euro;", "€"), ("&deg;", "°")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        // Numeric entities (&#8217; and the like).
        let numeric = try! NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);")
        for match in numeric.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text), let digits = Range(match.range(at: 1), in: text) else { continue }
            let code = text[digits].hasPrefix("x") ? UInt32(text[digits].dropFirst(), radix: 16) : UInt32(text[digits])
            if let code, let scalar = Unicode.Scalar(code) { text.replaceSubrange(whole, with: String(Character(scalar))) }
        }
        return text.replacingOccurrences(of: "&amp;", with: "&")
    }
}
