import SwiftUI
import UndertoneCore

struct ExportView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var whole = true
    @State private var narration = false
    @State private var titles = true
    @State private var file: SharedFile?

    private var hasNarration: Bool { session.project.sections.contains(where: \.hasNarration) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if session.project.sections.count > 1 {
                        Picker("What", selection: $whole) { Text("Whole story").tag(true); Text("This chapter").tag(false) }.pickerStyle(.segmented)
                    }
                    if hasNarration { Toggle("Use narration text, without markers", isOn: $narration) }
                    Toggle("Titles in plain text", isOn: $titles)
                }
                .listRowBackground(palette.raisedColor)
                Section {
                    ForEach(ExportFormat.allCases.filter { $0 != .backup }) { f in
                        Button { export(f) } label: { HStack { Text(f.label); Spacer(); Text(".\(f.fileExtension)").foregroundStyle(palette.quietColor) } }
                    }
                } footer: { Text("Narration markers never appear in exported text.") }
                .listRowBackground(palette.raisedColor)
                Section {
                    Button { export(.backup) } label: { Label("Undertone backup", systemImage: "shippingbox") }
                } footer: { Text("Everything in this project: chapters, narration, notes, planning and named drafts. Open it in Undertone to restore it.") }
                .listRowBackground(palette.raisedColor)
            }
            .pageBackground(palette)
            .navigationTitle("Export and share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $file) { ShareSheet(items: [$0.url]) }
        }
        .presentationDetents([.medium, .large])
    }

    private func export(_ f: ExportFormat) {
        session.flush(wait: true)
        do {
            if f == .backup {
                file = SharedFile(url: try Exporter.save(BackupArchive.export([session.project.id], from: app.library), name: session.project.title, ext: "undertone"))
                return
            }
            let chosen = whole ? session.project.sections : [session.section]
            let chapters = chosen.map { s in
                ChapterText(title: s.title, text: narration && s.hasNarration ? Markers.strip(session.narration(s.id) ?? session.text(s.id)) : session.text(s.id))
            }
            let title = whole || session.project.sections.count == 1 ? session.project.title : session.section.title
            file = SharedFile(url: try Exporter.write(title: title, chapters: chapters, format: f, titles: titles))
        } catch { app.message = error.localizedDescription }
    }
}
