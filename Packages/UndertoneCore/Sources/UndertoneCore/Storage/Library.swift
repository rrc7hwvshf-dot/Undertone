import Foundation

public struct LoadedProject: Sendable {
    public var project: Project
    public var texts: [UUID: String]
    /// Anything the store had to repair, in words a person can read.
    public var recoveryNotes: [String]
}

public struct TrashedProject: Identifiable, Sendable {
    public var id: UUID { project.id }
    public let project: Project
    public let deleted: Date
}

public struct RemovedSection: Codable, Identifiable, Sendable {
    public var id: UUID { section.id }
    public var section: Chapter
    public var text: String
    public var removed: Date
}

/// All projects on disk. Each project is a folder of small files, so saving one chapter
/// never rewrites, or risks, any other.
///
///     Projects/<id>/project.json        titles, order, notes, planning
///     Projects/<id>/sections/<id>.txt   the manuscript
///     Projects/<id>/narration/<id>.txt  the separate narration-ready text
///     Projects/<id>/versions/<id>/…     earlier drafts
///     Projects/<id>/removed/<id>.json   deleted chapters, restorable
public final class Library: @unchecked Sendable {
    public let root: URL
    private let fm = FileManager.default
    private let lock = NSRecursiveLock()

    public init(root: URL) throws {
        self.root = root
        for d in ["Projects", "Trash", "Backups"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    // MARK: Paths

    public func folder(_ id: UUID) -> URL { root.appendingPathComponent("Projects/\(id.uuidString)") }
    private func manifest(_ dir: URL) -> URL { dir.appendingPathComponent("project.json") }
    private func textURL(_ p: UUID, _ s: UUID) -> URL { folder(p).appendingPathComponent("sections/\(s.uuidString).txt") }
    private func narrationURL(_ p: UUID, _ s: UUID) -> URL { folder(p).appendingPathComponent("narration/\(s.uuidString).txt") }
    private func versionsDir(_ p: UUID, _ s: UUID) -> URL { folder(p).appendingPathComponent("versions/\(s.uuidString)") }
    private func removedDir(_ p: UUID) -> URL { folder(p).appendingPathComponent("removed") }

    private func readManifest(_ dir: URL) throws -> (value: Project, usedBackup: Bool) {
        try AtomicFile.read(manifest(dir)) {
            try LenientJSON.decode(Project.self, from: $0, defaults: Project(title: "Untitled", kind: .single))
        }
    }

    // MARK: Projects

    /// Manifests only. Projects that can't be read are listed by folder name instead of vanishing.
    public func list() -> (projects: [Project], damaged: [String]) {
        locked {
            var good: [Project] = [], bad: [String] = []
            let dirs = (try? fm.contentsOfDirectory(at: root.appendingPathComponent("Projects"), includingPropertiesForKeys: nil)) ?? []
            for d in dirs where UUID(uuidString: d.lastPathComponent) != nil {
                if let p = try? readManifest(d).value { good.append(p) } else { bad.append(d.lastPathComponent) }
            }
            return (good.sorted { $0.modified > $1.modified }, bad)
        }
    }

    @discardableResult
    public func create(_ project: Project, texts: [UUID: String] = [:]) throws -> Project {
        try locked {
            var p = project
            for i in p.sections.indices {
                let text = texts[p.sections[i].id] ?? ""
                p.sections[i].wordCount = TextScan.words(text).count
                try AtomicFile.write(Data(text.utf8), to: textURL(p.id, p.sections[i].id))
            }
            try saveManifest(p)
            return p
        }
    }

    public func saveManifest(_ project: Project) throws {
        try locked { try AtomicFile.write(LenientJSON.encode(project), to: manifest(folder(project.id))) }
    }

    public func saveText(_ text: String, project: UUID, section: UUID) throws {
        try locked { try AtomicFile.write(Data(text.utf8), to: textURL(project, section)) }
    }

    public func text(project: UUID, section: UUID) throws -> String {
        try locked { try AtomicFile.read(textURL(project, section), AtomicFile.parseText).value }
    }

    /// Opens a project and repairs what it can: backups, earlier drafts and chapters the manifest lost.
    public func open(_ id: UUID) throws -> LoadedProject {
        try locked {
            let dir = folder(id)
            AtomicFile.sweep(dir)
            AtomicFile.sweep(dir.appendingPathComponent("sections"))
            var notes: [String] = []
            var project: Project
            do {
                let r = try readManifest(dir)
                project = r.value
                if r.usedBackup { notes.append("The project outline was damaged, so the previous copy was used.") }
            } catch {
                // No outline at all: rebuild one from the chapter files, which hold the actual writing.
                let ids = sectionFiles(id)
                guard !ids.isEmpty else { throw error }
                project = Project(title: "Recovered story", kind: .book)
                project.id = id
                project.sections = []
                notes.append("The project outline was lost and has been rebuilt from your chapters.")
            }
            var texts: [UUID: String] = [:]
            for s in project.sections {
                if let r = try? AtomicFile.read(textURL(id, s.id), AtomicFile.parseText) {
                    texts[s.id] = r.value
                    if r.usedBackup { notes.append("“\(s.title)” was restored from its backup copy.") }
                } else if let v = versions(project: id, section: s.id).first {
                    texts[s.id] = v.text
                    notes.append("“\(s.title)” was restored from an earlier draft.")
                } else {
                    texts[s.id] = ""
                    if s.wordCount > 0 { notes.append("The text of “\(s.title)” could not be found.") }
                }
            }
            for orphan in sectionFiles(id) where project.section(orphan) == nil {
                guard let r = try? AtomicFile.read(textURL(id, orphan), AtomicFile.parseText), !r.value.trimmed.isEmpty else { continue }
                var s = Chapter(title: "Recovered chapter")
                s.id = orphan
                s.wordCount = TextScan.words(r.value).count
                project.sections.append(s)
                texts[orphan] = r.value
                notes.append("A chapter that wasn't in the outline was found and added at the end.")
            }
            if project.sections.isEmpty {
                let s = Chapter(title: "Chapter 1")
                project.sections = [s]; texts[s.id] = ""
            }
            for i in project.sections.indices {
                let s = project.sections[i]
                project.sections[i].annotations = Annotations.reanchor(s.annotations, in: texts[s.id] ?? "")
            }
            return LoadedProject(project: project, texts: texts, recoveryNotes: notes)
        }
    }

    private func sectionFiles(_ id: UUID) -> [UUID] {
        let items = (try? fm.contentsOfDirectory(atPath: folder(id).appendingPathComponent("sections").path)) ?? []
        return items.filter { $0.hasSuffix(".txt") }.sorted().compactMap { UUID(uuidString: String($0.dropLast(4))) }
    }

    public func duplicate(_ id: UUID, title: String) throws -> Project {
        try locked {
            let loaded = try open(id)
            var p = loaded.project
            p.id = UUID(); p.title = title; p.created = Date(); p.modified = Date()
            var texts: [UUID: String] = [:], narrations: [UUID: String] = [:]
            for i in p.sections.indices {
                let oldID = p.sections[i].id
                p.sections[i].id = UUID()
                texts[p.sections[i].id] = loaded.texts[oldID]
                if let n = narration(project: id, section: oldID) { narrations[p.sections[i].id] = n }
            }
            p.lastSectionID = nil
            let created = try create(p, texts: texts)
            for (s, n) in narrations { try saveNarration(n, project: p.id, section: s) }
            return created
        }
    }

    // MARK: Chapters

    /// Moves a chapter to `removed`, where it can be restored.
    public func removeSection(_ section: Chapter, text: String, project: UUID) throws {
        try locked {
            let record = RemovedSection(section: section, text: text, removed: Date())
            try AtomicFile.write(LenientJSON.encode(record), to: removedDir(project).appendingPathComponent("\(section.id.uuidString).json"))
            for u in [textURL(project, section.id), AtomicFile.backupURL(textURL(project, section.id))] { try? fm.removeItem(at: u) }
        }
    }

    public func removedSections(project: UUID) -> [RemovedSection] {
        locked {
            let files = (try? fm.contentsOfDirectory(at: removedDir(project), includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }
                .compactMap { try? AtomicFile.read($0) { try LenientJSON.decode(RemovedSection.self, from: $0) }.value }
                .sorted { $0.removed > $1.removed }
        }
    }

    /// Writes the text back first and forgets the removal record last.
    public func restoreSection(_ id: UUID, project: UUID) throws -> RemovedSection {
        try locked {
            let url = removedDir(project).appendingPathComponent("\(id.uuidString).json")
            let record = try AtomicFile.read(url) { try LenientJSON.decode(RemovedSection.self, from: $0) }.value
            try saveText(record.text, project: project, section: id)
            try? fm.removeItem(at: url)
            try? fm.removeItem(at: AtomicFile.backupURL(url))
            return record
        }
    }

    // MARK: Narration

    public func narration(project: UUID, section: UUID) -> String? {
        locked { try? AtomicFile.read(narrationURL(project, section), AtomicFile.parseText).value }
    }

    public func saveNarration(_ text: String, project: UUID, section: UUID) throws {
        try locked { try AtomicFile.write(Data(text.utf8), to: narrationURL(project, section)) }
    }

    public func deleteNarration(project: UUID, section: UUID) {
        locked {
            let u = narrationURL(project, section)
            try? fm.removeItem(at: u); try? fm.removeItem(at: AtomicFile.backupURL(u))
        }
    }

    // MARK: Versions

    public func versions(project: UUID, section: UUID) -> [DraftVersion] {
        locked {
            let files = (try? fm.contentsOfDirectory(at: versionsDir(project, section), includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }
                .compactMap { u in (try? Data(contentsOf: u)).flatMap { try? LenientJSON.decode(DraftVersion.self, from: $0) } }
                .sorted { $0.date > $1.date }
        }
    }

    /// Saves a draft unless it's identical to the newest one. Returns whether anything was written.
    @discardableResult
    public func snapshot(_ text: String, project: UUID, section: UUID, reason: DraftVersion.Reason, label: String = "", date: Date = Date()) throws -> Bool {
        try locked {
            let existing = versions(project: project, section: section)
            if let latest = existing.first, latest.text == text, reason != .manual { return false }
            if text.trimmed.isEmpty { return false }
            let v = DraftVersion(reason: reason, label: label, text: text, date: date)
            try AtomicFile.write(LenientJSON.encode(v), to: versionsDir(project, section).appendingPathComponent("\(v.id.uuidString).json"))
            for old in Self.prunable([v] + existing) {
                try? fm.removeItem(at: versionsDir(project, section).appendingPathComponent("\(old.uuidString).json"))
            }
            return true
        }
    }

    public func deleteVersion(_ id: UUID, project: UUID, section: UUID) {
        locked { try? fm.removeItem(at: versionsDir(project, section).appendingPathComponent("\(id.uuidString).json")) }
    }

    /// Named drafts are kept for ever. Of the rest, the newest 40 stay, then one per day.
    static func prunable(_ versions: [DraftVersion]) -> [UUID] {
        let auto = versions.filter { $0.reason != .manual }.sorted { $0.date > $1.date }
        var days = Set<String>(), out: [UUID] = []
        for v in auto.dropFirst(40) {
            if !days.insert(WritingLog.key(v.date)).inserted { out.append(v.id) }
        }
        return out
    }

    // MARK: Trash

    public func trash(_ id: UUID) throws {
        try locked {
            let dest = root.appendingPathComponent("Trash/\(id.uuidString)")
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: folder(id), to: dest)
            try Data(ISO8601DateFormatter().string(from: Date()).utf8).write(to: dest.appendingPathComponent("deleted"))
        }
    }

    public func trashed() -> [TrashedProject] {
        locked {
            let dirs = (try? fm.contentsOfDirectory(at: root.appendingPathComponent("Trash"), includingPropertiesForKeys: nil)) ?? []
            return dirs.compactMap { d in
                guard let p = try? readManifest(d).value else { return nil }
                let stamp = (try? String(contentsOf: d.appendingPathComponent("deleted"), encoding: .utf8)) ?? ""
                return TrashedProject(project: p, deleted: ISO8601DateFormatter().date(from: stamp) ?? Date())
            }.sorted { $0.deleted > $1.deleted }
        }
    }

    public func restore(_ id: UUID) throws {
        try locked {
            let src = root.appendingPathComponent("Trash/\(id.uuidString)")
            try fm.moveItem(at: src, to: folder(id))
            try? fm.removeItem(at: folder(id).appendingPathComponent("deleted"))
        }
    }

    public func deleteForever(_ id: UUID) throws {
        try locked { try fm.removeItem(at: root.appendingPathComponent("Trash/\(id.uuidString)")) }
    }

    /// Empties projects that have been in the trash longer than `days`.
    public func emptyOldTrash(days: Double = 30, now: Date = Date()) {
        for t in trashed() where now.timeIntervalSince(t.deleted) > days * 86400 { try? deleteForever(t.id) }
    }

    // MARK: Small shared files

    public func load<T: Codable>(_ type: T.Type, name: String, defaults: T) -> T {
        locked { (try? AtomicFile.read(root.appendingPathComponent("\(name).json")) { try LenientJSON.decode(T.self, from: $0, defaults: defaults) }.value) ?? defaults }
    }

    public func save<T: Codable>(_ value: T, name: String) throws {
        try locked { try AtomicFile.write(LenientJSON.encode(value), to: root.appendingPathComponent("\(name).json")) }
    }

    // MARK: Automatic backups

    public var backupsFolder: URL { root.appendingPathComponent("Backups") }

    public func backups() -> [URL] {
        ((try? fm.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "undertone" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// One backup of everything per day, seven kept.
    @discardableResult
    public func dailyBackup(now: Date = Date()) throws -> URL? {
        try locked {
            let url = backupsFolder.appendingPathComponent("Undertone \(WritingLog.key(now)).undertone")
            if fm.fileExists(atPath: url.path) { return nil }
            let projects = list().projects
            guard !projects.isEmpty else { return nil }
            try AtomicFile.write(BackupArchive.export(projects.map(\.id), from: self), to: url)
            for old in backups().dropFirst(7) { try? fm.removeItem(at: old) }
            return url
        }
    }

    /// Bytes used, for the storage screen.
    public func size(of sub: String) -> Int {
        guard let e = fm.enumerator(at: root.appendingPathComponent(sub), includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e { total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }
}
