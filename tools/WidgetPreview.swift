// Renders the agenda widget with sample data to PNG files, for design review.
// Build: swiftc -parse-as-library Shared/Agenda.swift TasksBridgeWidgets/AgendaViews.swift TasksBridgeWidgets/CompleteTaskIntent.swift tools/WidgetPreview.swift -o preview
import AppKit
import SwiftUI

@main
struct WidgetPreview {
    @MainActor static func main() {
        AgendaView.interactive = false
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(byAdding: .minute, value: day * 1440 + h * 60 + m, to: today)! }
        func event(_ t: String, _ d: Int, _ h: Int, _ len: Int, _ color: String) -> AgendaEvent {
            AgendaEvent(id: t, title: t, start: at(d, h), end: at(d, h, len), isAllDay: false, calendarTitle: "", colorHex: color, link: "https://calendar.google.com")
        }
        func allDay(_ t: String, _ d: Int, _ color: String) -> AgendaEvent {
            AgendaEvent(id: t, title: t, start: at(d, 0), end: at(d + 1, 0), isAllDay: true, calendarTitle: "", colorHex: color, link: "https://calendar.google.com")
        }
        func task(_ t: String, _ d: Int, list: String = "Le mie attività", overdue: String? = nil) -> AgendaEvent {
            AgendaEvent(id: "task|" + t, title: t, start: at(d, 0), end: at(d + 1, 0), isAllDay: true, calendarTitle: list, colorHex: "#1A73E8",
                        link: "https://tasks.google.com", isTask: true, overdueNote: overdue)
        }
        let emptyToday = [task("Fare benzina", 1), event("Palestra", 1, 19, 90, "#33B679"), event("Riunione di dipartimento", 2, 15, 120, "#F4511E"),
                          allDay("Compleanno Anna", 3, "#8E24AA"), event("Barbiere", 3, 10, 30, "#039BE5"), task("Correggere verifiche 3E", 4)]
        let busyToday = [task("Verificare iscrizione", 0, overdue: "Scaduta · 21 nov"), task("Rinnovare abbonamento", 0, overdue: "Scaduta · 20 nov"),
                         allDay("Orientamento", 0, "#616161"), task("Comprare il latte", 0),
                         task("Correggere le verifiche", 0), event("Consiglio di classe", 0, 14, 60, "#F4511E"), event("Palestra", 0, 19, 90, "#33B679"),
                         task("Fare benzina", 1), event("Barbiere", 2, 10, 30, "#039BE5"), event("Riunione", 2, 15, 120, "#F4511E")]
        let sizes: [(AgendaView.Size, CGSize, String)] = [(.small, CGSize(width: 164, height: 164), "small"),
                                                          (.medium, CGSize(width: 344, height: 164), "medium"),
                                                          (.large, CGSize(width: 344, height: 344), "large")]
        // Days up to the first of next month, to show the month separator.
        let toNextMonth = cal.dateComponents([.day], from: today,
                                             to: cal.date(from: cal.dateComponents([.year, .month], from: cal.date(byAdding: .month, value: 1, to: today)!))!).day!
        let monthChange = [event("Palestra", 0, 19, 90, "#33B679"), task("Fare benzina", 1),
                           event("Riunione", toNextMonth - 1, 15, 60, "#F4511E"), event("Orientamento", toNextMonth, 9, 180, "#616161"),
                           event("Palestra", toNextMonth + 1, 19, 90, "#33B679")]
        // Tomorrow doesn't fit: the row with the items left out (events and tasks).
        let overflow = [task("Correggere verifiche 3D", 1), task("Correggere verifiche 3E", 1), event("Colloqui", 1, 15, 60, "#F6BF26"),
                        event("Riunione", 1, 17, 60, "#F4511E"), event("Thai", 1, 19, 90, "#33B679"),
                        event("Barbiere", 2, 10, 30, "#039BE5"), event("Cena", 2, 20, 90, "#8E24AA"),
                        event("Corsa", 3, 8, 60, "#33B679"), event("Cinema", 3, 21, 120, "#F4511E"), event("Spesa", 3, 22, 60, "#039BE5")]
        // Only tasks left out, and a mix of both, with a very full today.
        let mixed = [event("Assemblea", 0, 8, 60, "#F4511E")] + (1...9).map { task("Task numero \($0)", 0) } + [event("Cena", 0, 20, 90, "#8E24AA")]
        // Titles that just fit, and others that don't, in the small widget.
        let long = [task("Correggere verifiche 3D", 0), task("Correggere verifiche 3E", 0), event("Thai", 0, 19, 90, "#33B679"),
                    event("Posta e pacchi", 1, 11, 60, "#F4511E")]
        let cut = [task("Verificare l'iscrizione all'assicurazione", 0), event("Consiglio di classe", 0, 14, 60, "#039BE5"),
                   event("Riunione di dipartimento", 0, 16, 60, "#8E24AA"), event("Thai", 0, 19, 90, "#33B679"),
                   event("Conferma appuntamento dal parrucchiere in centro", 1, 10, 30, "#F4511E"), task("Fare benzina", 1)]
        for (name, events) in [("titoli-lunghi", long), ("titoli-tagliati", cut), ("oggi-vuoto", emptyToday), ("oggi-pieno", busyToday), ("cambio-mese", monthChange),
                               ("altri-eventi", overflow), ("altri-misti", mixed)] {
            for scheme in [ColorScheme.light, .dark] {
                let row = HStack(alignment: .top, spacing: 20) {
                    ForEach(sizes, id: \.2) { size, frame, _ in
                        AgendaView(entry: AgendaEntry(date: Date(), events: events, hasData: true, ticked: ["Comprare il latte"]), size: size, margin: 17.5)
                            .padding(17.5)
                            .frame(width: frame.width, height: frame.height)
                            .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.96))
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                }
                .padding(24)
                .background(scheme == .dark ? Color(white: 0.06) : Color(red: 0.80, green: 0.85, blue: 0.93))
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: row)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try! rep.representation(using: .png, properties: [:])!
                        .write(to: out.appendingPathComponent("\(name)-\(scheme == .dark ? "scuro" : "chiaro").png"))
                }
            }
        }
    }
}
