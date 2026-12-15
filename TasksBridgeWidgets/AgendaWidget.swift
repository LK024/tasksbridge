import SwiftUI
import WidgetKit

@main
struct TasksBridgeWidgets: WidgetBundle {
    var body: some Widget {
        AgendaWidget()
        if #available(macOS 27.3, *) { EventLiveActivity() }
    }
}

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AgendaWidget", provider: AgendaProvider()) { entry in
            AgendaWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Agenda")
        .description("Eventi e task dei prossimi giorni. Un clic li apre in Google Calendar o Google Tasks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var margins
    let entry: AgendaEntry

    var body: some View {
        AgendaView(entry: entry, size: AgendaView.Size(family), margin: margins.leading)
            .widgetURL(AgendaLink.showCalendar)
    }
}

extension AgendaView.Size {
    init(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        default: self = .large
        }
    }
}

// MARK: - Timeline

struct AgendaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgendaEntry {
        let now = Date()
        let sample = AgendaEvent(id: "sample", title: "Evento", start: now, end: now.addingTimeInterval(3600), isAllDay: false,
                                 calendarTitle: "", colorHex: "#2F7BF6", link: "https://calendar.google.com")
        return AgendaEntry(date: now, events: [sample], hasData: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (AgendaEntry) -> Void) {
        completion(entry(at: Date(), from: AgendaSnapshot.load()))
    }

    /// One entry now, one each time an event ends (so finished events drop off on time) and one at midnight.
    /// The app also reloads the timeline whenever events or tasks change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<AgendaEntry>) -> Void) {
        let snapshot = AgendaSnapshot.load()
        let ticked = PendingCompletions.taskIDs
        let now = Date()
        let ends = Set((snapshot?.events ?? []).filter { !$0.task }.map(\.end).filter { $0 > now }).sorted().prefix(30)
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let dates = ([now] + ends + [midnight]).sorted()
        completion(Timeline(entries: dates.map { entry(at: $0, from: snapshot, ticked: ticked) }, policy: .after(midnight)))
    }

    private func entry(at date: Date, from snapshot: AgendaSnapshot?, ticked: Set<String> = PendingCompletions.taskIDs) -> AgendaEntry {
        // Tasks stay for their whole day; overdue ones were already moved to today by the app.
        AgendaEntry(date: date, events: (snapshot?.events ?? []).filter { $0.end > date }, hasData: snapshot != nil,
                    ticked: ticked)
    }
}
