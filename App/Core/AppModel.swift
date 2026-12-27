import SwiftUI
import UIKit
import UndertoneCore

/// App-wide state: the library on disk, settings, ideas and the writing log.
@Observable @MainActor
final class AppModel {
    static let shared = AppModel()

    let library: Library
    let ai = AIService()
    private(set) var projects: [Project] = []
    private(set) var damaged: [String] = []
    var settings: AppSettings { didSet { if settings != oldValue { settingsChanged() } } }
    var ideas: [Idea] { didSet { if ideas != oldValue { store(ideas, "ideas") } } }
    var log: WritingLog { didSet { if log != oldValue { store(log, "log") } } }
    var templates: [StoryTemplate] { didSet { if templates != oldValue { store(templates, "templates") } } }

    var path: [UUID] = []
    var session: ProjectSession?
    var message: String?
    var showCapture = false
    var showNewStory = false
    @ObservationIgnored private var settingsSave: Task<Void, Never>?

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Undertone")
        var problem: String?
        let store: Library
        do { store = try Library(root: base) } catch {
            // Only possible when the disk is full on the very first launch.
            store = try! Library(root: FileManager.default.temporaryDirectory.appendingPathComponent("Undertone"))
            problem = "There isn’t enough free space to save your writing. Free some up and reopen Undertone."
        }
        library = store
        settings = store.load(AppSettings.self, name: "settings", defaults: AppSettings())
        ideas = store.load([Idea].self, name: "ideas", defaults: [])
        log = store.load(WritingLog.self, name: "log", defaults: WritingLog())
        templates = store.load([StoryTemplate].self, name: "templates", defaults: [])
        message = problem
        Haptic.enabled = settings.haptics
        ai.preferLocal = settings.preferLocalModel
        refresh()
        library.emptyOldTrash()
    }

    func refresh() {
        let l = library.list()
        projects = l.projects
        damaged = l.damaged
    }

    private func settingsChanged() {
        Haptic.enabled = settings.haptics
        ai.preferLocal = settings.preferLocalModel
        // Sliders change settings many times a second.
        settingsSave?.cancel()
        settingsSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.store(self.settings, "settings")
        }
    }

    private func store<T: Codable>(_ value: T, _ name: String) {
        do { try library.save(value, name: name) } catch { message = error.localizedDescription }
    }

    // MARK: Projects

    func create(title: String, kind: ProjectKind, template: StoryTemplate? = nil, firstText: String = "") {
        var p = Project(title: title, kind: template?.kind ?? kind)
        if let t = template, !t.sections.isEmpty {
            p.sections = t.sections.map { Chapter(title: $0.title, summary: $0.prompt) }
        }
        add(p, texts: [p.sections[0].id: firstText])
    }

    func add(_ project: Project, texts: [UUID: String]) {
        do {
            let p = try library.create(project, texts: texts)
            refresh()
            open(p.id)
        } catch { message = error.localizedDescription }
    }

    func open(_ id: UUID) {
        if session?.project.id != id {
            session?.close()
            do {
                let s = ProjectSession(try library.open(id), app: self)
                session = s
                if !s.recoveryNotes.isEmpty { message = s.recoveryNotes.joined(separator: "\n") }
            } catch { message = error.localizedDescription; return }
        }
        path = [id]
    }

    func closeSession() {
        session?.close()
        session = nil
        refresh()
    }

    func trash(_ id: UUID) {
        if session?.project.id == id { session?.close(); session = nil; path = [] }
        do { try library.trash(id) } catch { message = error.localizedDescription }
        refresh()
    }

    func duplicate(_ p: Project) {
        do { _ = try library.duplicate(p.id, title: "\(p.title) copy") } catch { message = error.localizedDescription }
        refresh()
    }

    // MARK: Files

    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let result = try Importer.read(url)
            switch result {
            case .backup(let data):
                let restored = try BackupArchive.restore(data, into: library)
                refresh()
                message = restored.count == 1 ? "“\(restored[0].title)” has been restored." : "\(restored.count) projects have been restored."
            case .story(let title, let chapters):
                var p = Project(title: title, kind: chapters.count > 1 ? .book : .single)
                p.sections = chapters.map { Chapter(title: $0.title) }
                add(p, texts: Dictionary(uniqueKeysWithValues: zip(p.sections.map(\.id), chapters.map(\.text))))
            }
        } catch { message = error.localizedDescription }
    }

    func setBackupFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            settings.backupBookmark = try url.bookmarkData()
            settings.backupFolderName = url.lastPathComponent
            backUpNow()
        } catch { message = "Undertone couldn’t keep access to that folder. Try another one." }
    }

    /// Writes a full backup to the chosen folder.
    func backUpNow() {
        session?.flush(wait: true)
        do {
            let name = "Undertone \(WritingLog.key(Date())).undertone"
            let data = try BackupArchive.export(library.list().projects.map(\.id), from: library)
            guard try copyToBackupFolder(data, name: name) else { message = "Choose a backup folder first."; return }
            message = "Backed up to “\(settings.backupFolderName ?? "your folder")”."
        } catch { message = "The backup didn’t work. \(error.localizedDescription)" }
    }

    private func copyToBackupFolder(_ data: Data, name: String) throws -> Bool {
        guard let mark = settings.backupBookmark else { return false }
        var stale = false
        let folder = try URL(resolvingBookmarkData: mark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if stale { settings.backupBookmark = try folder.bookmarkData() }
        try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        return true
    }

    /// Once a day, when the app goes to the background.
    func dailyBackup() {
        guard let url = try? library.dailyBackup(), let data = try? Data(contentsOf: url) else { return }
        // A copy in Documents shows up in the Files app under On My iPhone.
        let visible = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups")
        try? FileManager.default.createDirectory(at: visible, withIntermediateDirectories: true)
        try? data.write(to: visible.appendingPathComponent(url.lastPathComponent), options: .atomic)
        let old = ((try? FileManager.default.contentsOfDirectory(at: visible, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Undertone ") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for u in old.dropFirst(7) { try? FileManager.default.removeItem(at: u) }
        do { _ = try copyToBackupFolder(data, name: url.lastPathComponent) } catch {
            message = "Today’s backup couldn’t be copied to “\(settings.backupFolderName ?? "your folder")”. It is still saved on this iPhone."
        }
    }

    func enterBackground() {
        let task = UIApplication.shared.beginBackgroundTask(withName: "Save writing")
        session?.flush(wait: true)
        store(settings, "settings")
        ai.pauseForBackground()
        dailyBackup()
        UIApplication.shared.endBackgroundTask(task)
    }

    /// Everything the person has written, for measuring their style.
    func measureStyle() {
        session?.flush(wait: true)
        var texts: [String] = [], count = 0
        for p in projects where count < 60_000 {
            for s in p.sections {
                if let t = try? library.text(project: p.id, section: s.id), s.wordCount > 80 { texts.append(t); count += s.wordCount }
            }
        }
        let measured = StyleProfile.measure(texts, notes: settings.style.notes)
        if measured.sampleWords == 0 { message = "Write at least a few hundred words first." } else { settings.style = measured; Haptic.success() }
    }

    func eraseEverything() {
        session?.discard()
        session = nil
        path = []
        for p in library.list().projects { try? library.trash(p.id) }
        for t in library.trashed() { try? library.deleteForever(t.id) }
        for b in library.backups() { try? FileManager.default.removeItem(at: b) }
        let visible = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups")
        try? FileManager.default.removeItem(at: visible)
        ideas = []; templates = []; log = WritingLog()
        var fresh = AppSettings()
        fresh.onboarded = true
        settings = fresh
        refresh()
    }
}
