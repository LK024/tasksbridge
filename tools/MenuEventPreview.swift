// Mock-ups of the "event in the menu bar" feature, rendered to PNG for design review.
// Build: swiftc -parse-as-library tools/MenuEventPreview.swift -o /tmp/menuprev && /tmp/menuprev design/menubar
import AppKit
import SwiftUI

// MARK: - Sample data

struct MockEvent: Identifiable {
    let id = UUID()
    var title: String
    var time: String
    var calendar: String
    var account: String
    var color: Color
    var meet: String?
    var location: String?
    var attendees: [(String, String)] = []   // name, status symbol
    var notes: AttributedString?
}

func notes(_ parts: [(String, String?)]) -> AttributedString {
    var out = AttributedString()
    for (text, link) in parts {
        var piece = AttributedString(text)
        if let link, let url = URL(string: link) {
            piece.link = url
            piece.foregroundColor = Color(red: 0.16, green: 0.5, blue: 0.95)
            piece.underlineStyle = .single
        }
        out += piece
    }
    return out
}

let riunione = MockEvent(
    title: "Riunione di dipartimento", time: "14:30 – 16:00", calendar: "Scuola", account: "Account di lavoro",
    color: Color(red: 0.96, green: 0.32, blue: 0.12), meet: "abc-defg-hij", location: "Aula magna · sede centrale",
    attendees: [("Marco Rossi", "checkmark.circle.fill"), ("Giulia Bianchi", "checkmark.circle.fill"),
                ("Paolo Verdi", "questionmark.circle"), ("+ altri 9", "")],
    notes: notes([("Ordine del giorno:\n1. Programmazione del secondo quadrimestre\n2. Prove comuni di matematica\n\nMateriale: ", nil),
                  ("drive.google.com/…/Programmazione", "https://drive.google.com"),
                  ("\nVerbale precedente: ", nil), ("docs.google.com/…/Verbale-12-11", "https://docs.google.com")]))

let colloquio = MockEvent(
    title: "Colloquio genitori 3E", time: "15:00 – 15:15", calendar: "Personale", account: "Account personale",
    color: Color(red: 0.2, green: 0.71, blue: 0.47), meet: "kxq-pmzr-tuv")

let palestra = MockEvent(title: "Palestra", time: "19:00 – 20:30", calendar: "Personale", account: "Account personale",
                         color: Color(red: 0.2, green: 0.71, blue: 0.47), location: "Via Emilia Est 12, Parma")

// MARK: - Menu bar strip

struct MenuBarStrip: View {
    var label: String
    var highlighted: Bool
    var body: some View {
        HStack(spacing: 14) {
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "calendar").font(.system(size: 13, weight: .medium))
                Text(label).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(highlighted ? 0.25 : 0)))
            Image(systemName: "checkmark.circle")       // TasksBridge's own icon
            Image(systemName: "battery.75percent")
            Image(systemName: "wifi")
            Image(systemName: "switch.2")
            Text("lun 14 dic  14:35").font(.system(size: 13, weight: .medium))
        }
        .font(.system(size: 14))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}

// MARK: - Popover

struct EventDetail: View {
    var event: MockEvent
    var status: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text("\(event.time) · \(status)").font(.system(size: 12)).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        Circle().fill(event.color).frame(width: 7, height: 7)
                        Text("\(event.calendar) · \(event.account)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if let meet = event.meet {
                VStack(spacing: 4) {
                    HStack(spacing: 7) {
                        Image(systemName: "video.fill")
                        Text("Partecipa con Google Meet").fontWeight(.semibold)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.1, green: 0.45, blue: 0.91)))
                    Text("meet.google.com/\(meet)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            if let location = event.location {
                Label { Text(location) } icon: { Image(systemName: "mappin.and.ellipse").foregroundStyle(.secondary) }
                    .font(.system(size: 12))
            }
            if !event.attendees.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label { Text("12 partecipanti · 8 sì, 1 forse") } icon: { Image(systemName: "person.2").foregroundStyle(.secondary) }
                    ForEach(event.attendees, id: \.0) { name, symbol in
                        HStack(spacing: 5) {
                            if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.secondary) }
                            Text(name).foregroundStyle(symbol.isEmpty ? .secondary : .primary)
                        }
                        .padding(.leading, 26)
                    }
                }
                .font(.system(size: 12))
            }
            if let notes = event.notes {
                Divider()
                Text(notes).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct Popover: View {
    var events: [(MockEvent, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EventDetail(event: events[0].0, status: events[0].1)
            if events.count > 1 {
                Divider()
                Text("ANCHE ADESSO").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(events.dropFirst(), id: \.0.id) { event, status in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.title).font(.system(size: 13, weight: .medium))
                            Text("\(event.time) · \(status)").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if event.meet != nil {
                            Image(systemName: "video.fill").font(.system(size: 11)).foregroundStyle(.white)
                                .frame(width: 30, height: 24)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.1, green: 0.45, blue: 0.91)))
                        }
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                }
            }
            Divider()
            HStack {
                Label("Apri in Google Calendar", systemImage: "arrow.up.forward.app")
                Spacer()
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 330)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }
}

// MARK: - Settings section

struct SettingsMock: View {
    @State var enabled = true
    @State var early = true
    @State var minutes = 5
    @State var format = 0
    var body: some View {
        Form {
            Section {
                Toggle("Mostra l'evento nella barra dei menu", isOn: $enabled)
                Toggle("Mostralo prima dell'inizio", isOn: $early)
                Picker("In anticipo di", selection: $minutes) {
                    ForEach([1, 2, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) }
                }
                Picker("Tempo mostrato", selection: $format) {
                    Text("Tempo rimanente · 25 min").tag(0)
                    Text("Ora di fine · fino alle 16:00").tag(1)
                }
            } header: {
                Text("Evento nella barra dei menu")
            } footer: {
                Text("Compare durante gli eventi dei calendari del widget, esclusi quelli di tutto il giorno e quelli che hai rifiutato, e scompare alla fine. Funziona anche se l'icona di TasksBridge è nascosta.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Scenes

struct Scene: View {
    var label: String
    var events: [(MockEvent, String)]
    var dark: Bool
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            MenuBarStrip(label: label, highlighted: true)
            Popover(events: events).padding(.trailing, 190).padding(.bottom, 26)
        }
        .frame(width: 720)
        .background(
            LinearGradient(colors: dark ? [Color(red: 0.12, green: 0.16, blue: 0.3), Color(red: 0.32, green: 0.18, blue: 0.36)]
                                        : [Color(red: 0.45, green: 0.62, blue: 0.86), Color(red: 0.78, green: 0.66, blue: 0.82)],
                           startPoint: .top, endPoint: .bottom))
    }
}

struct BarStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([("Prima dell'inizio", "Riunione di dipar… · tra 5 min"),
                     ("Durante · tempo rimanente", "Riunione di dipar… · 25 min"),
                     ("Durante · ultima ora", "Riunione di dipar… · 1 h 10 min"),
                     ("Durante · ora di fine", "Riunione di dipar… · fino alle 16:00"),
                     ("Titolo corto", "Palestra · 48 min")], id: \.0) { caption, label in
                VStack(alignment: .leading, spacing: 3) {
                    Text(caption).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    MenuBarStrip(label: label, highlighted: false)
                        .background(.black.opacity(0.18))
                }
            }
        }
        .padding(14)
        .frame(width: 720)
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.3), Color(red: 0.32, green: 0.18, blue: 0.36)],
                                   startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - Rendering

@MainActor func render<V: View>(_ view: V, dark: Bool, to url: URL) {
    let host = NSHostingView(rootView: view)
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = host.appearance
    window.contentView = host
    let size = host.fittingSize
    window.setContentSize(size)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        host.cacheDisplay(in: host.bounds, to: rep)
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print(url.lastPathComponent, size)
}

@main
struct MenuEventPreview {
    @MainActor static func main() {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for dark in [false, true] {
            let suffix = dark ? "scuro" : "chiaro"
            render(Scene(label: "Riunione di dipar… · 25 min", events: [(riunione, "termina tra 25 min")], dark: dark),
                   dark: dark, to: out.appendingPathComponent("1-riunione-meet-\(suffix).png"))
            render(Scene(label: "Colloquio genitori… · 10 min", events: [(colloquio, "termina tra 10 min"), (riunione, "termina tra 1 h 25 min")], dark: dark),
                   dark: dark, to: out.appendingPathComponent("2-sovrapposti-\(suffix).png"))
            render(Scene(label: "Palestra · tra 5 min", events: [(palestra, "inizia tra 5 min")], dark: dark),
                   dark: dark, to: out.appendingPathComponent("3-senza-meet-prima-\(suffix).png"))
            render(SettingsMock().padding(10).background(Color(nsColor: .windowBackgroundColor)),
                   dark: dark, to: out.appendingPathComponent("4-impostazioni-\(suffix).png"))
        }
        render(BarStates(), dark: true, to: out.appendingPathComponent("0-stati-barra.png"))
    }
}
