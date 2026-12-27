import SwiftUI
import UndertoneCore

extension BibleKind {
    var label: String {
        switch self {
        case .character: "Characters"; case .place: "Places"; case .event: "Timeline"; case .fact: "Facts and rules"
        case .research: "Research"; case .theme: "Themes"; case .thread: "Open threads"
        }
    }
    var singular: String {
        switch self {
        case .character: "character"; case .place: "place"; case .event: "event"; case .fact: "fact"
        case .research: "research note"; case .theme: "theme"; case .thread: "thread"
        }
    }
    var icon: String {
        switch self {
        case .character: "person"; case .place: "mappin.and.ellipse"; case .event: "calendar"; case .fact: "checkmark.seal"
        case .research: "magnifyingglass"; case .theme: "sparkle"; case .thread: "questionmark.circle"
        }
    }
}

/// The planning workspace: synopsis, people, places, timeline, facts, threads, checklist.
struct PlanView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var newItem = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What is this story about?", text: bind(\.synopsis), axis: .vertical).lineLimit(3...10)
                } header: { Text("Synopsis") }
                .listRowBackground(palette.raisedColor)

                Section {
                    ForEach(BibleKind.allCases, id: \.self) { k in
                        NavigationLink { EntryList(session: session, kind: k) } label: {
                            HStack {
                                Label(k.label, systemImage: k.icon)
                                Spacer()
                                Text("\(session.project.bible.filter { $0.kind == k && !(k == .thread && $0.resolved) }.count)").foregroundStyle(palette.quietColor).monospacedDigit()
                            }
                        }
                    }
                } footer: { Text("The continuity check and AI tools compare your story with these notes.") }
                .listRowBackground(palette.raisedColor)

                Section("Chapter summaries") {
                    ForEach(session.project.sections) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.title).font(.subheadline.weight(.semibold))
                            TextField("What happens here?", text: Binding(get: { session.project.section(s.id)?.summary ?? "" }, set: { v in session.updateSection(s.id) { $0.summary = v } }), axis: .vertical).lineLimit(1...8)
                        }
                    }
                }
                .listRowBackground(palette.raisedColor)

                Section("Consistency checklist") {
                    ForEach(session.project.checklist) { c in
                        Button { session.update { p in if let i = p.checklist.firstIndex(where: { $0.id == c.id }) { p.checklist[i].done.toggle() } } } label: {
                            Label { Text(c.text).foregroundStyle(c.done ? palette.quietColor : palette.textColor) } icon: { Image(systemName: c.done ? "checkmark.circle.fill" : "circle") }
                        }
                        .accessibilityValue(c.done ? "Done" : "Not done")
                    }
                    .onDelete { set in session.update { $0.checklist.remove(atOffsets: set) } }
                    HStack {
                        TextField("Add a check", text: $newItem)
                        Button("Add") { let t = newItem.trimmed; if !t.isEmpty { session.update { $0.checklist.append(ChecklistItem(t)) }; newItem = "" } }.disabled(newItem.trimmed.isEmpty)
                    }
                }
                .listRowBackground(palette.raisedColor)

                Section {
                    TextField("For example: warm, unhurried, speaks to one listener", text: bind(\.settings.voiceNotes), axis: .vertical).lineLimit(2...8)
                    Toggle("Use these notes in AI edits", isOn: bind(\.settings.usePlanningContext))
                } header: { Text("How this story should sound") }
                .listRowBackground(palette.raisedColor)

                Section {
                    WordListEditor(words: bind(\.settings.dictionary))
                } header: { Text("Names and invented words") } footer: { Text("These are never marked as spelling mistakes in this project. Names of characters and places are added for you.") }
                .listRowBackground(palette.raisedColor)

                Section {
                    LabeledSlider("Speaking pace", value: Binding(get: { session.pace }, set: { v in session.update { $0.settings.speakingPace = v } }), in: 80...220, step: 5) { "\(Int($0)) words a minute" }
                    Toggle("Finished", isOn: bind(\.finished))
                    Button("Save structure as template") {
                        app.templates.append(StoryTemplate(name: session.project.title, blurb: "\(session.project.sections.count) chapters", kind: .book, sections: session.project.sections.map { .init($0.title, $0.summary) }))
                        Haptic.success()
                        app.message = "Saved. You’ll find it when you start a new story."
                    }
                } header: { Text("Project") }
                .listRowBackground(palette.raisedColor)
            }
            .pageBackground(palette)
            .navigationTitle("Story notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func bind<T>(_ key: WritableKeyPath<Project, T>) -> Binding<T> {
        Binding(get: { session.project[keyPath: key] }, set: { v in session.update { $0[keyPath: key] = v } })
    }
}

private struct EntryList: View {
    let session: ProjectSession
    let kind: BibleKind
    @Environment(\.palette) private var palette
    @State private var open: UUID?

    var body: some View {
        List {
            ForEach(session.project.bible.filter { $0.kind == kind }) { e in
                NavigationLink(value: e.id) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(e.name.isEmpty ? "Untitled \(kind.singular)" : e.name).strikethrough(e.resolved)
                            if !e.when.isEmpty { Spacer(); Text(e.when).font(.footnote).foregroundStyle(palette.quietColor) }
                        }
                        if !e.detail.isEmpty { Text(e.detail).font(.footnote).foregroundStyle(palette.quietColor).lineLimit(2) }
                    }
                }
                .listRowBackground(palette.raisedColor)
            }
            .onDelete { set in
                let mine = session.project.bible.filter { $0.kind == kind }
                let ids = Set(set.map { mine[$0].id })
                session.update { $0.bible.removeAll { ids.contains($0.id) } }
            }
            .onMove { from, to in
                var mine = session.project.bible.filter { $0.kind == kind }
                mine.move(fromOffsets: from, toOffset: to)
                session.update { p in p.bible = p.bible.filter { $0.kind != kind } + mine }
            }
        }
        .pageBackground(palette)
        .overlay {
            if !session.project.bible.contains(where: { $0.kind == kind }) {
                ContentUnavailableView("No \(kind.label.lowercased()) yet", systemImage: kind.icon, description: Text(hint))
            }
        }
        .navigationTitle(kind.label)
        .navigationDestination(for: UUID.self) { EntryEditor(session: session, id: $0) }
        .navigationDestination(item: $open) { EntryEditor(session: session, id: $0) }
        .toolbar {
            Button { let e = BibleEntry(kind: kind); session.update { $0.bible.append(e) }; open = e.id } label: { Label("Add \(kind.singular)", systemImage: "plus") }
            EditButton()
        }
    }

    private var hint: String {
        switch kind {
        case .character: "Give a character traits such as eyes or hair and the continuity check will watch them for you."
        case .event: "Put events in story order. Drag to rearrange."
        case .thread: "Questions the story raises. Mark each one when it’s answered."
        case .fact: "Rules that must hold everywhere in the story."
        default: "Tap the plus button to add one."
        }
    }
}

private struct EntryEditor: View {
    let session: ProjectSession
    let id: UUID
    @Environment(\.palette) private var palette
    @State private var alias = ""

    var body: some View {
        if let e = session.project.bible.first(where: { $0.id == id }) {
            Form {
                Section {
                    TextField(e.kind == .thread ? "The question" : "Name", text: bind(\.name))
                    if e.kind == .event { TextField("When", text: bind(\.when)) }
                    TextField("Details", text: bind(\.detail), axis: .vertical).lineLimit(4...20)
                    if e.kind == .thread { Toggle("Answered", isOn: bind(\.resolved)) }
                }
                .listRowBackground(palette.raisedColor)
                if e.kind == .character || e.kind == .place {
                    Section("Also called") { WordListEditor(words: bind(\.aliases)) }.listRowBackground(palette.raisedColor)
                }
                if e.kind == .character {
                    Section {
                        ForEach(e.traits) { t in
                            HStack {
                                TextField("Eyes", text: trait(t.id, \.name)).frame(maxWidth: 110)
                                Divider()
                                TextField("grey", text: trait(t.id, \.value))
                            }
                        }
                        .onDelete { set in edit { $0.traits.remove(atOffsets: set) } }
                        Button("Add trait") { edit { $0.traits.append(Trait()) } }
                    } header: { Text("Traits") } footer: { Text("Eye and hair colour are checked automatically against every chapter.") }
                    .listRowBackground(palette.raisedColor)
                }
            }
            .pageBackground(palette)
            .navigationTitle(e.name.isEmpty ? "New \(e.kind.singular)" : e.name)
        }
    }

    private func edit(_ change: (inout BibleEntry) -> Void) { session.update { p in if let i = p.bible.firstIndex(where: { $0.id == id }) { change(&p.bible[i]) } } }
    private func bind<T>(_ key: WritableKeyPath<BibleEntry, T>) -> Binding<T> {
        Binding(get: { (session.project.bible.first { $0.id == id } ?? BibleEntry(kind: .fact))[keyPath: key] }, set: { v in edit { $0[keyPath: key] = v } })
    }
    private func trait(_ t: UUID, _ key: WritableKeyPath<Trait, String>) -> Binding<String> {
        Binding(get: { session.project.bible.first { $0.id == id }?.traits.first { $0.id == t }?[keyPath: key] ?? "" },
                set: { v in edit { e in if let i = e.traits.firstIndex(where: { $0.id == t }) { e.traits[i][keyPath: key] = v } } })
    }
}

/// A short editable list of words.
struct WordListEditor: View {
    @Binding var words: [String]
    @State private var new = ""
    var body: some View {
        ForEach(words, id: \.self) { Text($0) }
            .onDelete { words.remove(atOffsets: $0) }
        HStack {
            TextField("Add a word", text: $new).autocorrectionDisabled().onSubmit(add)
            Button("Add", action: add).disabled(new.trimmed.isEmpty)
        }
    }
    private func add() {
        let w = new.trimmed
        if !w.isEmpty, !words.contains(w) { words.append(w) }
        new = ""
    }
}
