import EventKit
import SwiftUI

/// The panel under the menu bar's event item: the event's details, its call button, and any other
/// event happening at the same time.
struct EventPanel: View {
    @ObservedObject var monitor: EventMonitor
    /// The event the panel was opened for, until another one is chosen in it.
    var preferredID: String?
    @State private var selectedID: String?

    private static let meetBlue = Color(red: 0.1, green: 0.45, blue: 0.91)

    var body: some View {
        let events = monitor.events
        let main = events.first { $0.id == selectedID } ?? events.first { $0.id == preferredID } ?? events.first
        VStack(alignment: .leading, spacing: 12) {
            if let main {
                EventDetails(event: main, monitor: monitor)
                let others = events.filter { $0.id != main.id }
                if !others.isEmpty {
                    Divider()
                    Text("ANCHE ADESSO").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(others) { other in
                        otherRow(other)
                    }
                }
                Divider()
                Button { monitor.openInCalendar(main) } label: {
                    Label("Apri in Google Calendar", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            } else {
                Text("Nessun evento in corso").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func otherRow(_ event: NowEvent) -> some View {
        HStack(spacing: 8) {
            Button { selectedID = event.id } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text("\(EventDetails.timeRange(event)) · \(monitor.status(of: event))")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let meeting = event.meeting {
                Button { monitor.join(event) } label: {
                    Image(systemName: "video.fill").font(.system(size: 11)).foregroundStyle(.white)
                        .frame(width: 30, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Self.meetBlue))
                }
                .buttonStyle(.plain)
                .help(meeting.buttonTitle)
            }
            Button { selectedID = event.id } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
    }
}

struct EventDetails: View {
    let event: NowEvent
    @ObservedObject var monitor: EventMonitor
    @State private var notesHeight: CGFloat = 0

    private static let meetBlue = Color(red: 0.1, green: 0.45, blue: 0.91)
    private static let maxNotesHeight: CGFloat = 260

    static func timeRange(_ event: NowEvent) -> String {
        "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let meeting = event.meeting {
                VStack(spacing: 4) {
                    Button { monitor.join(event) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "video.fill")
                            Text(meeting.buttonTitle).fontWeight(.semibold)
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Self.meetBlue))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text(meeting.display).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let location = event.location {
                Label { Text(location).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                .textSelection(.enabled)
            }
            if event.attendees.count > 1 { attendees }
            if let notes = event.notes {
                Divider()
                // Long descriptions scroll inside the panel instead of stretching it.
                ScrollView {
                    Text(notes)
                        .font(.system(size: 12))
                        .tint(Color(nsColor: .linkColor))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notesHeight = $0 }
                }
                .frame(height: min(max(notesHeight, 16), Self.maxNotesHeight))
                .scrollIndicators(notesHeight > Self.maxNotesHeight ? .automatic : .never)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            monitor.open(url, from: event)
            return .handled
        })
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text("\(Self.timeRange(event)) · \(monitor.status(of: event))").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Circle().fill(event.color).frame(width: 7, height: 7)
                    Text([event.calendarTitle, event.accountLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var attendees: some View {
        let yes = event.attendees.filter { $0.status == .accepted }.count
        let maybe = event.attendees.filter { $0.status == .tentative }.count
        var summary = "\(event.attendees.count) partecipanti · \(yes) sì"
        if maybe > 0 { summary += ", \(maybe) forse" }
        let shown = event.attendees.prefix(4)
        return VStack(alignment: .leading, spacing: 3) {
            Label { Text(summary) } icon: { Image(systemName: "person.2").foregroundStyle(.secondary) }
            ForEach(Array(shown), id: \.self) { person in
                HStack(spacing: 5) {
                    Image(systemName: Self.symbol(for: person.status)).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(person.name).lineLimit(1)
                }
                .padding(.leading, 26)
            }
            if event.attendees.count > shown.count {
                Text("+ altri \(event.attendees.count - shown.count)").foregroundStyle(.secondary).padding(.leading, 26)
            }
        }
        .font(.system(size: 12))
    }

    private static func symbol(for status: EKParticipantStatus) -> String {
        switch status {
        case .accepted: "checkmark.circle.fill"
        case .declined: "xmark.circle"
        case .tentative: "questionmark.circle"
        default: "circle"
        }
    }
}
