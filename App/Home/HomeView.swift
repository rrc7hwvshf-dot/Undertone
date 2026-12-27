import SwiftUI
import UndertoneCore
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var query = ""
    @State private var hits: [LibraryHit] = []
    @State private var sheet: Sheet?
    @State private var importing = false
    @State private var trashing: Project?
    @State private var file: SharedFile?

    enum Sheet: String, Identifiable { case ideas, settings, goals, trash; var id: String { rawValue } }
    struct LibraryHit: Identifiable { let project: Project; let chapter: String; let hit: SearchHit; var id: String { hit.id } }

    private var unfinished: [Project] { app.projects.filter { !$0.finished } }

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            List {
                if query.isEmpty { library } else { results }
            }
            .listStyle(.plain)
            .pageBackground(palette)
            .searchable(text: $query, prompt: "Search every story")
            .navigationTitle("Undertone")
            .navigationDestination(for: UUID.self) { id in
                if let s = app.session, s.project.id == id { EditorView(session: s).id(id) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { sheet = .settings } label: { Label("Settings", systemImage: "gearshape") } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { sheet = .goals } label: { Label("Goals and statistics", systemImage: "chart.bar") }
                    Menu {
                        Button { importing = true } label: { Label("Import a file", systemImage: "square.and.arrow.down") }
                        Button { sheet = .trash } label: { Label("Recently deleted", systemImage: "trash") }
                    } label: { Label("More", systemImage: "ellipsis") }
                }
            }
            .safeAreaInset(edge: .bottom) { if query.isEmpty { actions } }
            .task(id: query) { await search() }
        }
        .onChange(of: app.path) { old, new in if new.isEmpty, !old.isEmpty { app.closeSession() } }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .ideas: IdeasView()
                case .settings: SettingsView()
                case .goals: GoalsView(session: nil)
                case .trash: TrashView()
                }
            }.themed()
        }
        .sheet(isPresented: $app.showNewStory) { NewStoryView().themed() }
        .sheet(isPresented: $app.showCapture) { CaptureView().themed() }
        .sheet(item: $file) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: UTType.importable) { r in if case .success(let u) = r { app.importFile(u) } }
        .confirmationDialog("Delete “\(trashing?.title ?? "")”?", isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let t = trashing { app.trash(t.id) }; trashing = nil }
        } message: { Text("It stays in Recently Deleted for 30 days.") }
    }

    // MARK: Library

    @ViewBuilder private var library: some View {
        if let p = unfinished.first {
            Button { app.open(p.id) } label: { Hero(project: p) }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .contextMenu { menu(p) }
        }
        ForEach(app.projects.filter { $0.id != unfinished.first?.id }) { p in
            Button { app.open(p.id) } label: { ProjectRow(project: p) }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(palette.lineColor)
                .contextMenu { menu(p) }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button("Delete", role: .destructive) { trashing = p } }
        }
        ForEach(app.damaged, id: \.self) { id in
            Button { if let u = UUID(uuidString: id) { app.open(u) } } label: { Label("A story needs repair. Tap to recover its text.", systemImage: "bandage") }
                .listRowBackground(Color.clear)
        }
        if app.projects.isEmpty, app.damaged.isEmpty { empty }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            UndertoneMark(height: 54)
            Text("What do you want to say?").font(.system(.title, design: .serif))
            Text("Start a story, or bring one in from Files. Everything stays on this iPhone.").foregroundStyle(palette.quietColor)
            Button("Import a file") { importing = true }.buttonStyle(QuietButton())
        }
        .padding(.top, 40)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { sheet = .ideas } label: { Label(app.ideas.isEmpty ? "Ideas" : "Ideas (\(app.ideas.count))", systemImage: "tray") }.buttonStyle(QuietButton())
            Button { app.showNewStory = true } label: { Label("New story", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(LinearGradient(colors: [palette.pageColor.opacity(0), palette.pageColor], startPoint: .top, endPoint: .center))
    }

    @ViewBuilder private func menu(_ p: Project) -> some View {
        Button { app.duplicate(p) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { export(p) } label: { Label("Save a backup", systemImage: "shippingbox") }
        Button(role: .destructive) { trashing = p } label: { Label("Delete", systemImage: "trash") }
    }

    private func export(_ p: Project) {
        do { file = SharedFile(url: try Exporter.save(BackupArchive.export([p.id], from: app.library), name: p.title, ext: "undertone")) } catch { app.message = error.localizedDescription }
    }

    // MARK: Search

    @ViewBuilder private var results: some View {
        let titles = app.projects.filter { $0.title.localizedCaseInsensitiveContains(query) }
        ForEach(titles) { p in Button { app.open(p.id) } label: { ProjectRow(project: p) }.buttonStyle(.plain).listRowBackground(Color.clear) }
        ForEach(app.ideas.filter { $0.text.localizedCaseInsensitiveContains(query) }) { i in
            Button { sheet = .ideas } label: { Label(i.text, systemImage: "tray").lineLimit(2) }.listRowBackground(Color.clear)
        }
        ForEach(hits) { h in
            Button {
                app.open(h.project.id)
                app.session?.current = h.hit.sectionID
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(h.project.title), \(h.chapter)").font(.caption).foregroundStyle(palette.quietColor)
                    (Text(h.hit.before) + Text(h.hit.match).bold() + Text(h.hit.after)).font(.system(.subheadline, design: .serif)).lineLimit(3)
                }
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
        }
        if titles.isEmpty, hits.isEmpty { ContentUnavailableView.search(text: query).listRowSeparator(.hidden).listRowBackground(Color.clear) }
    }

    private func search() async {
        let q = query.trimmed
        guard q.count >= 2 else { hits = []; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let library = app.library, projects = app.projects
        let found = await Task.detached { () -> [LibraryHit] in
            var out: [LibraryHit] = []
            for p in projects {
                for s in p.sections {
                    guard out.count < 200, let t = try? library.text(project: p.id, section: s.id) else { continue }
                    out += Search.hits(q, in: t, sectionID: s.id).prefix(5).map { LibraryHit(project: p, chapter: s.title, hit: $0) }
                }
            }
            return out
        }.value
        if !Task.isCancelled { hits = found }
    }
}

/// The story most recently worked on, large enough to pick up without thinking.
private struct Hero: View {
    let project: Project
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var ending = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(project.title).font(.system(.largeTitle, design: .serif).weight(.semibold)).lineLimit(3).minimumScaleFactor(0.7)
            if !ending.isEmpty { Text(ending).font(.system(.body, design: .serif)).foregroundStyle(palette.quietColor).lineSpacing(4).lineLimit(4) }
            if project.settings.wordGoal > 0 { ProgressView(value: min(1, Double(project.wordCount) / Double(project.settings.wordGoal))) }
            HStack {
                Text("\(Format.words(project.wordCount)), edited \(Format.ago(project.modified))").font(.footnote).foregroundStyle(palette.quietColor)
                Spacer()
                Label("Continue", systemImage: "arrow.right").labelStyle(.titleOnly).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accentColor)
            }
        }
        .padding(.vertical, 18)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: project.modified) {
            let id = project.lastSectionID ?? project.sections[0].id, library = app.library, p = project.id
            ending = await Task.detached {
                let t = ((try? library.text(project: p, section: id)) ?? "").trimmed
                guard let last = TextScan.paragraphs(t).last else { return "" }
                let s = TextScan.sentences(t.slice(last)).suffix(2).map { t.slice(last).slice($0) }.joined(separator: " ")
                return s.count > 220 ? "…" + s.suffix(220) : s
            }.value
        }
    }
}

private struct ProjectRow: View {
    let project: Project
    @Environment(\.palette) private var palette
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.title).font(.system(.title3, design: .serif))
                Text("\(Format.words(project.wordCount)), \(Format.ago(project.modified))").font(.footnote).foregroundStyle(palette.quietColor)
            }
            Spacer()
            if project.finished { Image(systemName: "checkmark.circle").foregroundStyle(palette.accentColor).accessibilityLabel("Finished") }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

struct NewStoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var kind = ProjectKind.single
    @State private var template: UUID?
    @FocusState private var focused: Bool

    private var all: [StoryTemplate] { app.templates + StoryTemplate.builtIns }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title, axis: .vertical).font(.system(.title2, design: .serif)).focused($focused)
                }
                .listRowBackground(palette.raisedColor)
                Section {
                    choice("One continuous piece", "A script, a narration, a short story", "doc.text", template == nil && kind == .single) { template = nil; kind = .single }
                    choice("Chapters", "A longer story in parts", "books.vertical", template == nil && kind == .book) { template = nil; kind = .book }
                }
                .listRowBackground(palette.raisedColor)
                Section("From a template") {
                    ForEach(all) { t in choice(t.name, t.blurb, "square.grid.2x2", template == t.id) { template = t.id } }
                        .onDelete { set in
                            let ids = set.map { all[$0].id }
                            app.templates.removeAll { ids.contains($0.id) }
                        }
                }
                .listRowBackground(palette.raisedColor)
            }
            .pageBackground(palette)
            .navigationTitle("New story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        let t = all.first { $0.id == template }
                        dismiss()
                        app.create(title: title.trimmed.isEmpty ? "Untitled story" : title.trimmed, kind: kind, template: t)
                        Haptic.success()
                    }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func choice(_ name: String, _ detail: String, _ icon: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(palette.accentColor).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) { Text(name).foregroundStyle(palette.textColor); Text(detail).font(.footnote).foregroundStyle(palette.quietColor) }
                Spacer()
                if on { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct IdeasView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var new = ""

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            List {
                HStack(alignment: .bottom) {
                    TextField("Catch a thought", text: $new, axis: .vertical).lineLimit(1...6)
                    Button("Save", action: add).disabled(new.trimmed.isEmpty)
                }
                .listRowBackground(palette.raisedColor)
                ForEach($app.ideas) { IdeaRow(idea: $0, close: { dismiss() }) }
                .onDelete { app.ideas.remove(atOffsets: $0) }
            }
            .listStyle(.plain)
            .pageBackground(palette)
            .overlay { if app.ideas.isEmpty { ContentUnavailableView("No ideas waiting", systemImage: "tray", description: Text("You can also say “Capture an idea in Undertone” to Siri, or put that shortcut on the Action button.")).allowsHitTesting(false) } }
            .navigationTitle("Ideas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { add(); dismiss() } }
        }
    }

    private func add() {
        if !new.trimmed.isEmpty { app.ideas.insert(Idea(new.trimmed), at: 0); Haptic.tap() }
        new = ""
    }
}

private struct IdeaRow: View {
    @Binding var idea: Idea
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Idea", text: $idea.text, axis: .vertical)
            HStack {
                Text(Format.ago(idea.created)).font(.caption).foregroundStyle(palette.quietColor)
                Spacer()
                Menu("Use") {
                    Button("Start a story with it") {
                        let used = idea
                        close()
                        app.create(title: EditText.oneLine(used.text, 40), kind: .single, firstText: used.text)
                        app.ideas.removeAll { $0.id == used.id }
                    }
                    if !app.projects.isEmpty {
                        Menu("Add to research in") { ForEach(app.projects) { p in Button(p.title) { file(idea, in: p) } } }
                    }
                }
                .font(.subheadline)
            }
        }
        .listRowBackground(Color.clear)
    }

    private func file(_ i: Idea, in p: Project) {
        let e = BibleEntry(kind: .research, name: EditText.oneLine(i.text, 40), detail: i.text)
        if let s = app.session, s.project.id == p.id { s.update { $0.bible.append(e) } }
        else {
            var q = p
            q.bible.append(e)
            do { try app.library.saveManifest(q) } catch { app.message = error.localizedDescription; return }
            app.refresh()
        }
        app.ideas.removeAll { $0.id == i.id }
        Haptic.success()
    }
}

/// One field, keyboard up. Opened from Siri, Shortcuts, the Action button or the icon's menu.
struct CaptureView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            TextField("Catch it before it goes", text: $text, axis: .vertical).font(.system(.title3, design: .serif)).focused($focused).padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(palette.pageColor.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { app.ideas.insert(Idea(text.trimmed), at: 0); Haptic.success(); dismiss() }.disabled(text.trimmed.isEmpty) }
                }
                .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}

struct TrashView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var items: [TrashedProject] = []
    @State private var erasing: TrashedProject?

    var body: some View {
        NavigationStack {
            List(items) { t in
                HStack {
                    VStack(alignment: .leading) {
                        Text(t.project.title).font(.system(.body, design: .serif))
                        Text("\(Format.words(t.project.wordCount)), deleted \(Format.ago(t.deleted))").font(.caption).foregroundStyle(palette.quietColor)
                    }
                    Spacer()
                    Button("Bring back") { act { try app.library.restore(t.id) } }.buttonStyle(.bordered)
                }
                .listRowBackground(Color.clear)
                .swipeActions { Button("Erase", role: .destructive) { erasing = t } }
            }
            .listStyle(.plain)
            .pageBackground(palette)
            .overlay { if items.isEmpty { ContentUnavailableView("Nothing here", systemImage: "trash", description: Text("Deleted stories wait here for 30 days.")) } }
            .navigationTitle("Recently deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Erase “\(erasing?.project.title ?? "")” for good?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), titleVisibility: .visible) {
                Button("Erase", role: .destructive) { if let e = erasing { act { try app.library.deleteForever(e.id) } }; erasing = nil }
            } message: { Text("This can’t be undone.") }
            .onAppear { items = app.library.trashed() }
        }
    }

    private func act(_ body: () throws -> Void) {
        do { try body() } catch { app.message = error.localizedDescription }
        items = app.library.trashed()
        app.refresh()
    }
}
