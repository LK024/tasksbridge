import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// An event in progress: icon, title and time in the menu bar; a click opens the box with the details.
@available(macOS 27.3, *)
struct EventLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivityAttributes.self) { context in
            EventActivityBox(id: context.attributes.eventID, state: context.state)
                .padding(16)
                .widgetURL(EventLink.details(context.attributes.eventID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    EventActivityBox(id: context.attributes.eventID, state: context.state)
                }
            } compactLeading: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(context.state.title).fontWeight(.bold).lineLimit(1)
                }
            } compactTrailing: {
                // Stale = the app stopped updating: an end time stays true, a countdown doesn't.
                Text(context.isStale ? context.state.endTime : context.state.time).monospacedDigit()
            } minimal: {
                Image(systemName: "calendar")
            }
            .widgetURL(EventLink.details(context.attributes.eventID))
        }
    }
}

@available(macOS 27.3, *)
private struct EventActivityBox: View {
    let id: String
    let state: EventActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: state.colorHex)).frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.headline).lineLimit(2)
                    Text(state.status).font(.caption).foregroundStyle(.secondary)
                    Text([state.calendar, state.location].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let notes = state.notes {
                Text(notes).font(.caption).lineLimit(3)
            }
            HStack(spacing: 12) {
                if let callButton = state.callButton {
                    Button(intent: JoinCallIntent(eventID: id)) {
                        Label(callButton, systemImage: "video.fill")
                    }
                    .tint(.blue)
                }
                Spacer(minLength: 0)
                Link("Dettagli", destination: EventLink.details(id)).font(.callout)
            }
        }
    }
}
