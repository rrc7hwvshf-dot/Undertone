import SwiftUI
import UndertoneCore

/// The writing screen. Everything except the page is one tap away and otherwise out of sight.
struct EditorView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var controller = EditorController()
    @State private var sheet: Sheet?
    @State private var focus = false
    @State private var note: PendingNote?
    @State private var noteText = ""
    @State private var showNote = false
    @State private var reading = false
    @State private var stats = TextStats()
    @State private var toast: String?

    enum Sheet: String, Identifiable {
        case outline, assistant, plan, search, drafts, narration, export, look, story, goals
        var id: String { rawValue }
    }
    struct PendingNote { var range: TextRange; var quote: String }

    var body: some View {
        WritingTextView(
            sectionID: session.current, revision: session.revision,
            style: EditorStyle(settings: app.settings.editor, palette: palette),
            annotations: session.section.annotations, bottomSpace: focus ? 220 : 120, controller: controller,
            load: { session.text(session.current) },
            onChange: { text, id, edits in session.typed(text, in: id, edits: edits) }
        )
        .overlay(alignment: .topLeading) {
            if session.section.wordCount == 0, controller.text.isEmpty { prompt }
        }
        .background(palette.pageColor.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { if !focus { bar } }
        .overlay(alignment: .topTrailing) { if focus { leaveFocus } }
        .overlay(alignment: .bottom) { toastView }
        .navigationTitle(session.project.sections.count > 1 ? session.section.title : session.project.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(focus ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(focus)
        .persistentSystemOverlays(focus ? .hidden : .automatic)
        .toolbar { toolbar }
        .background { shortcuts }
        .sheet(item: $sheet) { s in panel(s).themed() }
        .fullScreenCover(isPresented: $reading) { PrompterView(session: session, startAt: controller.selection.lowerBound).themed() }
        .alert("Note", isPresented: $showNote) {
            TextField("What do you want to remember?", text: $noteText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveNote() }
        }
        .onAppear { controller.onMenu = { menu($0) } }
        .task(id: countKey) { await count() }
        .task(id: session.timerEnds) {
            guard let end = session.timerEnds, end > Date() else { return }
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            session.timerEnds = nil
            Haptic.success()
            app.message = "Session finished. You wrote \(Format.words(session.sessionWords))."
        }
        .animation(.easeInOut(duration: 0.25), value: focus)
    }

    // MARK: Pieces

    private var prompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.section.summary.isEmpty ? "Start writing" : session.section.summary)
                .font(.system(size: app.settings.editor.size, design: app.settings.editor.font.design))
                .foregroundStyle(palette.quietColor)
        }
        .padding(.top, 22)
        .padding(.horizontal, app.settings.editor.margin + 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            icon("arrow.uturn.backward", "Undo") { controller.undo() }.disabled(!controller.canUndo)
            icon("arrow.uturn.forward", "Redo") { controller.redo() }.disabled(!controller.canRedo)
            Spacer(minLength: 4)
            Button { sheet = .goals } label: {
                VStack(spacing: 1) {
                    Text(controller.hasSelection ? "\(TextScan.words(session.text(session.current).slice(controller.selection)).count) selected" : Format.words(stats.words))
                        .font(.footnote.weight(.medium)).monospacedDigit()
                    Text(status).font(.caption2).foregroundStyle(session.saveProblem == nil ? palette.quietColor : palette.removedColor)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens goals and statistics")
            Spacer(minLength: 4)
            icon("wand.and.sparkles", "Writing tools") { sheet = .assistant }
            if controller.isEditing { icon("keyboard.chevron.compact.down", "Hide keyboard") { controller.dismissKeyboard() } }
            else { icon("play.rectangle", "Read aloud") { startReading() } }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(palette.pageColor.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(palette.lineColor).frame(height: 0.5) }
    }

    private var status: String {
        if session.saveProblem != nil { return "Not saved" }
        if let end = session.timerEnds, end > Date() { return "\(Format.clock(end.timeIntervalSinceNow)) left" }
        return "\(Format.duration(Double(stats.words) / max(40, session.pace) * 60)) aloud"
    }

    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 18)).frame(width: 46, height: 46).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }

    private var leaveFocus: some View {
        Button { focus = false } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 15, weight: .medium)).frame(width: 44, height: 44)
        }
        .foregroundStyle(palette.quietColor)
        .padding(.trailing, 8)
        .accessibilityLabel("Leave focus mode")
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            HStack(spacing: 14) {
                Text(toast).font(.subheadline)
                Button("Undo") { controller.undo(); self.toast = nil }.font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(palette.raisedColor, in: Capsule())
            .padding(.bottom, 70)
            .transition(.opacity)
            .task { try? await Task.sleep(for: .seconds(6)); self.toast = nil }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { sheet = .outline } label: { Label("Chapters", systemImage: "list.bullet.indent") }
            Menu {
                Section {
                    Button { focus = true; controller.focus() } label: { Label("Focus mode", systemImage: "arrow.up.left.and.arrow.down.right") }
                    Button { startReading() } label: { Label("Read aloud", systemImage: "play.rectangle") }
                    Button { sheet = .narration } label: { Label("Prepare narration", systemImage: "waveform") }
                }
                Section {
                    Button { controller.find() } label: { Label("Find in chapter", systemImage: "text.magnifyingglass") }
                    Button { sheet = .search } label: { Label("Search story", systemImage: "magnifyingglass") }
                    Button { sheet = .drafts } label: { Label("Earlier drafts", systemImage: "clock.arrow.circlepath") }
                }
                Section {
                    Button { sheet = .plan } label: { Label("Story notes", systemImage: "book.closed") }
                    Button { sheet = .story } label: { Label("Review whole story", systemImage: "checklist") }
                }
                Section {
                    Button { bookmark() } label: { Label("Bookmark here", systemImage: "bookmark") }
                    Button { session.split(session.current, at: controller.selection.lowerBound) } label: { Label("Split chapter here", systemImage: "scissors") }
                }
                Section {
                    Button { sheet = .look } label: { Label("Text and theme", systemImage: "textformat.size") }
                    Button { sheet = .export } label: { Label("Export and share", systemImage: "square.and.arrow.up") }
                }
            } label: { Label("More", systemImage: "ellipsis") }
        }
    }

    /// Commands for an external keyboard. They appear when ⌘ is held.
    private var shortcuts: some View {
        Group {
            Button("Find in Chapter") { controller.find() }.keyboardShortcut("f")
            Button("Search Story") { sheet = .search }.keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Save Draft") { saveDraft() }.keyboardShortcut("s")
            Button("Chapters") { sheet = .outline }.keyboardShortcut("o")
            Button("Next Chapter") { step(1) }.keyboardShortcut("]")
            Button("Previous Chapter") { step(-1) }.keyboardShortcut("[")
            Button("New Chapter") { session.addSection(after: session.current) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Writing Tools") { sheet = .assistant }.keyboardShortcut("e")
            Button("Focus Mode") { focus.toggle() }.keyboardShortcut(.return, modifiers: [.command, .shift])
            Button("Read Aloud") { startReading() }.keyboardShortcut("r")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func panel(_ s: Sheet) -> some View {
        switch s {
        case .outline: OutlineView(session: session) { range in go(session.current, range) }
        case .assistant: AssistantView(session: session, selection: controller.selection) { apply($0, $1) }
        case .plan: PlanView(session: session)
        case .search: SearchView(session: session) { id, range in go(id, range) }
        case .drafts: DraftsView(session: session)
        case .narration: NarrationView(session: session)
        case .export: ExportView(session: session)
        case .look: LookView()
        case .story: StoryReviewView(session: session) { id, range in go(id, range) }
        case .goals: GoalsView(session: session)
        }
    }

    // MARK: Actions

    private func go(_ id: UUID, _ range: TextRange) {
        sheet = nil
        session.current = id
        Task { @MainActor in
            // Let the sheet close and the chapter load first.
            try? await Task.sleep(for: .milliseconds(450))
            controller.select(range)
        }
    }

    private func step(_ by: Int) {
        guard let i = session.project.index(of: session.current), session.project.sections.indices.contains(i + by) else { return }
        session.current = session.project.sections[i + by].id
    }

    private func startReading() {
        controller.dismissKeyboard()
        session.flush()
        reading = true
    }

    private func saveDraft() {
        if session.snapshot(session.current, reason: .manual, label: "Saved draft") { Haptic.success(); app.message = "Draft saved." }
    }

    /// The only way AI or bulk edits reach the page: a draft is saved, then the accepted text goes in as one undoable step.
    private func apply(_ newText: String, _ label: String) {
        sheet = nil
        guard newText != session.text(session.current) else { return }
        session.snapshot(session.current, reason: .beforeAI, label: "Before: \(label)")
        let notes = session.section.annotations
        controller.become(newText)
        // A sweeping edit would stretch notes across everything it touched, so find each quote again instead.
        session.updateSection(session.current) { $0.annotations = Annotations.reanchor(notes, in: newText) }
        Haptic.success()
        withAnimation { toast = "Applied" }
    }

    private func menu(_ a: EditorController.MenuAction) {
        switch a {
        case .assistant: sheet = .assistant
        case .bookmark: bookmark()
        case .note:
            note = PendingNote(range: controller.selection, quote: session.text(session.current).slice(controller.selection))
            noteText = ""
            showNote = true
        }
    }

    private func saveNote() {
        guard let n = note, !noteText.trimmed.isEmpty else { return }
        session.updateSection(session.current) { $0.annotations.append(Annotation(kind: .note, range: n.range, quote: n.quote, note: noteText.trimmed)) }
        Haptic.tap()
    }

    private func bookmark() {
        let text = session.text(session.current), at = controller.selection.lowerBound
        let words = TextScan.words(text.slice(at..<(at + 120))).prefix(8)
        let end = at + (words.last?.range.upperBound ?? 0)
        session.updateSection(session.current) { $0.annotations.append(Annotation(kind: .bookmark, range: at..<end, quote: text.slice(at..<end))) }
        Haptic.tap()
        app.message = "Bookmarked. Find it under Chapters."
    }

    private var countKey: String { "\(session.current)-\(session.revision)-\(session.savedAt?.timeIntervalSince1970 ?? 0)" }
    private func count() async {
        let t = session.text(session.current)
        let s = await Task.detached(priority: .utility) { TextScan.stats(t) }.value
        if !Task.isCancelled { stats = s }
    }
}
