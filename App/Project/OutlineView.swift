import SwiftUI
import UndertoneCore

/// Chapters, bookmarks and notes for the open project.
struct OutlineView: View {
    let session: ProjectSession
    let go: (TextRange) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var renaming: Chapter?
    @State private var name = ""
    @State private var showRename = false
    @State private var deleting: Chapter?
    @State private var summarizing: UUID?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $tab) {
                    Text("Chapters").tag(0)
                    Text("Marks").tag(1)
                    Text("Removed").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.vertical, 8)
                switch tab {
                case 0: chapters
                case 1: marks
                default: removed
                }
            }
            .background(palette.pageColor.ignoresSafeArea())
            .navigationTitle(session.project.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if tab == 0 { EditButton() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button { session.addSection(); dismiss() } label: { Label("New chapter", systemImage: "plus") }.labelStyle(.titleAndIcon)
                }
            }
            .alert("Rename chapter", isPresented: $showRename) {
                TextField("Title", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { if let r = renaming, !name.trimmed.isEmpty { session.updateSection(r.id) { $0.title = name.trimmed } } }
            }
            .confirmationDialog("Remove “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Remove chapter", role: .destructive) { if let d = deleting { session.remove(d.id) }; deleting = nil }
            } message: { Text("You can bring it back from the Removed tab.") }
        }
        .presentationDetents([.medium, .large])
    }

    private var chapters: some View {
        List {
            ForEach(session.project.sections) { s in
                Button { session.current = s.id; dismiss() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.title).font(.system(.body, design: .serif).weight(s.id == session.current ? .bold : .regular))
                            if !s.summary.isEmpty { Text(s.summary).font(.footnote).foregroundStyle(palette.quietColor).lineLimit(3) }
                            Text("\(Format.words(s.wordCount)), \(statusName(s.status))").font(.caption).foregroundStyle(palette.quietColor)
                        }
                        Spacer()
                        if summarizing == s.id { ProgressView() }
                        else if s.hasNarration { Image(systemName: "waveform").font(.caption).foregroundStyle(palette.accentColor).accessibilityLabel("Has a narration version") }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { menu(s) }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if session.project.sections.count > 1 { Button("Remove", role: .destructive) { deleting = s } }
                    Button("Rename") { rename(s) }
                }
                .listRowBackground(Color.clear)
            }
            .onMove { session.move(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private func menu(_ s: Chapter) -> some View {
        Button { rename(s) } label: { Label("Rename", systemImage: "pencil") }
        Button { session.duplicate(s.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        if let i = session.project.index(of: s.id), i + 1 < session.project.sections.count {
            Button { session.mergeWithNext(s.id) } label: { Label("Merge with next", systemImage: "arrow.triangle.merge") }
        }
        Picker("Status", selection: Binding(get: { s.status }, set: { v in session.updateSection(s.id) { $0.status = v } })) {
            ForEach(ChapterStatus.allCases, id: \.self) { Text(statusName($0).capitalized).tag($0) }
        }
        Button { summarize(s) } label: { Label("Write summary with AI", systemImage: "text.append") }.disabled(!app.ai.status.isReady || s.wordCount < 40)
        if session.project.sections.count > 1 {
            Button(role: .destructive) { deleting = s } label: { Label("Remove", systemImage: "trash") }
        }
    }

    private func statusName(_ s: ChapterStatus) -> String {
        switch s { case .draft: "draft"; case .revising: "revising"; case .finished: "finished" }
    }

    private func rename(_ s: Chapter) { renaming = s; name = s.title; showRename = true }

    private func summarize(_ s: Chapter) {
        summarizing = s.id
        let text = session.text(s.id)
        app.ai.run({ model, progress in try await EditRunner(model: model).summarize(text, progress: progress) }) { r in
            summarizing = nil
            switch r {
            case .success(let t): session.updateSection(s.id) { $0.summary = t }
            case .failure(let e): app.message = e.localizedDescription
            }
        }
    }

    // MARK: Marks

    private struct Mark: Identifiable { let chapter: Chapter; let mark: Annotation; var id: UUID { mark.id } }
    private var allMarks: [Mark] { session.project.sections.flatMap { s in s.annotations.sorted { $0.location < $1.location }.map { Mark(chapter: s, mark: $0) } } }

    @ViewBuilder private var marks: some View {
        if allMarks.isEmpty {
            ContentUnavailableView("No bookmarks or notes", systemImage: "bookmark", description: Text("Select a passage and choose Bookmark or Add Note."))
        } else {
            List {
                ForEach(allMarks) { m in
                    Button { session.current = m.chapter.id; go(m.mark.range) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(m.chapter.title, systemImage: m.mark.kind == .note ? "note.text" : "bookmark").font(.caption).foregroundStyle(palette.quietColor)
                            if m.mark.kind == .note { Text(m.mark.note) }
                            Text("“\(m.mark.quote)”").font(.system(.subheadline, design: .serif)).foregroundStyle(palette.quietColor).lineLimit(3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
                .onDelete { set in
                    let all = allMarks
                    for i in set { session.updateSection(all[i].chapter.id) { $0.annotations.removeAll { $0.id == all[i].mark.id } } }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: Removed

    @ViewBuilder private var removed: some View {
        let items = session.removed
        if items.isEmpty {
            ContentUnavailableView("Nothing removed", systemImage: "trash", description: Text("Chapters you remove wait here until you want them back."))
        } else {
            List(items) { r in
                HStack {
                    VStack(alignment: .leading) {
                        Text(r.section.title).font(.system(.body, design: .serif))
                        Text("\(Format.words(TextScan.words(r.text).count)), removed \(Format.ago(r.removed))").font(.caption).foregroundStyle(palette.quietColor)
                    }
                    Spacer()
                    Button("Bring back") { session.restoreRemoved(r); tab = 0 }.buttonStyle(.bordered)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}
