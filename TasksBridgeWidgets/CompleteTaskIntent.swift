import AppIntents
import WidgetKit

/// Runs when the blue circle of a task is clicked in the widget.
struct CompleteTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Completa task"
    static var isDiscoverable = false

    @Parameter(title: "Task")
    var taskID: String

    init() {}

    init(taskID: String) {
        self.taskID = taskID
    }

    func perform() async throws -> some IntentResult {
        PendingCompletions.add(taskID)
        PendingCompletions.notifyApp()
        return .result() // WidgetKit reloads the widget, which then shows the tick
    }
}
