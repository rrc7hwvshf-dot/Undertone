import SwiftUI
import UndertoneCore

/// Earlier drafts of the current chapter, comparable and restorable.
struct DraftsView: View {
    let session: ProjectSession
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [DraftVersion] = []
    @State private var loaded = false
    @State private var name = ""
    @State private var naming = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(drafts) { d in
                    NavigationLink { DraftDetail(session: session, draft: d, close: { dismiss() }) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(d.label.isEmpty ? "Automatic draft" : d.label).font(.body.weight(d.reason == .manual ? .semibold : .regular))
                            Text("\(d.date.formatted(date: .abbreviated, time: .shortened)), \(Format.words(d.wordCount))").font(.caption).foregroundStyle(palette.quietColor)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                .onDelete { set in
                    for i in set { session.deleteVersion(drafts[i], in: session.current) }
                    drafts.remove(atOffsets: set)
                }
            }
            .listStyle(.plain)
            .pageBackground(palette)
            .overlay {
                if loaded, drafts.isEmpty { ContentUnavailableView("No earlier drafts yet", systemImage: "clock.arrow.circlepath", description: Text("Undertone keeps drafts as you write, and always before AI edits, replacements and merges.")) }
            }
            .navigationTitle("Drafts of “\(session.section.title)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Save draft") { name = ""; naming = true } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .alert("Save this draft", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { session.snapshot(session.current, reason: .manual, label: name.trimmed.isEmpty ? "Saved draft" : name.trimmed); load() }
            } message: { Text("Named drafts are kept until you delete them.") }
            .onAppear(perform: load)
        }
    }

    private func load() { drafts = session.versions(session.current); loaded = true }
}

private struct DraftDetail: View {
    let session: ProjectSession
    let draft: DraftVersion
    let close: () -> Void
    @Environment(\.palette) private var palette
    @State private var mode = 0
    @State private var changes: ChangeSet?

    var body: some View {
        ScrollView {
            Picker("View", selection: $mode) { Text("Draft").tag(0); Text("Compare with now").tag(1) }.pickerStyle(.segmented).padding(.bottom, 12)
            if mode == 0 {
                Text(draft.text).font(.system(.body, design: .serif)).lineSpacing(5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            } else if let changes {
                if changes.changes.isEmpty { Text("This draft is the same as the current text.").foregroundStyle(palette.quietColor) }
                else { MarkedText(changes: changes, accepted: Set(changes.changes.map(\.id))).font(.system(.body, design: .serif)).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading) }
            } else { ProgressView() }
        }
        .contentMargins(20, for: .scrollContent)
        .background(palette.pageColor.ignoresSafeArea())
        .navigationTitle(draft.date.formatted(date: .abbreviated, time: .shortened))
        .toolbar {
            Button("Restore") {
                session.setText(draft.text, in: session.current, reason: .beforeRestore, label: "Before restoring a draft")
                Haptic.success()
                close()
            }
        }
        .task {
            let a = draft.text, b = session.text(session.current)
            changes = await Task.detached { ChangeSet(original: a, revised: b) }.value
        }
    }
}

/// Text with cuts struck through and additions coloured.
struct MarkedText: View {
    let changes: ChangeSet
    let accepted: Set<Int>
    @Environment(\.palette) private var palette

    var body: some View { Text(marked) }

    private var marked: AttributedString {
        var out = AttributedString(), at = 0
        for c in changes.changes where accepted.contains(c.id) {
            out += AttributedString(changes.original.slice(at..<c.range.lowerBound))
            if !c.old.isEmpty {
                var a = AttributedString(c.old)
                a.strikethroughStyle = Text.LineStyle.single
                a.foregroundColor = palette.removedColor
                out += a
            }
            if !c.new.isEmpty {
                var b = AttributedString(c.new)
                b.foregroundColor = palette.addedColor
                b.underlineStyle = Text.LineStyle.single
                out += b
            }
            at = c.range.upperBound
        }
        return out + AttributedString(changes.original.slice(at..<changes.original.utf16Count))
    }
}
