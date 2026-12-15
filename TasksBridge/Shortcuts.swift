import AppIntents
import Foundation

// Commands macOS offers in Spotlight, the Shortcuts app and Siri. They run inside the TasksBridge
// that is already running, so nothing opens and the menu bar icon can stay hidden.

struct SyncNowIntent: AppIntent {
    static var title: LocalizedStringResource = "Sincronizza TasksBridge"
    static var description = IntentDescription("Aggiorna i calendari, il widget e i task di Google, come «Sincronizza ora».")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Spotlight doesn't show the reply, so TasksBridge confirms on screen itself.
        SyncToast.shared.show("Sincronizzazione…", style: .working)
        let outcome = await AppModel.shared.syncAndDescribe()
        SyncToast.shared.show(outcome.short, style: outcome.succeeded ? .done : .problem)
        return .result(dialog: IntentDialog(stringLiteral: outcome.full))
    }
}

// No "show the icon" command: opening TasksBridge from Spotlight or Finder already brings the icon back.

// No "open settings" command either: opening TasksBridge from Spotlight shows its window.

struct TasksBridgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SyncNowIntent(),
                    phrases: ["Sincronizza \(.applicationName)", "Aggiorna \(.applicationName)"],
                    shortTitle: "Sincronizza", systemImageName: "arrow.triangle.2.circlepath")
    }
}
