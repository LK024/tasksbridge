import AppKit
import EventKit
import WidgetKit

/// Reads the next days of events from Apple Calendar and hands them to the widgets.
@MainActor
final class CalendarAgenda {
    private let store: EKEventStore
    private var last: AgendaSnapshot?

    /// Events and tasks currently in the widgets' agenda.
    var counts: (events: Int, tasks: Int) {
        let items = last?.events ?? []
        let tasks = items.filter(\.task).count
        return (items.count - tasks, tasks)
    }
    private let days = 8
    private let maxEvents = 80

    /// Apple calendar identifier → Google calendar id, learned from Google's calendar list.
    private(set) var googleCalendarIDs: [String: String] {
        didSet { UserDefaults.standard.set(googleCalendarIDs, forKey: "googleCalendarIDs") }
    }
    /// The Apple Calendar account that is the personal Google account, and its address.
    private var personalSourceID: String? {
        didSet { UserDefaults.standard.set(personalSourceID, forKey: "personalSourceID") }
    }
    private var personalAccount: String? {
        didSet { UserDefaults.standard.set(personalAccount, forKey: "personalAccount") }
    }
    /// A second (work) Google account in Apple Calendar, opened with `authuser=` in the same web app.
    private(set) var workSourceID: String?
    private(set) var workAccount: String?
    /// Supplies Google tasks to show alongside events (set by the app model).
    var taskProvider: ((Date) -> [AgendaEvent])?

    init(store: EKEventStore) {
        self.store = store
        last = AgendaSnapshot.load()
        let defaults = UserDefaults.standard
        googleCalendarIDs = defaults.dictionary(forKey: "googleCalendarIDs") as? [String: String] ?? [:]
        personalSourceID = defaults.string(forKey: "personalSourceID")
        personalAccount = defaults.string(forKey: "personalAccount")
        workSourceID = defaults.string(forKey: "workSourceID")
        workAccount = defaults.string(forKey: "workAccount")
    }

    struct CalendarAccount: Identifiable, Hashable {
        let id: String
        let title: String
        let calendars: [String]
    }

    /// CalDAV accounts in Apple Calendar other than the personal Google one (candidates for the work account).
    func otherCalendarAccounts() -> [CalendarAccount] {
        let calDAV = store.calendars(for: .event).filter { $0.type == .calDAV && $0.source?.sourceIdentifier != personalSourceID }
        return Dictionary(grouping: calDAV, by: { $0.source?.sourceIdentifier ?? "" })
            .filter { !$0.key.isEmpty }
            .map { CalendarAccount(id: $0.key, title: $0.value.first?.source?.title ?? "Account",
                                   calendars: $0.value.map(\.title).sorted()) }
            .sorted { $0.title < $1.title }
    }

    func setWorkAccount(sourceID: String?, email: String?) {
        let email = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        workSourceID = sourceID?.isEmpty == false ? sourceID : nil
        workAccount = email?.contains("@") == true ? email : nil
        UserDefaults.standard.set(workSourceID, forKey: "workSourceID")
        UserDefaults.standard.set(workAccount, forKey: "workAccount")
        last = nil
        refresh()
    }

    /// Matches Apple's Google calendars to Google's calendar list by name.
    /// Apple shows the main calendar under your name while Google calls it by your address,
    /// so it is matched by elimination: the one writable calendar left over.
    func linkGoogleCalendars(_ list: [GCalendar]) {
        let idsByName = Dictionary(list.map { ($0.displayName, $0.id) }, uniquingKeysWith: { first, _ in first })
        let calDAV = store.calendars(for: .event).filter { $0.type == .calDAV }
        func matches(_ calendars: [EKCalendar]) -> Int { calendars.filter { idsByName[$0.title] != nil }.count }

        // The Google account is the CalDAV account whose calendar names match Google's list best.
        let accounts = Dictionary(grouping: calDAV, by: { $0.source?.sourceIdentifier ?? "" }).values
        guard let google = accounts.max(by: { matches($0) < matches($1) }), matches(google) > 0 else {
            log.error("No Apple calendar account matches Google's calendar list")
            return
        }

        var map: [String: String] = [:]
        for calendar in google {
            if let id = idsByName[calendar.title] ?? (calendar.title.contains("@") ? calendar.title : nil) {
                map[calendar.calendarIdentifier] = id
            }
        }
        if let primary = list.first(where: { $0.primary == true }), !map.values.contains(primary.id) {
            let leftover = google.filter { map[$0.calendarIdentifier] == nil && $0.allowsContentModifications }
            if leftover.count == 1 { map[leftover[0].calendarIdentifier] = primary.id }
        }
        log.info("Linked \(map.count) of \(google.count) Google calendars")
        let sourceID = google.first?.source?.sourceIdentifier
        let account = list.first(where: { $0.primary == true })?.id
        guard map != googleCalendarIDs || sourceID != personalSourceID || account != personalAccount else { return }
        googleCalendarIDs = map
        personalSourceID = sourceID
        personalAccount = account
        last = nil // links changed: rewrite the snapshot
        refresh()
    }

    var authorizationStatus: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    func requestAccess() async {
        do { _ = try await store.requestFullAccessToEvents() } catch {
            log.error("Calendar access request failed: \(error.localizedDescription)")
        }
    }

    func refresh() {
        guard authorizationStatus == .fullAccess else { return }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: start) else { return }
        let ekEvents = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { ($0.startDate, $0.title ?? "") < ($1.startDate, $1.title ?? "") }
            .prefix(maxEvents)
        let workPrimary = workPrimaryCalendarID()
        let events = ekEvents.map { agendaEvent($0, workPrimary: workPrimary) }
        let tasks = taskProvider?(end) ?? []

        // Same order as Google Calendar: per day, all-day events, then tasks, then timed events.
        let calendar = Calendar.current
        func rank(_ item: AgendaEvent) -> Int { item.task ? 1 : (item.isAllDay ? 0 : 2) }
        let items = (events + tasks).sorted {
            let d0 = calendar.startOfDay(for: max($0.start, start)), d1 = calendar.startOfDay(for: max($1.start, start))
            return (d0, rank($0), $0.start, $0.title) < (d1, rank($1), $1.start, $1.title)
        }
        let snapshot = AgendaSnapshot(events: items)
        // Widget ticks whose task has left the agenda (now completed) are done.
        PendingCompletions.prune(keeping: Set(items.compactMap(\.taskID)))
        let direct = snapshot.events.filter { $0.link.contains("/calendar/event?") }.count
        log.info("Agenda: \(events.count) events (\(direct) with a direct Google link), \(tasks.count) tasks, changed: \(snapshot != self.last)")
        guard snapshot != last else { return }
        do {
            try snapshot.save()
            last = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            log.error("Saving agenda failed: \(error.localizedDescription)")
        }
    }

    /// The work account's main calendar: titled with the address, or its only writable calendar.
    private func workPrimaryCalendarID() -> String? {
        guard let workSourceID, let workAccount else { return nil }
        let calendars = store.calendars(for: .event).filter { $0.source?.sourceIdentifier == workSourceID }
        if let named = calendars.first(where: { $0.title.lowercased() == workAccount }) { return named.calendarIdentifier }
        let writable = calendars.filter(\.allowsContentModifications)
        return writable.count == 1 ? writable[0].calendarIdentifier : nil
    }

    /// The event's page in Google Calendar (as the widget opens it).
    func page(for event: EKEvent) -> URL {
        link(for: event, workPrimary: workPrimaryCalendarID())
    }

    /// The Google account an event belongs to (for `authuser=`), when known.
    func googleAccount(for event: EKEvent) -> String? {
        guard let source = event.calendar?.source?.sourceIdentifier else { return nil }
        if source == workSourceID { return workAccount }
        if source == personalSourceID { return personalAccount }
        return nil
    }

    /// "Account di lavoro" / "Account personale", or the Apple Calendar account's name.
    func accountLabel(for event: EKEvent) -> String? {
        guard let source = event.calendar?.source else { return nil }
        if workAccount != nil, source.sourceIdentifier == workSourceID { return "Account di lavoro" }
        if source.sourceIdentifier == personalSourceID { return "Account personale" }
        return source.title
    }

    private func link(for event: EKEvent, workPrimary: String?) -> URL {
        let calendar = event.calendar
        let source = calendar?.source?.sourceIdentifier
        if let workAccount, source != nil, source == workSourceID {
            let calendarID = calendar?.calendarIdentifier == workPrimary ? workAccount : nil
            return GoogleEventLink.page(for: event, calendarID: calendarID, account: workAccount)
        }
        let calendarID = calendar.flatMap { googleCalendarIDs[$0.calendarIdentifier] }
        return GoogleEventLink.page(for: event, calendarID: calendarID,
                                    account: source != nil && source == personalSourceID ? personalAccount : nil)
    }

    private func agendaEvent(_ event: EKEvent, workPrimary: String?) -> AgendaEvent {
        AgendaEvent(
            id: (event.calendarItemIdentifier) + "|" + String(event.startDate.timeIntervalSince1970),
            title: event.title?.isEmpty == false ? event.title! : "(senza titolo)",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            calendarTitle: event.calendar?.title ?? "",
            colorHex: Self.hex(event.calendar?.cgColor),
            link: link(for: event, workPrimary: workPrimary).absoluteString
        )
    }

    static func hex(_ color: CGColor?) -> String {
        guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return "#8E8E93" }
        return String(format: "#%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
    }
}

/// Builds the Google Calendar page for an Apple Calendar event.
///
/// Google's event link is `/calendar/event?eid=` + base64("<eventId> <calendarId>").
/// - eventId: for events created on Google, the iCal UID minus "@google.com";
///   for invitations with a foreign UID, "_" + base32hex(UID); recurring instances add "_<start in UTC>".
/// - calendarId: Apple doesn't expose it; it comes from Google's calendar list (see `linkGoogleCalendars`).
///   Without it, or for special calendars (birthdays, holidays), we open the event's day instead.
/// - account: `authuser=<address>` picks the Google account when several are signed in to the web app.
enum GoogleEventLink {
    static func page(for event: EKEvent, calendarID: String?, account: String?) -> URL {
        let accountItem = account.map { [URLQueryItem(name: "authuser", value: $0)] } ?? []
        if let calendarID, !calendarID.contains("#"), let eid = eid(for: event, calendarID: calendarID) {
            var components = URLComponents(string: "https://calendar.google.com/calendar/event")!
            components.queryItems = [URLQueryItem(name: "eid", value: eid)] + accountItem
            if let url = components.url { return url }
        }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: event.startDate)
        var components = URLComponents(string: "https://calendar.google.com/calendar/r/day/\(c.year!)/\(c.month!)/\(c.day!)")!
        if !accountItem.isEmpty { components.queryItems = accountItem }
        return components.url!
    }

    private static func eid(for event: EKEvent, calendarID: String) -> String? {
        guard let uid = event.calendarItemExternalIdentifier, !uid.isEmpty else { return nil }

        var eventID = uid.hasSuffix("@google.com") ? String(uid.dropLast("@google.com".count))
                                                    : "_" + base32hex(Data(uid.utf8)).lowercased()
        if event.hasRecurrenceRules {
            let occurrence = event.occurrenceDate ?? event.startDate!
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if event.isAllDay {
                formatter.dateFormat = "yyyyMMdd"
            } else {
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            }
            eventID += "_" + formatter.string(from: occurrence)
        }

        let shortCalendar = calendarID
            .replacingOccurrences(of: "@gmail.com", with: "@m")
            .replacingOccurrences(of: "@group.calendar.google.com", with: "@g")
        return Data("\(eventID) \(shortCalendar)".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
    }

    /// RFC 4648 base32 with the "extended hex" alphabet, no padding.
    private static func base32hex(_ data: Data) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUV")
        var output = "", buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
        }
        if bits > 0 { output.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return output
    }
}

/// Opens a Google Calendar or Google Tasks page in the matching installed web app (Chrome PWA),
/// or in the browser if that web app is missing.
enum CalendarWebApp {
    /// - Parameter reusing: start of the addresses of open windows that may be reused for the page
    ///   (default: any page of the same site).
    static func open(_ page: URL, reusing prefixes: [String]? = nil) {
        guard let host = page.host else { return }
        if reuseOpenWindow(for: page, prefixes: prefixes ?? ["https://\(host)"]) { return }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
              let appID = installedApp(host: host)?.id else {
            NSWorkspace.shared.open(page)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--app-id=\(appID)", "--app-launch-url-for-shortcuts-menu-item=\(page.absoluteString)"]
        configuration.createsNewApplicationInstance = true // hands the request to the running Chrome
        NSWorkspace.shared.openApplication(at: chrome, configuration: configuration) { _, error in
            if let error {
                log.error("Opening Calendar web app failed: \(error.localizedDescription)")
                Task { @MainActor in NSWorkspace.shared.open(page) }
            }
        }
    }

    /// Brings the web app to the front as it is, or launches it if it isn't running.
    static func show(host: String) {
        guard let app = installedApp(host: host) else {
            if let page = URL(string: "https://\(host)/") { NSWorkspace.shared.open(page) }
            return
        }
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { log.error("Showing web app failed: \(error.localizedDescription)") }
        }
    }

    /// Loads the page into a Calendar window that is already open (the web app's, normally) instead of
    /// opening a new one. Needs Automation permission for Chrome; the first call asks the user.
    private static func reuseOpenWindow(for page: URL, prefixes: [String]) -> Bool {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty else { return false }
        func quoted(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
        }
        let target = quoted(page.absoluteString)
        let matches = prefixes.map { "(URL of active tab of w) starts with \"\(quoted($0))\"" }.joined(separator: " or ")
        let source = """
        tell application "Google Chrome"
            repeat with w in windows
                if (\(matches)) and (count of tabs of w) is 1 then
                    set URL of active tab of w to "\(target)"
                    set index of w to 1
                    activate
                    return true
                end if
            end repeat
        end tell
        return false
        """
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            log.error("Reusing web app window failed: \(error[NSAppleScript.errorMessage] as? String ?? "?", privacy: .public)")
            return false
        }
        return result?.booleanValue ?? false
    }

    private static func installedApp(host: String) -> (url: URL, id: String)? {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Chrome Apps.localized", isDirectory: true)
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for app in apps where app.pathExtension == "app" {
            guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  let start = info["CrAppModeShortcutURL"] as? String,
                  URL(string: start)?.host == host,
                  let id = info["CrAppModeShortcutID"] as? String else { continue }
            return (app, id)
        }
        return nil
    }
}
