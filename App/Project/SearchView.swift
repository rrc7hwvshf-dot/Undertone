import SwiftUI
import UndertoneCore

/// Search and replace across every chapter. Each match can be left out before anything changes.
struct SearchView: View {
    let session: ProjectSession
    let go: (UUID, TextRange) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var replacement = ""
    @State private var replacing = false
    @State private var options = SearchOptions()
    @State private var hits: [SearchHit] = []
    @State private var skipped: Set<String> = []
    @State private var done: Int?
    @FocusState private var focused: Bool

    private var chosen: [SearchHit] { hits.filter { !skipped.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Find", text: $query).focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if replacing { TextField("Replace with", text: $replacement).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    Toggle("Replace", isOn: $replacing)
                    Toggle("Match capitals", isOn: $options.matchCase)
                    Toggle("Whole words only", isOn: $options.wholeWords)
                }
                .listRowBackground(palette.raisedColor)
                if let done {
                    Section {
                        HStack {
                            Text(done == 1 ? "1 match replaced." : "\(done) matches replaced.")
                            Spacer()
                            Button("Undo") { session.undoReplace(); self.done = nil; search() }
                        }
                    } footer: { Text("The earlier text is also saved under Drafts.") }
                    .listRowBackground(palette.raisedColor)
                }
                ForEach(session.project.sections) { s in
                    let mine = hits.filter { $0.sectionID == s.id }
                    if !mine.isEmpty {
                        Section("\(s.title), \(mine.count)") {
                            ForEach(mine) { h in row(h) }
                        }
                    }
                }
                if !query.isEmpty, hits.isEmpty, done == nil { Text("No matches").foregroundStyle(palette.quietColor).listRowBackground(Color.clear) }
            }
            .pageBackground(palette)
            .navigationTitle("Search story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { if replacing, !chosen.isEmpty { replaceButton } }
            .onAppear { focused = true }
            .task(id: "\(query)|\(options.matchCase)|\(options.wholeWords)") {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled { search() }
            }
        }
    }

    private var replaceButton: some View {
        Button(chosen.count == 1 ? "Replace 1 match" : "Replace \(chosen.count) matches") {
            done = session.replace(chosen, with: replacement)
            hits = []
            focused = false
            Haptic.success()
        }
        .buttonStyle(PrimaryButton())
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(palette.pageColor.opacity(0.96))
    }

    private func row(_ h: SearchHit) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if replacing {
                Button { if skipped.contains(h.id) { skipped.remove(h.id) } else { skipped.insert(h.id) } } label: {
                    Image(systemName: skipped.contains(h.id) ? "circle" : "checkmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(skipped.contains(h.id) ? "Include this match" : "Leave this match out")
            }
            Button { go(h.sectionID, h.range) } label: {
                (Text(h.before).foregroundStyle(palette.quietColor) + Text(h.match).bold().foregroundStyle(palette.accentColor) + Text(h.after).foregroundStyle(palette.quietColor))
                    .font(.system(.subheadline, design: .serif))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
        }
        .listRowBackground(Color.clear)
    }

    private func search() {
        let q = query
        skipped = []
        if !q.isEmpty { done = nil }
        hits = q.count < 2 && !options.wholeWords ? [] : session.allTexts.flatMap { Search.hits(q, in: $0.text, sectionID: $0.id, options: options) }
    }
}
