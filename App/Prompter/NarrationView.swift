import SwiftUI
import UIKit
import UndertoneCore

/// Prepares a separate narration copy of a chapter. Nothing here changes the manuscript.
struct NarrationView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var findings: [Finding] = []
    @State private var loaded = false
    @State private var tab = 0
    @State private var review: Review?
    @State private var working = false
    @State private var problem: String?
    @State private var confirmReset = false

    private var id: UUID { session.current }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $tab) { Text("Narration text").tag(0); Text("Checks (\(findings.count))").tag(1) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                if session.narrationIsStale(id) { stale }
                if tab == 0 {
                    MarkerTextView(text: $text, selection: $selection, style: EditorStyle(settings: app.settings.editor, palette: palette))
                    markerBar
                } else { checks }
            }
            .background(palette.pageColor.ignoresSafeArea())
            .overlay { if working { ProgressView().controlSize(.large).padding(30).background(palette.raisedColor, in: RoundedRectangle(cornerRadius: 18)) } }
            .navigationTitle(Format.duration(ReadingScript.estimate(text, pace: session.pace, markers: app.settings.markers)) + " aloud")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { text = NarrationCheck.addMarkers(text, pace: session.pace, options: app.settings.narration) } label: { Label("Add breaths and pauses", systemImage: "wind") }
                        Button { text = NarrationCheck.splitParagraphs(text, options: app.settings.narration) } label: { Label("Break up long paragraphs", systemImage: "text.line.first.and.arrowtriangle.forward") }
                        Button { prepareWithAI() } label: { Label("Prepare with AI", systemImage: "wand.and.sparkles") }.disabled(!app.ai.status.isReady)
                        Divider()
                        Button { text = Markers.strip(text) } label: { Label("Remove all markers", systemImage: "eraser") }
                        Button(role: .destructive) { confirmReset = true } label: { Label("Start again from the story", systemImage: "arrow.counterclockwise") }
                    } label: { Label("Prepare", systemImage: "wand.and.sparkles") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { save(); app.ai.cancel(); dismiss() } }
            }
            .navigationDestination(item: $review) { r in ReviewView(review: r) { text = $0; review = nil; save() } }
            .confirmationDialog("Replace the narration text with the current story?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Start again", role: .destructive) { text = session.text(id); session.saveNarration(text, id, fromCurrentText: true) }
            } message: { Text("Markers and narration edits in this chapter are lost. The story itself is not affected.") }
            .alert("That didn’t work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        }
        .onAppear {
            guard !loaded else { return }
            text = session.narration(id) ?? session.text(id)
            loaded = true
        }
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, loaded else { return }
            save()
            // Checks run on the clean words; markers would only confuse them.
            let t = text, pace = session.pace, o = app.settings.narration
            findings = await Task.detached { NarrationCheck.check(t, pace: pace, options: o).filter { !t.slice($0.range).hasPrefix("⟦") } }.value
        }
        .interactiveDismissDisabled(working)
    }

    private var stale: some View {
        HStack {
            Text("The story has changed since this copy was made.").font(.footnote)
            Spacer()
            Button("Start again") { confirmReset = true }.font(.footnote.weight(.semibold))
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(palette.raisedColor)
    }

    private var markerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(app.settings.markers) { m in
                    Button { insert(m) } label: { Text(m.symbol.isEmpty ? m.name : "\(m.symbol)  \(m.name)") }
                        .buttonStyle(QuietButton())
                        .disabled(m.wraps && selection.length == 0)
                        .accessibilityHint(m.wraps ? "Select a phrase first" : "")
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
    }

    private var checks: some View {
        List {
            if findings.isEmpty { Text("This chapter reads comfortably aloud.").foregroundStyle(palette.quietColor).listRowBackground(Color.clear) }
            else if findings.contains(where: { $0.replacement != nil }) {
                Button("Fix missing punctuation") {
                    review = Review(title: "Punctuation", changes: ChangeSet(original: text, findings: findings), notes: [], warnings: [], coverage: nil, passageRange: nil)
                }
                .listRowBackground(palette.raisedColor)
            }
            ForEach(findings) { f in
                Button { selection = NSRange(f.range); tab = 0 } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(f.message).font(.subheadline)
                        if !f.range.isEmpty { Text("“\(EditText.oneLine(Markers.strip(text.slice(f.range)), 140))”").font(.system(.subheadline, design: .serif)).foregroundStyle(palette.quietColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func insert(_ m: Marker) {
        let r = Markers.insert(m, in: text, at: selection.textRange)
        text = r.text
        selection = NSRange(location: r.cursor, length: 0)
        Haptic.tap()
    }

    private func save() {
        guard loaded else { return }
        // Opening the screen without changing anything doesn't create a second copy.
        if session.narration(id) == nil, text == session.text(id) { return }
        if text != session.narration(id) { session.saveNarration(text, id, fromCurrentText: session.narration(id) == nil) }
    }

    /// The model works on clean words; breaths and pauses are added again afterwards.
    private func prepareWithAI() {
        working = true
        let clean = Markers.strip(text), context = session.context()
        app.ai.run({ model, progress in try await EditRunner(model: model).run(.narration, on: clean, context: context, progress: progress) }) { r in
            working = false
            switch r {
            case .success(let e):
                var notes: [String] = []
                if clean != text { notes.append("This step removes your markers. Add them again afterwards.") }
                if !e.isComplete { notes.append("\(e.processed) of \(e.outcomes.count) parts were edited. The rest is unchanged.") }
                review = Review(title: "Prepare for reading", changes: e.changes, notes: [], warnings: e.warnings, coverage: notes.isEmpty ? nil : notes.joined(separator: " "), passageRange: nil)
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }
}

/// An editor that tints markers so they're easy to tell from the story.
struct MarkerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let style: EditorStyle

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView(usingTextLayoutManager: true)
        v.backgroundColor = .clear
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.writingToolsBehavior = .none
        v.delegate = context.coordinator
        v.accessibilityLabel = "Narration text"
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.parent = self
        v.tintColor = style.palette.accent
        v.textContainerInset = UIEdgeInsets(top: 16, left: style.settings.margin, bottom: 60, right: style.settings.margin)
        if v.text != text || context.coordinator.style != style {
            context.coordinator.style = style
            context.coordinator.busy = true
            v.attributedText = colored(text)
            v.typingAttributes = style.attributes
            context.coordinator.busy = false
        }
        let n = (v.text as NSString).length
        let wanted = NSRange(location: min(selection.location, n), length: min(selection.length, n - min(selection.location, n)))
        if v.selectedRange != wanted {
            context.coordinator.busy = true
            v.selectedRange = wanted
            context.coordinator.busy = false
            DispatchQueue.main.async { v.scrollRangeToVisible(wanted) }
        }
    }

    private func colored(_ s: String) -> NSAttributedString {
        let a = NSMutableAttributedString(string: s, attributes: style.attributes)
        for (r, _) in Markers.ranges(in: s) {
            a.addAttributes([.foregroundColor: style.palette.accent, .font: UIFont.systemFont(ofSize: style.settings.size * 0.72, weight: .medium)], range: NSRange(r))
        }
        return a
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkerTextView
        var style: EditorStyle?
        var busy = false
        init(_ p: MarkerTextView) { parent = p }
        func textViewDidChange(_ v: UITextView) { if !busy { parent.text = v.text; parent.selection = v.selectedRange } }
        func textViewDidChangeSelection(_ v: UITextView) {
            guard !busy, v.selectedRange != parent.selection else { return }
            let r = v.selectedRange
            DispatchQueue.main.async { self.parent.selection = r }
        }
    }
}
