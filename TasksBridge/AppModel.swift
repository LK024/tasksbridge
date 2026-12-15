import AppKit
import EventKit
import ServiceManagement
import SwiftUI
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    /// The one running instance, also reached by the Spotlight / Shortcuts commands.
    static let shared = AppModel()

    enum Status: Equatable {
        case idle
        case syncing
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastSummary: SyncEngine.Summary?
    @Published private(set) var googleLists: [GoogleListInfo] = []
    @Published private(set) var remindersAccess: EKAuthorizationStatus
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var launchAtLoginError: String?

    @Published var syncIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(syncIntervalMinutes, forKey: "syncIntervalMinutes")
            scheduleTimer()
        }
    }

    @Published private(set) var excludedListIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(excludedListIDs), forKey: "excludedListIDs") }
    }

    let auth = GoogleAuth()
    /// Separate, optional sign-in for the Google Tasks MCP server (read-only),
    /// used only to recover scheduled times. Its own client and Keychain entries.
    let mcpAuth = GoogleAuth(clientKey: "mcp-oauth-client", tokenKey: "mcp-oauth-token",
                             scope: GoogleAuth.tasksReadonlyScope,
                             legacyGrantedScopes: [GoogleAuth.tasksReadonlyScope])
    let reminders = RemindersStore()
    private lazy var api = GoogleTasksAPI(auth: auth)
    private lazy var mcp = GoogleTasksMCP(auth: mcpAuth)
    private lazy var engine = SyncEngine(api: api, mcp: mcp, reminders: reminders)
    lazy var agenda = CalendarAgenda(store: reminders.store)
    /// The event on now, for the menu bar's event item.
    lazy var eventMonitor = EventMonitor(store: reminders.store, agenda: agenda)
    @Published private(set) var calendarAccess = EKEventStore.authorizationStatus(for: .event)
    /// How many Apple calendars are linked to a Google calendar id (for direct event links).
    @Published private(set) var linkedCalendars = 0
    /// Apple Calendar accounts that could be the work Google account, and the current choice.
    @Published private(set) var calendarAccounts: [CalendarAgenda.CalendarAccount] = []
    @Published private(set) var workSourceID = ""
    @Published private(set) var workEmail = ""
    private var lastCalendarListFetch: Date?

    private var timer: Timer?
    private var syncTask: Task<Void, Never>?
    private var resyncRequested = false
    private var storeChangeTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var widgetTicks: DarwinObserver?

    init() {
        let interval = UserDefaults.standard.integer(forKey: "syncIntervalMinutes")
        syncIntervalMinutes = interval > 0 ? interval : 10
        excludedListIDs = Set(UserDefaults.standard.stringArray(forKey: "excludedListIDs") ?? [])
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder)
        googleLists = engine.state.googleLists
        linkedCalendars = agenda.googleCalendarIDs.count
        agenda.taskProvider = { [unowned self] end in self.engine.agendaTasks(until: end) }
        workSourceID = agenda.workSourceID ?? ""
        workEmail = agenda.workAccount ?? ""
        // A menu bar app has no windows, so macOS would otherwise consider it idle and quit it,
        // especially once the user hides the menu bar icon.
        ProcessInfo.processInfo.disableAutomaticTermination("TasksBridge syncs in the background")
        Task { await start() }
    }

    // MARK: Lifecycle

    private func start() async {
        if remindersAccess == .notDetermined { await requestRemindersAccess() }
        if calendarAccess == .notDetermined { await requestCalendarAccess() }
        agenda.refresh()
        eventMonitor.refresh()
        scheduleTimer()

        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(10)) // give the network time to come back
                self?.agenda.refresh()
                self?.syncNow(refreshingCalendars: true)
            }
        })

        widgetTicks = DarwinObserver(name: PendingCompletions.notificationName) { [weak self] in
            Task { @MainActor in self?.processWidgetTicks() }
        }
        processWidgetTicks() // ticks made while the app wasn't running
        WidgetCenter.shared.reloadAllTimelines() // after an update, redraw widgets with the new code

        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: reminders.store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.remindersDidChange() }
        })

        syncNow(refreshingCalendars: true)
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(syncIntervalMinutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.agenda.refresh() // also rolls the agenda over to a new day
                self?.syncNow(refreshingCalendars: true)
            }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A checkbox ticked in Reminders (or the widget) is sent to Google within seconds, not at the next timer tick.
    private func remindersDidChange() {
        engine.remindersChanged = true
        storeChangeTask?.cancel()
        storeChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.agenda.refresh() // the change may be a calendar event
            guard self.canSync else { return }
            if self.syncTask != nil {
                self.resyncRequested = true
            } else if await self.engine.hasPendingAppleChanges() {
                self.syncNow()
            }
        }
    }

    // MARK: Widget ticks

    /// Completes the tasks ticked in the widget by ticking their reminders; the store-change observer
    /// then syncs the completion to Google within seconds. Tasks without a reminder go to Google directly.
    private func processWidgetTicks() {
        var items = PendingCompletions.load()
        guard items.contains(where: { !$0.processed }) else { return }
        var direct: [(taskID: String, listID: String)] = []
        for index in items.indices where !items[index].processed {
            let taskID = items[index].taskID
            if !engine.tickReminder(forTask: taskID), let listID = engine.state.tasks[taskID]?.listID {
                direct.append((taskID, listID))
            }
            items[index].processed = true
        }
        PendingCompletions.save(items)
        log.info("Widget ticks: \(items.count) queued, \(direct.count) sent straight to Google")
        guard !direct.isEmpty, auth.isSignedIn else { return }
        Task {
            for task in direct {
                do { _ = try await api.setCompleted(true, taskID: task.taskID, listID: task.listID) }
                catch { log.error("Completing task from widget failed: \(error.localizedDescription)") }
            }
            syncNow()
        }
    }

    // MARK: Sync

    var canSync: Bool { auth.isSignedIn && remindersAccess == .fullAccess }

    /// - Parameter refreshingCalendars: also ask macOS to pull new data for the Calendar and Reminders
    ///   accounts (Google, iCloud…). macOS only does it when it deems it necessary; new events then reach
    ///   the widget through the store-change observer. Not used for syncs started by store changes,
    ///   so a refresh can never trigger another one.
    func syncNow(refreshingCalendars: Bool = false) {
        if refreshingCalendars {
            reminders.store.refreshSourcesIfNecessary()
            agenda.refresh()
        }
        guard canSync else { return }
        guard syncTask == nil else { resyncRequested = true; return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            await self.performSync()
            self.syncTask = nil
            if self.resyncRequested {
                self.resyncRequested = false
                self.syncNow()
            }
        }
    }

    /// For the "Sincronizza TasksBridge" command: same as "Sincronizza ora", but waits until it is done
    /// and describes the result.
    struct SyncOutcome {
        let succeeded: Bool
        /// For the on-screen pill.
        let short: String
        /// For Shortcuts / Siri, which show the command's reply.
        let full: String
    }

    func syncAndDescribe() async -> SyncOutcome {
        syncNow(refreshingCalendars: true)
        while let running = syncTask { await running.value } // also waits for a queued re-sync
        let counts = agenda.counts
        let events = "\(counts.events) \(counts.events == 1 ? "evento" : "eventi")"
        let agendaText = "\(events) nei prossimi giorni"
        guard auth.isSignedIn else {
            return SyncOutcome(succeeded: false, short: "Calendari aggiornati · Google Tasks non collegato",
                               full: "Calendari aggiornati: \(agendaText). Google Tasks non è collegato.")
        }
        guard remindersAccess == .fullAccess else {
            return SyncOutcome(succeeded: false, short: "Calendari aggiornati · manca l'accesso a Promemoria",
                               full: "Calendari aggiornati: \(agendaText). Manca l'accesso a Promemoria.")
        }
        if case .failed(let message) = status {
            return SyncOutcome(succeeded: false, short: "Sincronizzazione non riuscita",
                               full: "Sincronizzazione non riuscita: \(message)")
        }
        let open = lastSummary?.openTasks ?? 0
        return SyncOutcome(succeeded: true, short: "Sincronizzato · \(open) task, \(events)",
                           full: "Sincronizzato: \(open) task da fare, \(agendaText).")
    }

    func showSettings() {
        SettingsWindow.shared.show(model: self)
    }

    private func performSync() async {
        status = .syncing
        do {
            let summary = try await engine.run(excludedListIDs: excludedListIDs)
            googleLists = engine.state.googleLists
            await updateCalendarLinks()
            agenda.refresh() // tasks may have changed
            lastSummary = summary
            lastSync = Date()
            status = .idle
        } catch {
            log.error("Sync failed: \(error.localizedDescription)")
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: Settings actions

    func requestRemindersAccess() async {
        _ = await reminders.requestAccess()
        remindersAccess = reminders.authorizationStatus
        syncNow()
    }

    func refreshRemindersAccess() {
        remindersAccess = reminders.authorizationStatus
        calendarAccess = agenda.authorizationStatus
    }

    func requestCalendarAccess() async {
        await agenda.requestAccess()
        calendarAccess = agenda.authorizationStatus
        agenda.refresh()
        eventMonitor.refresh()
    }

    func refreshCalendarAccounts() {
        calendarAccounts = agenda.otherCalendarAccounts()
    }

    func setWorkAccount(sourceID: String, email: String) {
        agenda.setWorkAccount(sourceID: sourceID, email: email)
        workSourceID = agenda.workSourceID ?? ""
        workEmail = agenda.workAccount ?? ""
        eventMonitor.refresh()
    }

    func openCalendarPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func openRemindersPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    var remindersAccountName: String { reminders.preferredSource?.title ?? "—" }

    func isListEnabled(_ id: String) -> Bool { !excludedListIDs.contains(id) }

    func setList(_ id: String, enabled: Bool) {
        if enabled { excludedListIDs.remove(id) } else { excludedListIDs.insert(id) }
        syncNow()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func signedIn() {
        lastCalendarListFetch = nil // new grant: maybe the calendar list is readable now
        syncNow()
    }

    /// Reads Google's calendar list (at most every 6 hours) to link Apple calendars to Google ids.
    private func updateCalendarLinks() async {
        guard auth.hasCalendarListAccess, calendarAccess == .fullAccess else { return }
        if let last = lastCalendarListFetch, Date().timeIntervalSince(last) < 6 * 3600 { return }
        do {
            let list = try await api.calendarList()
            lastCalendarListFetch = Date()
            agenda.linkGoogleCalendars(list)
        } catch {
            log.error("Reading Google calendar list failed: \(error.localizedDescription)")
        }
        linkedCalendars = agenda.googleCalendarIDs.count
    }

    // MARK: Menu text

    var menuBarSymbol: String {
        switch status {
        case .failed: "exclamationmark.triangle"
        case .syncing: "arrow.triangle.2.circlepath"
        case .idle: canSync ? "checklist" : "checklist.unchecked"
        }
    }

    var statusLine: String {
        if !auth.isSignedIn { return "Non connesso a Google" }
        if remindersAccess != .fullAccess { return "Manca l'accesso a Promemoria" }
        switch status {
        case .syncing: return "Sincronizzazione in corso…"
        case .failed(let message): return "Errore: \(message)"
        case .idle:
            guard let lastSync else { return "In attesa della prima sincronizzazione" }
            return "Ultima sincronizzazione: \(lastSync.formatted(date: .omitted, time: .shortened))"
        }
    }

    var detailLine: String? {
        if !canSync { return "Apri le impostazioni per configurare" }
        guard let summary = lastSummary else { return nil }
        let lists = summary.lists == 1 ? "1 lista" : "\(summary.lists) liste"
        let tasks = summary.openTasks == 1 ? "1 task da fare" : "\(summary.openTasks) task da fare"
        return "\(tasks) in \(lists)"
    }
}
