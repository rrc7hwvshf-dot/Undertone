import SwiftUI
import UndertoneCore

/// One open project. Owns the text in memory and gets it safely onto disk.
@Observable @MainActor
final class ProjectSession {
    private(set) var project: Project
    /// Text by chapter. The editor reads this when it opens or when `revision` changes.
    @ObservationIgnored private(set) var texts: [UUID: String]
    /// Goes up when text changes anywhere other than by typing.
    private(set) var revision = 0
    var current: UUID { didSet { if current != oldValue { currentChanged(from: oldValue) } } }
    let recoveryNotes: [String]
    private(set) var savedAt: Date?
    private(set) var saveProblem: String?

    // Writing session
    private(set) var sessionWords = 0
    var timerEnds: Date?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let io = DispatchQueue(label: "undertone.saving", qos: .userInitiated)
    @ObservationIgnored private var dirty: Set<UUID> = []
    @ObservationIgnored private var manifestDirty = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var lastSnapshot: [UUID: Date] = [:]
    @ObservationIgnored private var lastTyped: Date?
    @ObservationIgnored private var replaceUndo: [UUID: String] = [:]
    private var library: Library { app.library }

    init(_ loaded: LoadedProject, app: AppModel) {
        project = loaded.project
        texts = loaded.texts
        recoveryNotes = loaded.recoveryNotes
        self.app = app
        let last = loaded.project.lastSectionID.flatMap { loaded.project.section($0)?.id }
        current = last ?? loaded.project.sections[0].id
        if !loaded.recoveryNotes.isEmpty { manifestDirty = true; dirty = Set(loaded.texts.keys); schedule() }
        // The text as it was before today’s changes.
        snapshot(current, reason: .automatic)
    }

    var section: Chapter { project.section(current) ?? project.sections[0] }
    func text(_ id: UUID) -> String { texts[id] ?? "" }
    var allTexts: [(id: UUID, title: String, text: String)] { project.sections.map { ($0.id, $0.title, text($0.id)) } }
    var pace: Double { project.settings.speakingPace > 0 ? project.settings.speakingPace : app.settings.pace }
    var dictionary: [String] { app.settings.dictionary + project.settings.dictionary + project.bible.filter { $0.kind == .character || $0.kind == .place }.flatMap { [$0.name] + $0.aliases } }

    // MARK: Editing

    /// Called by the editor for every change, with where it happened.
    func typed(_ text: String, in id: UUID, edits: [(range: TextRange, newLength: Int)]) {
        guard let i = project.index(of: id) else { return }
        if !project.sections[i].annotations.isEmpty {
            var a = project.sections[i].annotations
            for e in edits { a = Annotations.shift(a, edited: e.range, newLength: e.newLength) }
            if a != project.sections[i].annotations { project.sections[i].annotations = a; manifestDirty = true }
        }
        texts[id] = text
        dirty.insert(id)
        let now = Date()
        // Time counts as writing only while the gaps between keystrokes are short.
        if let last = lastTyped, now.timeIntervalSince(last) < 60 { app.log.add(words: 0, seconds: now.timeIntervalSince(last)) }
        lastTyped = now
        schedule()
    }

    /// Replaces a chapter's text from outside the editor, keeping the old text as a draft first.
    func setText(_ text: String, in id: UUID, reason: DraftVersion.Reason, label: String) {
        snapshot(id, reason: reason, label: label)
        texts[id] = text
        if let i = project.index(of: id) { project.sections[i].annotations = Annotations.reanchor(project.sections[i].annotations, in: text) }
        dirty.insert(id)
        manifestDirty = true
        revision += 1
        schedule()
    }

    func update(_ change: (inout Project) -> Void) {
        var p = project
        change(&p)
        guard p != project else { return }
        project = p
        manifestDirty = true
        schedule()
    }

    func updateSection(_ id: UUID, _ change: (inout Chapter) -> Void) {
        update { p in if let i = p.index(of: id) { change(&p.sections[i]) } }
    }

    private func currentChanged(from old: UUID) {
        if project.section(old) != nil { snapshot(old, reason: .automatic) }
        snapshot(current, reason: .automatic)
        project.lastSectionID = current
        manifestDirty = true
        schedule()
    }

    // MARK: Saving

    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// Saves whatever changed. With `wait`, returns only once it's on disk.
    func flush(wait: Bool = false) {
        pending?.cancel()
        if !dirty.isEmpty || manifestDirty {
            let changed = dirty.compactMap { id in texts[id].map { (id, $0) } }
            dirty = []
            manifestDirty = false
            project.modified = Date()
            let snapshot = project, library = library
            let work: @Sendable () -> Result<[UUID: Int], Error> = {
                Result {
                    var counts: [UUID: Int] = [:]
                    for (id, t) in changed {
                        try library.saveText(t, project: snapshot.id, section: id)
                        counts[id] = TextScan.words(t).count
                    }
                    var p = snapshot
                    for i in p.sections.indices { if let n = counts[p.sections[i].id] { p.sections[i].wordCount = n } }
                    try library.saveManifest(p)
                    return counts
                }
            }
            if wait {
                finished(io.sync(execute: work), attempted: changed.map(\.0))
            } else {
                io.async { [weak self] in
                    let r = work()
                    Task { @MainActor in self?.finished(r, attempted: changed.map(\.0)) }
                }
            }
        } else if wait { io.sync {} }
        // A quiet safety net while writing: one draft every ten minutes.
        if Date().timeIntervalSince(lastSnapshot[current] ?? .distantPast) > 600 { snapshot(current, reason: .automatic) }
    }

    private func finished(_ result: Result<[UUID: Int], Error>, attempted: [UUID]) {
        switch result {
        case .success(let counts):
            var delta = 0
            for (id, n) in counts {
                guard let i = project.index(of: id) else { continue }
                delta += n - project.sections[i].wordCount
                if project.sections[i].wordCount != n { project.sections[i].wordCount = n }
            }
            // Pasting a whole manuscript isn't a day's writing.
            if delta > 0, delta < 400, lastTyped != nil { sessionWords += delta; app.log.add(words: delta, seconds: 0) }
            savedAt = Date()
            saveProblem = nil
        case .failure(let e):
            dirty.formUnion(attempted)
            manifestDirty = true
            saveProblem = e.localizedDescription
            app.message = e.localizedDescription
        }
    }

    func close() {
        snapshot(current, reason: .automatic)
        flush(wait: true)
    }

    /// Forgets unsaved work on purpose. Only used when erasing everything.
    func discard() { pending?.cancel(); dirty = []; manifestDirty = false; io.sync {} }

    @discardableResult
    func snapshot(_ id: UUID, reason: DraftVersion.Reason, label: String = "") -> Bool {
        lastSnapshot[id] = Date()
        let t = text(id), p = project.id, library = library
        if reason == .automatic { io.async { _ = try? library.snapshot(t, project: p, section: id, reason: reason, label: label) }; return true }
        // Anything about to be changed is written before the change goes ahead.
        return io.sync { (try? library.snapshot(t, project: p, section: id, reason: reason, label: label)) ?? false }
    }

    func versions(_ id: UUID) -> [DraftVersion] { io.sync { library.versions(project: project.id, section: id) } }
    func deleteVersion(_ v: DraftVersion, in id: UUID) { library.deleteVersion(v.id, project: project.id, section: id) }

    // MARK: Chapters

    func addSection(title: String? = nil, text: String = "", after: UUID? = nil, open: Bool = true) {
        let s = Chapter(title: title ?? "Chapter \(project.sections.count + 1)")
        texts[s.id] = text
        dirty.insert(s.id)
        update { p in
            p.kind = .book
            let at = after.flatMap { p.index(of: $0) }.map { $0 + 1 } ?? p.sections.count
            p.sections.insert(s, at: at)
        }
        if open { current = s.id }
    }

    func duplicate(_ id: UUID) {
        guard let s = project.section(id) else { return }
        addSection(title: "\(s.title) copy", text: text(id), after: id, open: false)
    }

    func mergeWithNext(_ id: UUID) {
        guard let i = project.index(of: id), i + 1 < project.sections.count else { return }
        let next = project.sections[i + 1]
        snapshot(id, reason: .beforeMerge, label: "Before merging with “\(next.title)”")
        let a = text(id), b = text(next.id)
        let gap = a.trimmed.isEmpty || b.trimmed.isEmpty ? "" : "\n\n"
        let shift = a.utf16Count + gap.utf16Count
        do { try library.removeSection(next, text: b, project: project.id) } catch { app.message = error.localizedDescription; return }
        texts[id] = a + gap + b
        texts[next.id] = nil
        dirty.insert(id)
        update { p in
            p.sections[i].annotations += next.annotations.map { var n = $0; n.location += shift; return n }
            p.sections.remove(at: i + 1)
        }
        if current == next.id { current = id }
        revision += 1
    }

    func split(_ id: UUID, at offset: Int) {
        guard let s = project.section(id) else { return }
        let full = text(id)
        let first = full.slice(0..<offset), second = full.slice(offset..<full.utf16Count)
        guard !second.trimmed.isEmpty, !first.trimmed.isEmpty else { app.message = "Put the cursor where the new chapter should start."; return }
        snapshot(id, reason: .beforeMerge, label: "Before splitting")
        let lead = second.utf16Count - String(second.drop { $0.isWhitespace }).utf16Count
        var new = Chapter(title: "\(s.title), continued")
        new.annotations = s.annotations.filter { $0.location >= offset }.map { var n = $0; n.location = max(0, n.location - offset - lead); return n }
        texts[id] = first.trimmed
        texts[new.id] = second.trimmed
        dirty.formUnion([id, new.id])
        update { p in
            guard let i = p.index(of: id) else { return }
            p.kind = .book
            p.sections[i].annotations.removeAll { $0.location >= offset }
            p.sections.insert(new, at: i + 1)
        }
        revision += 1
        current = new.id
    }

    func remove(_ id: UUID) {
        guard project.sections.count > 1, let s = project.section(id), let i = project.index(of: id) else { return }
        do { try library.removeSection(s, text: text(id), project: project.id) } catch { app.message = error.localizedDescription; return }
        if current == id { current = project.sections[i == 0 ? 1 : i - 1].id }
        dirty.remove(id)
        texts[id] = nil
        update { $0.sections.removeAll { $0.id == id } }
        flush()
    }

    func move(from: IndexSet, to: Int) { update { $0.sections.move(fromOffsets: from, toOffset: to) } }

    var removed: [RemovedSection] { library.removedSections(project: project.id) }

    func restoreRemoved(_ r: RemovedSection) {
        do {
            let back = try library.restoreSection(r.id, project: project.id)
            texts[back.id] = back.text
            update { $0.sections.append(back.section) }
            flush()
        } catch { app.message = error.localizedDescription }
    }

    // MARK: Search

    /// Replaces the chosen matches everywhere and remembers how to undo it.
    func replace(_ hits: [SearchHit], with new: String) -> Int {
        replaceUndo = [:]
        var n = 0
        for (id, group) in Dictionary(grouping: hits, by: \.sectionID) {
            let old = text(id)
            replaceUndo[id] = old
            let r = Search.replace(group.map(\.range), with: new, in: old)
            setText(r.text, in: id, reason: .beforeReplace, label: "Before replacing “\(group[0].match)”")
            n += r.count
        }
        return n
    }

    func undoReplace() {
        for (id, t) in replaceUndo { setText(t, in: id, reason: .beforeRestore, label: "Before undoing a replacement") }
        replaceUndo = [:]
    }

    // MARK: Narration

    func narration(_ id: UUID) -> String? { library.narration(project: project.id, section: id) }

    /// True when the manuscript changed after the narration copy was made.
    func narrationIsStale(_ id: UUID) -> Bool {
        guard let s = project.section(id), s.hasNarration else { return false }
        return s.narrationSourceHash != StableHash.of(text(id))
    }

    func saveNarration(_ t: String, _ id: UUID, fromCurrentText: Bool) {
        do { try library.saveNarration(t, project: project.id, section: id) } catch { app.message = error.localizedDescription; return }
        let hash = StableHash.of(text(id))
        updateSection(id) { $0.hasNarration = true; if fromCurrentText { $0.narrationSourceHash = hash } }
    }

    func deleteNarration(_ id: UUID) {
        library.deleteNarration(project: project.id, section: id)
        updateSection(id) { $0.hasNarration = false; $0.narrationSourceHash = nil }
    }

    /// What the teleprompter should read.
    func script(whole: Bool, narration: Bool, pace: Double, showMarkers: Bool) -> ReadingScript {
        let chosen = whole ? project.sections : [section]
        let parts = chosen.map { s -> ReadingScript.Part in
            let t = (narration && s.hasNarration ? self.narration(s.id) : nil) ?? text(s.id)
            return .init(sectionID: s.id, title: whole && project.sections.count > 1 ? s.title : nil, text: NarrationCheck.splitParagraphs(t, options: app.settings.narration))
        }
        return ReadingScript(parts: parts, pace: pace, markers: app.settings.markers, showMarkers: showMarkers)
    }

    // MARK: AI context

    func context(before: String = "", after: String = "") -> AIContext {
        var c = AIContext()
        c.before = before; c.after = after
        c.dictionary = app.settings.dictionary + project.settings.dictionary
        var style = app.settings.style.promptLine
        if !project.settings.voiceNotes.trimmed.isEmpty { style += (style.isEmpty ? "" : "; ") + project.settings.voiceNotes.trimmed }
        c.style = style
        if project.settings.usePlanningContext { c.synopsis = project.synopsis; c.bible = project.bible }
        return c
    }
}
