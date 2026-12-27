import AppIntents
import UndertoneCore

/// "Capture an idea in Undertone": works from Siri, Shortcuts and the Action button, without opening the app.
struct CaptureIdeaIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture an Idea"
    static let description = IntentDescription("Saves a thought to your Undertone ideas.")

    @Parameter(title: "Idea", requestValueDialog: "What’s the idea?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmed
        guard !t.isEmpty else { return .result(dialog: "There was nothing to save.") }
        AppModel.shared.ideas.insert(Idea(t), at: 0)
        return .result(dialog: "Saved.")
    }
}

struct NewStoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a New Story"
    static let openAppWhenRun = true
    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.showNewStory = true
        return .result()
    }
}

struct ContinueStoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Writing"
    static let openAppWhenRun = true
    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppModel.shared
        if let p = app.projects.first(where: { !$0.finished }) { app.open(p.id) }
        return .result()
    }
}

struct UndertoneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CaptureIdeaIntent(), phrases: ["Capture an idea in \(.applicationName)", "Save an idea in \(.applicationName)"], shortTitle: "Capture idea", systemImageName: "tray.and.arrow.down")
        AppShortcut(intent: ContinueStoryIntent(), phrases: ["Continue writing in \(.applicationName)"], shortTitle: "Continue writing", systemImageName: "pencil.line")
        AppShortcut(intent: NewStoryIntent(), phrases: ["Start a new story in \(.applicationName)"], shortTitle: "New story", systemImageName: "plus")
    }
}
