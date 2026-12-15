import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opening TasksBridge while it runs (Spotlight, Finder, Launchpad) shows its window, even with the
    /// menu bar icon hidden. A launch (at login, or when it wasn't running) stays silent: that is not a reopen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { AppModel.shared.showSettings() }
        return false
    }

    /// Clicks in the widgets arrive as tasksbridge://open?url=… and open in the Google Calendar web app.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let id = EventLink.eventID(from: url) {
                MainActor.assumeIsolated { EventWindow.shared.show(eventID: id, monitor: AppModel.shared.eventMonitor) }
            } else if url == AgendaLink.showCalendar {
                CalendarWebApp.show(host: "calendar.google.com")
            } else if let page = AgendaLink.page(from: url) {
                CalendarWebApp.open(page)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let monitor = AppModel.shared.eventMonitor
            guard monitor.hasLiveActivities else { return .terminateNow }
            Task {
                await monitor.endLiveActivities()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    /// SwiftUI may quit an app when its last window closes — and closing the menu bar menu or the
    /// Settings window counts. A menu bar app must keep running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct TasksBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared
    @StateObject private var monitor = AppModel.shared.eventMonitor
    /// Cmd-dragging the icon out of the menu bar sets this to false; the app keeps syncing without it.
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true

    var body: some Scene {
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuContent(model: model, auth: model.auth)
        } label: {
            Image(systemName: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.menu)

        // The event about to start (or on now, without a Live Activity): only in the menu bar while
        // there is one, also with TasksBridge's own icon hidden.
        MenuBarExtra(isInserted: Binding(get: { !monitor.barEvents.isEmpty }, set: { _ in })) {
            EventPanel(monitor: monitor, preferredID: monitor.barEvents.first?.id)
        } label: {
            // The system's own icon-and-title spacing, the same as other apps' items.
            Label(monitor.barLabel, systemImage: "calendar")
                .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)

        // The Settings window is an AppKit window (SettingsWindow) rather than a SwiftUI Window scene,
        // so the Spotlight command can open it even when the menu bar icon is hidden, and widget links
        // can't make SwiftUI open it by mistake.
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: GoogleAuth

    var body: some View {
        Text(model.statusLine)
        if let detail = model.detailLine {
            Text(detail)
        }
        Divider()
        Button("Sincronizza ora") { model.syncNow(refreshingCalendars: true) }
            .keyboardShortcut("r")
            .disabled(model.status == .syncing)
        Button("Mostra TasksBridge") { model.showSettings() }
        .keyboardShortcut(",")
        Divider()
        Button("Esci da TasksBridge") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
