import SwiftUI
import UndertoneCore

/// A proposed edit waiting for a decision.
struct Review: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let changes: ChangeSet
    /// Observations without a suggested replacement.
    let notes: [Finding]
    let warnings: [String]
    /// Says so when part of the text wasn't processed.
    let coverage: String?
    let passageRange: TextRange?
    static func == (a: Review, b: Review) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Accept or reject each change, compare the versions, then apply. Nothing changes until Apply is tapped.
struct ReviewView: View {
    let review: Review
    let apply: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var accepted: Set<Int> = []
    @State private var view = 0
    @State private var explanations: [Int: String] = [:]
    @State private var explaining: Int?

    private var changes: [Change] { review.changes.changes }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let c = review.coverage { notice(c, "exclamationmark.triangle") }
                ForEach(review.warnings.prefix(6), id: \.self) { notice($0, "person.crop.circle.badge.questionmark") }
                if changes.isEmpty, review.notes.isEmpty {
                    ContentUnavailableView("Nothing to change", systemImage: "checkmark.circle", description: Text("This check found nothing to suggest.")).padding(.top, 60)
                } else {
                    if !changes.isEmpty {
                        Picker("View", selection: $view) { Text("Changes").tag(0); Text("Marked").tag(1); Text("Original").tag(2); Text("Result").tag(3) }
                            .pickerStyle(.segmented).padding(.bottom, 16)
                    }
                    switch view {
                    case 1: page { MarkedText(changes: review.changes, accepted: accepted) }
                    case 2: page { Text(review.changes.original) }
                    case 3: page { Text(review.changes.applying(accepted)) }
                    default:
                        ForEach(changes) { row($0) }
                        if !review.notes.isEmpty {
                            Text(changes.isEmpty ? "Worth a look" : "Also worth a look").font(.headline).padding(.top, 24).padding(.bottom, 8)
                            ForEach(review.notes) { n in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(n.message).font(.subheadline)
                                    Text("“\(EditText.oneLine(review.changes.original.slice(n.range), 130))”").font(.system(.subheadline, design: .serif)).foregroundStyle(palette.quietColor)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 12)
                                .overlay(alignment: .bottom) { Rectangle().fill(palette.lineColor).frame(height: 0.5) }
                            }
                        }
                    }
                }
            }
        }
        .contentMargins(20, for: .scrollContent)
        .background(palette.pageColor.ignoresSafeArea())
        .navigationTitle(review.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if !changes.isEmpty { footer } }
        .toolbar {
            if changes.count > 1 {
                Menu("Select") {
                    Button("Accept all") { accepted = Set(changes.map(\.id)) }
                    Button("Corrections only") { accepted = Set(changes.filter { $0.nature == .correction }.map(\.id)) }
                    Button("Reject all") { accepted = [] }
                }
            }
        }
        .onAppear { if accepted.isEmpty { accepted = Set(changes.map(\.id)) } }
    }

    private func page<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content().font(.system(.body, design: .serif)).lineSpacing(5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func notice(_ s: String, _ icon: String) -> some View {
        Label(s, systemImage: icon).font(.subheadline).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raisedColor, in: RoundedRectangle(cornerRadius: 12)).padding(.bottom, 10)
    }

    private func row(_ c: Change) -> some View {
        let on = accepted.contains(c.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.nature == .correction ? "Correction" : "Suggestion").font(.caption.weight(.semibold))
                    .foregroundStyle(c.nature == .correction ? palette.accentColor : palette.quietColor)
                Spacer()
                Button { toggle(c.id) } label: { Label(on ? "Accepted" : "Rejected", systemImage: on ? "checkmark.circle.fill" : "circle").font(.subheadline) }
                    .frame(minHeight: 44)
                    .accessibilityHint("Tap to change")
            }
            Text(context(c)).font(.system(.body, design: .serif)).lineSpacing(4).opacity(on ? 1 : 0.5)
            Text(explanations[c.id] ?? c.reason).font(.footnote).foregroundStyle(palette.quietColor)
            if c.nature == .creative, explanations[c.id] == nil, !c.old.isEmpty, app.ai.status.isReady {
                Button { explain(c) } label: { if explaining == c.id { ProgressView() } else { Text("Why this change?") } }.font(.footnote.weight(.medium)).disabled(explaining != nil)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.lineColor).frame(height: 0.5) }
    }

    /// The change inside a little of its surroundings.
    private func context(_ c: Change) -> AttributedString {
        let t = review.changes.original
        var before = t.slice(max(0, c.range.lowerBound - 40)..<c.range.lowerBound), after = t.slice(c.range.upperBound..<(c.range.upperBound + 40))
        before = before.components(separatedBy: "\n").last ?? ""
        after = after.components(separatedBy: "\n").first ?? ""
        var a = AttributedString(before), z = AttributedString(after)
        a.foregroundColor = palette.quietColor
        z.foregroundColor = palette.quietColor
        var old = AttributedString(c.old.trimmed.isEmpty && !c.old.isEmpty ? "␣" : c.old), new = AttributedString(c.new)
        old.strikethroughStyle = Text.LineStyle.single
        old.foregroundColor = palette.removedColor
        new.foregroundColor = palette.addedColor
        return a + old + (c.old.isEmpty || c.new.isEmpty ? AttributedString() : AttributedString(" ")) + new + z
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Reject") { dismiss() }.buttonStyle(QuietButton())
            Button(accepted.count == changes.count ? (changes.count == 1 ? "Apply change" : "Apply all \(changes.count)") : "Apply \(accepted.count) of \(changes.count)") { apply(review.changes.applying(accepted)) }
                .buttonStyle(PrimaryButton())
                .disabled(accepted.isEmpty)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(palette.pageColor.opacity(0.96))
    }

    private func toggle(_ id: Int) {
        if accepted.contains(id) { accepted.remove(id) } else { accepted.insert(id) }
        Haptic.tap()
    }

    private func explain(_ c: Change) {
        explaining = c.id
        app.ai.run({ model, _ in try await EditRunner(model: model).explain(c) }) { r in
            explaining = nil
            switch r {
            case .success(let t): explanations[c.id] = t
            case .failure(let e): explanations[c.id] = "No explanation this time. \(e.localizedDescription)"
            }
        }
    }
}
