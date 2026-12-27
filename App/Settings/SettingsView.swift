import SwiftUI
import UndertoneCore
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            Form {
                Section {
                    NavigationLink { LookForm() } label: { Label("Text and theme", systemImage: "textformat.size") }
                    NavigationLink { PrompterForm(session: nil, whole: .constant(false)) } label: { Label("Reading aloud", systemImage: "play.rectangle") }
                    NavigationLink { MarkerSettings() } label: { Label("Narration markers", systemImage: "waveform") }
                }
                .listRowBackground(palette.raisedColor)
                Section {
                    NavigationLink { ModelView() } label: { Label("AI models", systemImage: "cpu") }
                    NavigationLink { StyleView() } label: { Label("My writing style", systemImage: "signature") }
                    NavigationLink {
                        Form { Section { WordListEditor(words: $app.settings.dictionary) } footer: { Text("Words here are never marked as mistakes in any story.") }.listRowBackground(palette.raisedColor) }
                            .pageBackground(palette).navigationTitle("Personal dictionary")
                    } label: { Label("Personal dictionary", systemImage: "character.book.closed") }
                }
                .listRowBackground(palette.raisedColor)
                Section {
                    NavigationLink { StorageView() } label: { Label("Storage and backups", systemImage: "externaldrive") }
                    NavigationLink { PrivacyView() } label: { Label("Privacy and your data", systemImage: "hand.raised") }
                    NavigationLink { KeysView() } label: { Label("Keyboard and remote", systemImage: "keyboard") }
                }
                .listRowBackground(palette.raisedColor)
                Section {
                    Toggle("Haptics", isOn: $app.settings.haptics)
                    Button("Show the introduction again") { dismiss(); app.settings.onboarded = false }
                } footer: { Text("Undertone \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")") }
                .listRowBackground(palette.raisedColor)
            }
            .pageBackground(palette)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct MarkerSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var app = app
        Form {
            ForEach($app.settings.markers) { MarkerRow(marker: $0) }
            Section {
                Button("Add marker") { app.settings.markers.append(Marker(id: "custom-\(UUID().uuidString.prefix(6).lowercased())", name: "New marker", symbol: "◦", effect: .pause, seconds: 0.5)) }
                Button("Restore the originals") { app.settings.markers = Marker.defaults }
            } footer: { Text("Markers live only in narration text and are always removed from exports.") }
            .listRowBackground(palette.raisedColor)
            Section("Narration checks") {
                LabeledSlider("One breath lasts", value: $app.settings.narration.breathSeconds, in: 4...15, step: 0.5) { "\($0.formatted(.number.precision(.fractionLength(1)))) sec" }
                Stepper("Paragraphs up to \(app.settings.narration.paragraphWords) words", value: $app.settings.narration.paragraphWords, in: 40...200, step: 10)
            }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Narration markers")
    }
}

private struct MarkerRow: View {
    @Binding var marker: Marker
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        Section {
            TextField("Name", text: $marker.name)
            TextField("Symbol shown while reading", text: $marker.symbol)
            Picker("Effect", selection: $marker.effect) {
                Text("Pause").tag(Marker.Effect.pause)
                Text("Emphasis").tag(Marker.Effect.emphasis)
                Text("Slower").tag(Marker.Effect.slow)
                Text("Change of tone").tag(Marker.Effect.tone)
            }
            if marker.effect == .pause || marker.effect == .tone {
                LabeledSlider("Silence", value: $marker.seconds, in: 0...5, step: 0.1) { "\($0.formatted(.number.precision(.fractionLength(1)))) sec" }
            }
            if !Marker.defaults.contains(where: { $0.id == marker.id }) {
                Button("Delete marker", role: .destructive) { let id = marker.id; app.settings.markers.removeAll { $0.id == id } }
            }
        }
        .listRowBackground(palette.raisedColor)
    }
}

private struct ModelView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var sizes: [String: Int] = [:]

    var body: some View {
        @Bindable var app = app
        let store = app.ai.local
        Form {
            Section {
                LabeledContent("Status") {
                    switch AppleModel.status { case .ready: Text("Ready").foregroundStyle(palette.accentColor); case .off: Text("Off") }
                }
                if case .off(let why) = AppleModel.status { Text(why).font(.footnote).foregroundStyle(palette.quietColor) }
            } header: { Text("Apple Intelligence") } footer: { Text("Built into iOS. Free, offline and private. Good at light editing. It is a small model, so expect plain suggestions and check them.") }
            .listRowBackground(palette.raisedColor)

            if LocalModelStore.isSupported {
                ForEach(LocalModelInfo.all) { m in
                    Section {
                        LabeledContent("License", value: m.license)
                        switch store.states[m.id] ?? .absent {
                        case .absent:
                            LabeledContent("Download", value: sizes[m.id].map(Format.bytes) ?? "…")
                            Button("Download") { store.download(m) }
                        case .downloading(let p):
                            ProgressView(value: min(1, p)) { Text("\(Int(p * 100))%. Keep Undertone open.").font(.footnote).monospacedDigit() }
                            Button("Cancel") { store.cancelDownload() }
                        case .installed(let bytes):
                            LabeledContent("On this iPhone", value: Format.bytes(bytes))
                            Button("Remove", role: .destructive) { store.remove(m) }
                        case .failed(let why):
                            Text(why).foregroundStyle(palette.removedColor)
                            Button("Try again") { store.download(m) }
                        }
                    } header: { Text(m.name) } footer: { Text(m.detail) }
                    .listRowBackground(palette.raisedColor)
                    .task { if sizes[m.id] == nil { sizes[m.id] = await store.size(of: m) } }
                }
                Section {
                    Toggle("Prefer the downloaded model", isOn: $app.settings.preferLocalModel).disabled(!store.isReady)
                } footer: { Text("Downloads come from Hugging Face, so that site sees your internet address. Your writing is never sent. Long jobs warm the phone and use noticeable battery.") }
                .listRowBackground(palette.raisedColor)
            } else {
                Section {
                    Text("This is the standard version of Undertone, which uses Apple’s model only. The Plus version can also download a larger open model.").font(.subheadline).foregroundStyle(palette.quietColor)
                } header: { Text("Downloadable models") } footer: { Text("The guide that came with the project explains how to build Undertone Plus.") }
                .listRowBackground(palette.raisedColor)
            }
        }
        .pageBackground(palette)
        .navigationTitle("AI models")
    }
}

private struct StyleView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    var body: some View {
        @Bindable var app = app
        let s = app.settings.style
        Form {
            Section {
                TextField("For example: calm, a little wry, never sentimental", text: $app.settings.style.notes, axis: .vertical).lineLimit(3...10)
            } header: { Text("In your own words") } footer: { Text("AI edits are told to keep to this.") }
            .listRowBackground(palette.raisedColor)
            Section {
                if s.sampleWords > 0 {
                    LabeledContent("Average sentence", value: "\(Int(s.averageSentence.rounded())) words")
                    LabeledContent("Very short sentences", value: "\(Int(s.shortSentenceShare * 100))%")
                    LabeledContent("Questions", value: "\(Int(s.questionShare * 100))%")
                    LabeledContent("Contractions", value: s.contractionRate > 0.015 ? "Often" : "Rarely")
                    LabeledContent("Usually written in", value: "\(s.firstPerson ? "first" : "third") person, \(s.presentTense ? "present" : "past") tense")
                    if !s.favourites.isEmpty { LabeledContent("Words you lean on", value: s.favourites.joined(separator: ", ")) }
                }
                Button(s.sampleWords == 0 ? "Measure my writing" : "Measure again") { app.measureStyle() }
            } header: { Text("Measured from your stories") } footer: { Text(s.sampleWords > 0 ? "From \(Format.words(s.sampleWords)). Calculated on this iPhone." : "Calculated on this iPhone.") }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("My writing style")
    }
}

private struct StorageView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var choosing = false
    @State private var backups: [URL] = []
    @State private var file: SharedFile?
    @State private var restoring: URL?

    var body: some View {
        Form {
            Section {
                LabeledContent("Stories and drafts", value: Format.bytes(app.library.size(of: "Projects")))
                LabeledContent("Backups", value: Format.bytes(app.library.size(of: "Backups")))
                LabeledContent("Recently deleted", value: Format.bytes(app.library.size(of: "Trash")))
            } header: { Text("On this iPhone") } footer: { Text("Your stories live inside Undertone. Deleting the app deletes them, so keep a backup somewhere else.") }
            .listRowBackground(palette.raisedColor)

            Section {
                if let name = app.settings.backupFolderName {
                    LabeledContent("Folder", value: name)
                    Button("Back up now") { app.backUpNow() }
                    Button("Choose another folder") { choosing = true }
                    Button("Stop copying backups", role: .destructive) { app.settings.backupBookmark = nil; app.settings.backupFolderName = nil }
                } else { Button("Choose a folder") { choosing = true } }
            } header: { Text("Copy backups to iCloud Drive") } footer: { Text("Off until you choose a folder. Pick one in iCloud Drive and Undertone puts a full backup there once a day. This is a backup, not live syncing: nothing is read back unless you restore it.") }
            .listRowBackground(palette.raisedColor)

            Section {
                if backups.isEmpty { Text("The first backup is made when you leave the app.").foregroundStyle(palette.quietColor) }
                ForEach(backups, id: \.self) { b in
                    Menu {
                        Button { restoring = b } label: { Label("Restore as copies", systemImage: "arrow.counterclockwise") }
                        Button { file = SharedFile(url: b) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    } label: { Text(b.deletingPathExtension().lastPathComponent).foregroundStyle(palette.textColor) }
                }
            } header: { Text("Automatic daily backups") } footer: { Text("The last seven days. Also in the Files app, under On My iPhone, Undertone.") }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Storage and backups")
        .onAppear { backups = app.library.backups() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { app.setBackupFolder(u) } }
        .sheet(item: $file) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible) {
            Button("Restore") { if let r = restoring { app.importFile(r) }; restoring = nil }
        } message: { Text("Stories you still have are restored beside the current ones. Nothing is overwritten.") }
    }
}

private struct PrivacyView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var confirm = false
    @State private var file: SharedFile?
    var body: some View {
        Form {
            Section {
                Text("Undertone has no account, no analytics and no advertising. Your stories are stored on this iPhone and are never sent to us or anyone else.")
                Text("The AI tools, spelling, and voice tracking all run on the device.")
                Text("The microphone is used only while voice tracking is on. Audio is turned into words, compared with your script and forgotten.")
                Text(LocalModelStore.isSupported ? "The internet is used only when you download an optional AI model, or when iOS fetches its speech model." : "The internet is used only if iOS needs to fetch its speech model the first time you use voice tracking.")
            } header: { Text("What leaves this iPhone") }
            .listRowBackground(palette.raisedColor)
            Section {
                Button("Export everything") {
                    app.session?.flush(wait: true)
                    do { file = SharedFile(url: try Exporter.save(BackupArchive.export(app.library.list().projects.map(\.id), from: app.library), name: "Undertone everything", ext: "undertone")) } catch { app.message = error.localizedDescription }
                }
                Button("Erase everything", role: .destructive) { confirm = true }
            } footer: { Text("A backup is an ordinary ZIP file with your chapters as plain text inside.") }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Privacy and your data")
        .sheet(item: $file) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("Erase every story, draft, idea and backup on this iPhone?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) { app.eraseEverything(); Haptic.warning() }
        } message: { Text("This can’t be undone. Backups you copied to other places are not touched.") }
    }
}

private struct KeysView: View {
    @Environment(\.palette) private var palette
    private let writing = [("⌘F", "Find in chapter"), ("⇧⌘F", "Search story"), ("⌘S", "Save a draft"), ("⌘O", "Chapters"), ("⌘]  ⌘[", "Next, previous chapter"), ("⇧⌘N", "New chapter"), ("⌘E", "Writing tools"), ("⇧⌘↩", "Focus mode"), ("⌘R", "Read aloud")]
    private let reading = [("Space, Return", "Pause or resume"), ("↓, Page Down", "Next paragraph"), ("↑, Page Up", "Previous paragraph"), ("→  ←", "Faster, slower"), ("B", "Bookmark"), ("H", "Show or hide controls"), ("⌘R", "Restart"), ("Esc", "Close")]
    var body: some View {
        Form {
            Section("Writing") { ForEach(writing, id: \.0) { LabeledContent($0.1, value: $0.0) } }.listRowBackground(palette.raisedColor)
            Section { ForEach(reading, id: \.0) { LabeledContent($0.1, value: $0.0) } } header: { Text("Reading aloud") } footer: { Text("Bluetooth page turners and presentation remotes that act as a keyboard work too. Remotes that only press the volume button can’t control apps on iPhone.") }
                .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Keyboard and remote")
    }
}
