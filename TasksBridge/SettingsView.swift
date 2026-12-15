import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: GoogleAuth
    @ObservedObject var mcpAuth: GoogleAuth

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var signingIn = false
    @State private var signInError: String?
    @State private var mcpClientID = ""
    @State private var mcpClientSecret = ""
    @State private var mcpSigningIn = false
    @State private var mcpSignInError: String?
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @State private var workSource = ""
    @AppStorage(EventMonitor.Keys.enabled) private var menuEventEnabled = true
    @AppStorage(EventMonitor.Keys.early) private var menuEventEarly = true
    @AppStorage(EventMonitor.Keys.lead) private var menuEventLead = 5
    @AppStorage(EventMonitor.Keys.showsEnd) private var menuEventShowsEnd = false
    @AppStorage(EventMonitor.Keys.barText) private var menuEventBarText = 0
    @AppStorage(EventMonitor.Keys.liveActivity) private var menuEventLive = true
    @State private var workEmail = ""

    private let intervals = [5, 10, 15, 30, 60]

    /// Two columns, so everything fits without scrolling: what TasksBridge does on the left (status,
    /// sync, the menu bar event), accounts and access on the right (Google, its lists, the work
    /// account, Reminders, Calendar).
    static let columnWidth: CGFloat = 440

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Form {
                statusSection
                syncSection
                menuEventSection
            }
            .formStyle(.grouped)
            .frame(width: Self.columnWidth)
            Form {
                googleSection
                mcpSection
                listsSection
                workSection
                remindersSection
                calendarSection
            }
            .formStyle(.grouped)
            .frame(width: Self.columnWidth)
        }
        .frame(minHeight: 400)
        .onAppear {
            clientID = auth.clientConfig?.clientID ?? ""
            clientSecret = auth.clientConfig?.clientSecret ?? ""
            mcpClientID = mcpAuth.clientConfig?.clientID ?? ""
            mcpClientSecret = mcpAuth.clientConfig?.clientSecret ?? ""
            model.refreshRemindersAccess()
            model.refreshCalendarAccounts()
            workSource = model.workSourceID
            workEmail = model.workEmail
        }
    }

    @ViewBuilder private var statusSection: some View {
        Section("Stato") {
            LabeledContent("Ultima sincronizzazione") {
                if model.status == .syncing {
                    ProgressView().controlSize(.small)
                } else {
                    Text(model.lastSync?.formatted(date: .omitted, time: .shortened) ?? "—")
                }
            }
            if case .failed(let message) = model.status {
                Text(message).font(.callout).foregroundStyle(.red)
            } else if let detail = model.detailLine {
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Button("Sincronizza ora") { model.syncNow(refreshingCalendars: true) }
                .disabled(model.status == .syncing)
        }
    }

    @ViewBuilder private var googleSection: some View {
        Section {
            if auth.isSignedIn {
                LabeledContent("Stato") {
                    Label("Connesso", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button("Disconnetti", role: .destructive) { auth.signOut() }
            } else {
                TextField("Client ID", text: $clientID)
                SecureField("Client secret", text: $clientSecret)
                HStack {
                    Button(signingIn ? "Completa l'accesso nel browser…" : "Accedi con Google", action: signIn)
                        .disabled(clientID.isEmpty || clientSecret.isEmpty || signingIn)
                    if signingIn { ProgressView().controlSize(.small) }
                }
                if let signInError {
                    Text(signInError).font(.callout).foregroundStyle(.red)
                }
            }
        } header: {
            Text("Account Google")
        } footer: {
            if !auth.isSignedIn {
                Text("Client ID e secret vengono dal tuo progetto Google Cloud (client OAuth di tipo «App desktop») e restano nel Portachiavi.")
            }
        }
    }

    /// Optional second sign-in: the REST API drops task times, Google's MCP server
    /// exposes them. Read-only, separate client, everything else stays on REST.
    @ViewBuilder private var mcpSection: some View {
        Section {
            if mcpAuth.isSignedIn {
                LabeledContent("Stato") {
                    Label("Connesso", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button("Disconnetti", role: .destructive) { mcpAuth.signOut() }
            } else {
                TextField("Client ID (MCP)", text: $mcpClientID)
                SecureField("Client secret (MCP)", text: $mcpClientSecret)
                HStack {
                    Button(mcpSigningIn ? "Completa l'accesso nel browser…" : "Accedi per gli orari", action: signInMCP)
                        .disabled(mcpClientID.isEmpty || mcpClientSecret.isEmpty || mcpSigningIn)
                    if mcpSigningIn { ProgressView().controlSize(.small) }
                }
                if let mcpSignInError {
                    Text(mcpSignInError).font(.callout).foregroundStyle(.red)
                }
            }
        } header: {
            Text("Orari dei task (facoltativo)")
        } footer: {
            Text("L'API di Google Tasks dà solo la data: senza questa connessione i promemoria restano giornalieri. Per gli orari serve un secondo client OAuth «App desktop» con l'opzione «Use this client for an AI-powered agent» attiva, e il servizio tasksmcp.googleapis.com abilitato nel progetto Google Cloud. Accesso in sola lettura; credenziali nel Portachiavi, separate da quelle principali.")
        }
    }

    @ViewBuilder private var remindersSection: some View {
        Section("Promemoria") {
            switch model.remindersAccess {
            case .fullAccess:
                LabeledContent("Accesso", value: "Consentito")
                LabeledContent("Account delle liste", value: model.remindersAccountName)
            case .notDetermined:
                Button("Consenti l'accesso a Promemoria") {
                    Task { await model.requestRemindersAccess() }
                }
            default:
                Text("L'accesso a Promemoria è negato. Attivalo in Impostazioni di Sistema → Privacy e sicurezza → Promemoria.")
                Button("Apri Impostazioni di Sistema") { model.openRemindersPrivacySettings() }
            }
        }
    }

    @ViewBuilder private var calendarSection: some View {
        Section {
            switch model.calendarAccess {
            case .fullAccess:
                LabeledContent("Accesso", value: "Consentito")
                if auth.isSignedIn && !auth.hasCalendarListAccess {
                    Text("Per aprire il singolo evento (e non solo la sua giornata) TasksBridge deve poter leggere l'elenco dei tuoi calendari Google.")
                        .font(.callout)
                    Button(signingIn ? "Completa l'accesso nel browser…" : "Rifai l'accesso a Google", action: signIn)
                        .disabled(signingIn)
                    if let signInError {
                        Text(signInError).font(.callout).foregroundStyle(.red)
                    }
                } else if auth.hasCalendarListAccess {
                    LabeledContent("Calendari Google abbinati", value: "\(model.linkedCalendars)")
                }
            case .notDetermined:
                Button("Consenti l'accesso al Calendario") {
                    Task { await model.requestCalendarAccess() }
                }
            default:
                Text("L'accesso al Calendario è negato. Attivalo in Impostazioni di Sistema → Privacy e sicurezza → Calendari.")
                Button("Apri Impostazioni di Sistema") { model.openCalendarPrivacySettings() }
            }
        } header: {
            Text("Widget del calendario")
        } footer: {
            Text("I widget mostrano i prossimi eventi di Apple Calendar; un clic apre l'evento nell'app Google Calendar.")
        }
    }

    @ViewBuilder private var menuEventSection: some View {
        Section {
            Toggle("Mostra l'evento nella barra dei menu", isOn: $menuEventEnabled)
            // One row for both settings: 0 = not before the start.
            Picker("Compare in anticipo", selection: Binding(
                get: { menuEventEarly ? menuEventLead : 0 },
                set: { minutes in
                    menuEventEarly = minutes > 0
                    if minutes > 0 { menuEventLead = minutes }
                }
            )) {
                Text("No, all'inizio").tag(0)
                ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min prima").tag($0) }
            }
            .disabled(!menuEventEnabled)
            if #available(macOS 27.3, *) {
                Picker("Durante l'evento", selection: $menuEventLive) {
                    Text("Live Activity").tag(true)
                    Text("Icona classica").tag(false)
                }
                .disabled(!menuEventEnabled)
            }
            Picker("Testo accanto all'icona", selection: $menuEventBarText) {
                Text("Titolo e tempo").tag(EventMonitor.BarText.full.rawValue)
                Text("Titolo breve e tempo").tag(EventMonitor.BarText.short.rawValue)
                Text("Solo il tempo").tag(EventMonitor.BarText.timeOnly.rawValue)
            }
            .disabled(!menuEventEnabled)
            Picker("Tempo mostrato", selection: $menuEventShowsEnd) {
                Text("Tempo rimanente · 25 min").tag(false)
                Text("Ora di fine · fino alle 16:00").tag(true)
            }
            .disabled(!menuEventEnabled)
        } header: {
            Text("Evento nella barra dei menu")
        } footer: {
            Text("L'icona annuncia l'evento in arrivo; quando inizia lascia il posto alla Live Activity, fino alla fine. Sono esclusi gli eventi di tutto il giorno e quelli che hai rifiutato. Se la barra è piena, un testo più corto evita che macOS nasconda l'icona.")
        }
    }

    private var workChanged: Bool { workSource != model.workSourceID || workEmail.lowercased() != model.workEmail }
    private var workValid: Bool { workSource.isEmpty || workEmail.contains("@") }

    @ViewBuilder private var workSection: some View {
        if model.calendarAccess == .fullAccess {
            Section {
                Picker("Account in Calendario", selection: $workSource) {
                    Text("Nessuno").tag("")
                    ForEach(model.calendarAccounts) { account in
                        Text("\(account.title): \(account.calendars.joined(separator: ", "))").tag(account.id)
                    }
                }
                TextField("Email di lavoro", text: $workEmail, prompt: Text("nome@azienda.it"))
                    .disabled(workSource.isEmpty)
                    .onSubmit(saveWork)
                Button("Salva", action: saveWork)
                    .disabled(!workChanged || !workValid)
            } header: {
                Text("Account Google di lavoro")
            } footer: {
                Text("Gli eventi di questo account si aprono in Google Calendar con l'account di lavoro, che deve essere collegato anche lì. Il calendario principale apre l'evento, gli altri la sua giornata.")
            }
        }
    }

    private func saveWork() {
        guard workValid else { return }
        model.setWorkAccount(sourceID: workSource, email: workSource.isEmpty ? "" : workEmail)
        workEmail = model.workEmail
    }

    @ViewBuilder private var listsSection: some View {
        Section {
            if model.googleLists.isEmpty {
                Text("Le liste compaiono dopo la prima sincronizzazione.").foregroundStyle(.secondary)
            } else {
                ForEach(model.googleLists) { list in
                    Toggle(list.title, isOn: Binding(
                        get: { model.isListEnabled(list.id) },
                        set: { model.setList(list.id, enabled: $0) }
                    ))
                }
            }
        } header: {
            Text("Liste da sincronizzare")
        } footer: {
            Text("Ogni lista Google diventa una lista in Promemoria. Se ne disattivi una, viene tolta da Promemoria (su Google non cambia nulla).")
        }
    }

    @ViewBuilder private var syncSection: some View {
        Section {
            Picker("Ogni", selection: $model.syncIntervalMinutes) {
                ForEach(intervals, id: \.self) { Text("\($0) minuti").tag($0) }
            }
            Toggle("Apri al login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            if let error = model.launchAtLoginError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            Toggle("Mostra l'icona nella barra dei menu", isOn: $showMenuBarIcon)
        } header: {
            Text("Sincronizzazione")
        } footer: {
            Text("Senza icona TasksBridge continua a sincronizzare. Per aprire questa finestra, apri TasksBridge da Spotlight o dal Finder.")
        }
    }

    private func signInMCP() {
        if !mcpAuth.isSignedIn {
            mcpAuth.saveClientConfig(OAuthClientConfig(clientID: mcpClientID, clientSecret: mcpClientSecret))
        }
        mcpSigningIn = true
        mcpSignInError = nil
        Task {
            defer { mcpSigningIn = false }
            do {
                try await mcpAuth.signIn()
                model.syncNow()
            } catch {
                mcpSignInError = error.localizedDescription
            }
        }
    }

    private func signIn() {
        if !auth.isSignedIn {
            auth.saveClientConfig(OAuthClientConfig(clientID: clientID, clientSecret: clientSecret))
        }
        signingIn = true
        signInError = nil
        Task {
            defer { signingIn = false }
            do {
                try await auth.signIn()
                model.signedIn()
            } catch {
                signInError = error.localizedDescription
            }
        }
    }
}
