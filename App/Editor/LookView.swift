import SwiftUI
import UndertoneCore

/// Typeface, size, spacing and theme, with a live sample.
struct LookView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { LookForm().toolbar { Button("Done") { dismiss() } } }
            .presentationDetents([.medium, .large])
    }
}

struct LookForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var app = app
        Form {
            Section {
                Text("The kettle clicked off, and for a moment the house was quiet enough to hear the snow.")
                    .font(.system(size: app.settings.editor.size, design: app.settings.editor.font.design))
                    .lineSpacing(app.settings.editor.size * (app.settings.editor.lineSpacing - 1.2))
                    .padding(.vertical, 8)
                    .listRowBackground(palette.pageColor)
            }
            Section("Theme") {
                Picker("Theme", selection: $app.settings.theme) {
                    ForEach(ThemeChoice.allCases) { Text($0.label).tag($0) }
                }
            }
            Section("Text") {
                Picker("Typeface", selection: $app.settings.editor.font) { ForEach(WritingFont.allCases) { Text($0.label).tag($0) } }
                LabeledSlider("Size", value: $app.settings.editor.size, in: 14...34, step: 1) { "\(Int($0)) pt" }
                LabeledSlider("Line spacing", value: $app.settings.editor.lineSpacing, in: 1.1...2.2, step: 0.05) { $0.formatted(.number.precision(.fractionLength(2))) }
                LabeledSlider("Paragraph spacing", value: $app.settings.editor.paragraphSpacing, in: 0...1.6, step: 0.1) { $0.formatted(.number.precision(.fractionLength(1))) }
                LabeledSlider("Side margins", value: $app.settings.editor.margin, in: 10...60, step: 2) { "\(Int($0)) pt" }
                LabeledSlider("Widest line", value: $app.settings.editor.maxWidth, in: 320...900, step: 20) { "\(Int($0)) pt" }
            }
            Section("Typing") {
                Toggle("Underline spelling", isOn: $app.settings.editor.spellCheck)
                Toggle("Autocorrect", isOn: $app.settings.editor.autocorrect)
            }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Text and theme")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String) {
        self.title = title; _value = value; self.range = range; self.step = step; self.format = format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
        .padding(.vertical, 2)
    }
}
