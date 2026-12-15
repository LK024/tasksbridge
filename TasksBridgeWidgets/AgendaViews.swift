import SwiftUI
import WidgetKit

struct AgendaEntry: TimelineEntry {
    let date: Date
    let events: [AgendaEvent]
    let hasData: Bool
    /// Tasks ticked in the widget that the app hasn't finished completing yet (shown as done).
    var ticked: Set<String> = []
}

typealias AgendaDay = (day: Date, items: [AgendaEvent])

/// The agenda widget. Today always comes first, saying so when it is empty (like Google Calendar).
/// - small: Apple Calendar style (day headings, one-line rows) so titles have the full width;
/// - medium/large: a card per day with a date column on the left, like Google Calendar on the phone.
/// When the last day shown doesn't fit, a row says how many of its items are left out.
/// Tasks: the blue circle completes them, the title opens them; overdue tasks are folded into one red row.
struct AgendaView: View {
    enum Size { case small, medium, large }

    let entry: AgendaEntry
    let size: Size
    /// The system's margin around the content (about 17.5 pt on the desktop).
    let margin: CGFloat
    /// Off only for the design previews (tools/WidgetPreview.swift): image rendering can't draw links or buttons.
    nonisolated(unsafe) static var interactive = true

    var body: some View {
        if !entry.hasData {
            Text("Apri TasksBridge e consenti l'accesso al Calendario.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if size == .small {
            CompactAgenda(entry: entry)
        } else {
            // Widgets measure about 344×164 and 344×344 pt; minus the 10 pt left around the day cards.
            ColumnAgenda(entry: entry, budget: size == .medium ? 144 : 324, outset: max(0, margin - 10))
        }
    }

    /// Items grouped by day, today first even when it has nothing.
    /// Overdue tasks (all placed on today by the app) become a single row when there are several.
    static func days(_ entry: AgendaEntry) -> [AgendaDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: entry.date)
        var result: [AgendaDay] = [(today, [])]
        for item in entry.events {
            let day = calendar.startOfDay(for: max(item.start, today))
            if let last = result.indices.last, result[last].day == day {
                result[last].items.append(item)
            } else {
                result.append((day, [item]))
            }
        }
        let overdue = result[0].items.filter(\.isOverdue)
        if !overdue.isEmpty {
            let rest = result[0].items.filter { !$0.isOverdue }
            let folded = overdue.count == 1 ? overdue[0] : AgendaEvent(
                id: "overdue", title: "\(overdue.count) task scaduti", start: today,
                end: calendar.date(byAdding: .day, value: 1, to: today) ?? today, isAllDay: true,
                calendarTitle: "", colorHex: "#1A73E8", link: "https://tasks.google.com/", isTask: true,
                overdueNote: overdue.map(\.title).joined(separator: ", "))
            result[0].items = [folded] + rest
        }
        return result
    }
}

extension AgendaEvent {
    var isOverdue: Bool { task && overdueNote != nil }
}

/// Wraps content in a link to a page (Google Calendar or Google Tasks).
struct ItemLink<Content: View>: View {
    let page: String
    @ViewBuilder let content: Content

    var body: some View {
        if AgendaView.interactive {
            Link(destination: AgendaLink.widgetURL(opening: page)) { content }
        } else {
            content
        }
    }
}

/// A task's circle: blue button that completes it, a tick once clicked, red (not a button) when overdue.
struct TaskCircle: View {
    let item: AgendaEvent
    let ticked: Bool
    let size: CGFloat

    var body: some View {
        if item.isOverdue {
            symbol("circle", Color.red)
        } else if ticked {
            symbol("checkmark.circle.fill", Color(hex: item.colorHex))
        } else if AgendaView.interactive, let taskID = item.taskID {
            Button(intent: CompleteTaskIntent(taskID: taskID)) {
                symbol("circle", Color(hex: item.colorHex))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            symbol("circle", Color(hex: item.colorHex))
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
    }
}

// MARK: - Medium / large: date column

struct ColumnAgenda: View {
    let entry: AgendaEntry
    /// Vertical space for content, in points.
    let budget: CGFloat
    /// How far cards reach into the system's margins (leaving 10 pt).
    let outset: CGFloat

    // Row heights measured on rendered previews and on the real widget.
    private let twoLines: CGFloat = 29
    private let oneLine: CGFloat = 15
    private let rowGap: CGFloat = 5
    private let groupGap: CGFloat = 4
    private let moreHeight: CGFloat = 13
    /// Padding inside a day card.
    private let cardPadding: CGFloat = 5
    private let cardInset: CGFloat = 6
    private let badgeHeight: CGFloat = 38
    /// Month separator ("Dicembre") shown when the agenda crosses into a new month, like Google Calendar.
    private let monthHeight: CGFloat = 20

    /// List names only help when tasks come from more than one list.
    private var showsListNames: Bool {
        Set(entry.events.filter(\.task).map(\.calendarTitle)).count > 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: groupGap) {
            ForEach(days, id: \.day) { group in
                if startsMonth(group.day) {
                    Text(group.day.formatted(.dateTime.month(.wide)).capitalized)
                        .font(.callout.weight(.semibold))
                        .frame(height: monthHeight)
                        .padding(.leading, cardInset)
                }
                card(group)
            }
            Spacer(minLength: 0)
        }
        // minHeight 0: if content is a point or two too tall it stays anchored to the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .padding(-outset)
    }

    private func card(_ group: FittedDay) -> some View {
        let isToday = Calendar.current.isDate(group.day, inSameDayAs: entry.date)
        return HStack(alignment: .top, spacing: 10) {
            DateBadge(day: group.day, isToday: isToday)
            VStack(alignment: .leading, spacing: rowGap) {
                if group.items.isEmpty && group.hidden.isEmpty {
                    Text("Nessun evento oggi")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, ItemRow.leadingColumn + ItemRow.gap)
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                }
                ForEach(group.items) { item in
                    ItemRow(item: item, showsListName: showsListNames,
                            ticked: item.taskID.map(entry.ticked.contains) ?? false)
                }
                if !group.hidden.isEmpty {
                    MoreRow(day: group.day, hidden: group.hidden, compact: false)
                }
            }
        }
        .padding(.vertical, cardPadding)
        .padding(.horizontal, cardInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isToday ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
        }
    }

    /// A day opens a new month when the day before it in the list is in another month.
    private func startsMonth(_ day: Date) -> Bool {
        let shown = AgendaView.days(entry).map(\.day)
        guard let index = shown.firstIndex(of: day), index > 0 else { return false }
        return !Calendar.current.isDate(day, equalTo: shown[index - 1], toGranularity: .month)
    }

    private func height(of item: AgendaEvent) -> CGFloat {
        ItemRow.hasSubtitle(item, showsListName: showsListNames) ? twoLines : oneLine
    }

    private typealias FittedDay = (day: Date, items: [AgendaEvent], hidden: [AgendaEvent])

    /// As many rows as fit in `budget`. If a day doesn't fit completely it is the last one,
    /// and `hidden` has the items it leaves out (their row's space is counted too).
    private var days: [FittedDay] {
        var used: CGFloat = 0
        var result: [FittedDay] = []
        for group in AgendaView.days(entry) {
            let gap = (result.isEmpty ? 0 : groupGap) + (startsMonth(group.day) ? monthHeight + groupGap : 0)
            func cardHeight(showing count: Int) -> CGFloat {
                var rows = group.items.prefix(count).map(height(of:))
                if count < group.items.count { rows.append(moreHeight) }
                let content = rows.reduce(0, +) + CGFloat(max(rows.count - 1, 0)) * rowGap
                return max(badgeHeight, content) + 2 * cardPadding
            }
            var count = group.items.count
            while count > 0 && used + gap + cardHeight(showing: count) > budget { count -= 1 }
            let height = cardHeight(showing: count)
            // Today is always shown; another day only if at least its "n more" row fits.
            if !result.isEmpty && used + gap + height > budget { break }
            result.append((group.day, Array(group.items.prefix(count)), Array(group.items.dropFirst(count))))
            used += gap + height
            if count < group.items.count { break }
        }
        return result
    }
}

struct DateBadge: View {
    let day: Date
    let isToday: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isToday ? Color.accentColor : .secondary)
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isToday ? Color.white : .primary)
                .frame(width: 26, height: 26)
                .background { if isToday { Circle().fill(Color.accentColor) } }
        }
        .frame(width: 30)
    }
}

struct ItemRow: View {
    let item: AgendaEvent
    let showsListName: Bool
    let ticked: Bool

    /// Leading column holding the event colour bar or the task circle, both centred on the same axis,
    /// followed by the same gap, so all titles start at the same x.
    static let leadingColumn: CGFloat = 12
    static let gap: CGFloat = 6

    static func hasSubtitle(_ item: AgendaEvent, showsListName: Bool) -> Bool {
        !item.task || item.overdueNote != nil || showsListName
    }

    var body: some View {
        Group {
            if item.task {
                // The circle (its own button) stands where events have their bar; the text opens the task.
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: Self.gap) {
                        TaskCircle(item: item, ticked: ticked, size: 10)
                            .frame(width: Self.leadingColumn)
                        ItemLink(page: item.link) {
                            title
                                .strikethrough(ticked)
                                .foregroundStyle(ticked ? .secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if Self.hasSubtitle(item, showsListName: showsListName) {
                        ItemLink(page: item.link) {
                            subtitleText.padding(.leading, Self.leadingColumn + Self.gap)
                        }
                    }
                }
            } else {
                ItemLink(page: item.link) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: item.colorHex))
                            .frame(width: 4)
                            .frame(width: Self.leadingColumn)
                        VStack(alignment: .leading, spacing: 1) {
                            title
                            subtitleText
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View {
        Text(item.title)
            .font(.callout.weight(.medium))
            .lineLimit(1)
    }

    private var subtitleText: some View {
        Text(subtitle)
            .font(.caption2)
            .foregroundStyle(item.overdueNote != nil ? Color.red : .secondary)
            .lineLimit(1)
    }

    private var subtitle: String {
        if let overdue = item.overdueNote { return overdue }
        if item.task { return item.calendarTitle }
        if item.isAllDay { return "Tutto il giorno" }
        return "\(item.start.formatted(date: .omitted, time: .shortened)) – \(item.end.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Small: Apple Calendar style

struct CompactAgenda: View {
    let entry: AgendaEntry

    private enum Line: Identifiable {
        case heading(Date, today: Bool, first: Bool)
        case empty
        case item(AgendaEvent)
        case more(Date, hidden: [AgendaEvent])

        var id: String {
            switch self {
            case .heading(let day, _, _): "h\(day.timeIntervalSince1970)"
            case .empty: "empty"
            case .item(let item): item.id
            case .more: "more"
            }
        }
    }

    // The widget measures about 164×164 pt, minus the margins.
    // A row takes 16 pt including its padding. Headings count slightly less than their real height, so two
    // days can use a couple of points of the bottom margin instead of losing a row.
    private let budget: CGFloat = 128
    private let headingHeight: CGFloat = 13
    private let headingGap: CGFloat = 6
    private let rowHeight: CGFloat = 13
    private let rowGap: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                switch line {
                case let .heading(day, today, first):
                    Text(heading(day))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(today ? Color.accentColor : .secondary)
                        .lineLimit(1)
                        .padding(.top, first ? 0 : headingGap)
                        .padding(.bottom, 2)
                case .empty:
                    Text("Nessun evento oggi")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 1)
                case let .item(item):
                    Group {
                        if item.task {
                            CompactTaskRow(item: item, ticked: item.taskID.map(entry.ticked.contains) ?? false)
                        } else {
                            ItemLink(page: item.link) { CompactEventRow(item: item) }
                        }
                    }
                    .padding(.vertical, rowGap / 2)
                case let .more(day, hidden):
                    MoreRow(day: day, hidden: hidden, compact: true)
                        .padding(.vertical, rowGap / 2)
                }
            }
            Spacer(minLength: 0)
        }
        // minHeight 0: if content is a point or two too tall it stays anchored to the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Headings and rows, as many as fit; a heading always has at least one row under it.
    private var lines: [Line] {
        let calendar = Calendar.current
        var result: [Line] = []
        var used: CGFloat = 0
        for (index, group) in AgendaView.days(entry).enumerated() {
            let isToday = calendar.isDate(group.day, inSameDayAs: entry.date)
            var rows: [Line] = group.items.map { .item($0) }
            if rows.isEmpty && isToday { rows = [.empty] }

            let headingCost = headingHeight + (index == 0 ? 0 : headingGap)
            guard used + headingCost + rowHeight + rowGap <= budget else { break }
            result.append(.heading(group.day, today: isToday, first: index == 0))
            used += headingCost
            let fitting = Int((budget - used) / (rowHeight + rowGap)) // at least 1, see the guard
            if rows.count > fitting {
                let shown = fitting - 1 // the last row says how many are left out
                result += rows.prefix(shown)
                result.append(.more(group.day, hidden: Array(group.items.dropFirst(shown))))
                return result
            }
            result += rows
            used += CGFloat(rows.count) * (rowHeight + rowGap)
        }
        return result
    }

    private func heading(_ day: Date) -> String {
        if Calendar.current.isDateInTomorrow(day) { return "DOMANI" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).uppercased()
    }
}

struct CompactEventRow: View {
    /// Shared with the task row so the bar and the circle sit on one axis and titles line up.
    /// Kept tight: titles have little width here.
    static let leadingColumn: CGFloat = 9
    static let gap: CGFloat = 3
    static let trailingGap: CGFloat = 6
    static let lineHeight: CGFloat = 13
    let item: AgendaEvent

    static func trailingText(_ item: AgendaEvent) -> String? {
        if item.task { return item.isOverdue && item.id != "overdue" ? "scaduta" : nil }
        return item.isAllDay ? nil : item.start.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(hex: item.colorHex))
                .frame(width: 3)
                .frame(width: Self.leadingColumn)
            CompactTitle(item: item, ticked: false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CompactTaskRow: View {
    let item: AgendaEvent
    let ticked: Bool

    var body: some View {
        HStack(alignment: .top, spacing: CompactEventRow.gap) {
            TaskCircle(item: item, ticked: ticked, size: 8)
                .frame(width: CompactEventRow.leadingColumn, height: CompactEventRow.lineHeight)
            ItemLink(page: item.link) {
                CompactTitle(item: item, ticked: ticked)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Title on one line, with the time or "scaduta" on the right. All titles have the same size;
/// a title slightly too long gets tighter letter spacing before being cut.
struct CompactTitle: View {
    let item: AgendaEvent
    let ticked: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CompactEventRow.trailingGap) {
            Text(item.title)
                .font(.caption.weight(.medium))
                .allowsTightening(true)
                .strikethrough(ticked)
                .foregroundStyle(ticked ? .secondary : .primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: CompactEventRow.lineHeight, alignment: .leading)
            if let trailing = CompactEventRow.trailingText(item) {
                Text(trailing)
                    .font(.caption2)
                    .foregroundStyle(item.isOverdue ? Color.red : .secondary)
                    .fixedSize()
            }
        }
    }
}

// MARK: - Items that don't fit

/// "3 altri eventi": the last row of a day that doesn't fit, with the colour lines (circles for tasks)
/// of the items left out, in order. A click opens that day in Google Calendar.
struct MoreRow: View {
    let day: Date
    let hidden: [AgendaEvent]
    let compact: Bool

    private var maxMarks: Int { compact ? 4 : 6 }

    var body: some View {
        ItemLink(page: dayPage) {
            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(hidden.prefix(maxMarks)) { item in
                        if item.task {
                            Circle()
                                .strokeBorder(Color(hex: item.colorHex), lineWidth: 1.2)
                                .frame(width: 7, height: 7)
                        } else {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color(hex: item.colorHex))
                                .frame(width: 3, height: compact ? 10 : 12)
                        }
                    }
                }
                // Starts where the colour bars of the rows above start.
                .padding(.leading, compact ? (CompactEventRow.leadingColumn - 3) / 2 : (ItemRow.leadingColumn - 4) / 2)
                Text(text)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var text: String {
        let tasks = hidden.filter(\.task).count
        let events = hidden.count - tasks
        if events == 0 { return tasks == 1 ? "1 altro task" : "\(tasks) altri task" }
        if compact && tasks > 0 { return "\(hidden.count) altri" } // the marks tell which is which
        let text = events == 1 ? "1 altro evento" : "\(events) altri eventi"
        return tasks == 0 ? text : "\(text) e \(tasks) task"
    }

    /// The day's page, in the account of the first event left out.
    private var dayPage: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        var page = URLComponents(string: "https://calendar.google.com/calendar/r/day/\(c.year!)/\(c.month!)/\(c.day!)")!
        if let event = hidden.first(where: { !$0.task }),
           let account = URLComponents(string: event.link)?.queryItems?.first(where: { $0.name == "authuser" }) {
            page.queryItems = [account]
        }
        return page.string!
    }
}

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0x8E8E93
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
