import SwiftUI
import UndertoneCore

/// Three short pages, skippable at any point.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var page = 0

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            HStack { Spacer(); Button("Skip") { finish() }.padding() }
            TabView(selection: $page) {
                card("Write", "A quiet page that saves every few words and keeps your earlier drafts.") { UndertoneMark(height: 110) }.tag(0)
                card("Edit", "Checks and AI edits run on this iPhone. You see every change before it touches your story.") {
                    VStack(alignment: .leading, spacing: 10) {
                        (Text("The night was ") + Text("very, very").strikethrough().foregroundStyle(palette.removedColor) + Text(" ") + Text("perfectly").foregroundStyle(palette.addedColor) + Text(" still."))
                            .font(.system(.title, design: .serif))
                    }
                }.tag(1)
                card("Read it aloud", "A teleprompter that keeps your pace, or follows your voice.") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Hey. You came back.").opacity(0.3)
                        Text("I kept the lamp on.")
                        Text("Sit down for a minute.").opacity(0.75)
                    }
                    .font(.system(size: 30, weight: .medium))
                }.tag(2)
                VStack(alignment: .leading, spacing: 20) {
                    Spacer()
                    Text("Choose your light").font(.system(.largeTitle, design: .serif))
                    ForEach(ThemeChoice.allCases) { t in
                        Button { app.settings.theme = t; Haptic.tap() } label: {
                            HStack { Text(t.label).font(.title3); Spacer(); if app.settings.theme == t { Image(systemName: "checkmark") } }
                                .padding(.horizontal, 18).frame(minHeight: 54).background(palette.raisedColor, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(app.settings.theme == t ? .isSelected : [])
                    }
                    Spacer()
                }
                .padding(.horizontal, 28)
                .tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            Button { if page < 3 { withAnimation { page += 1 } } else { finish() } } label: { Text(page < 3 ? "Next" : "Start writing").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButton())
                .padding(.horizontal, 28).padding(.bottom, 20)
        }
        .background(palette.pageColor.ignoresSafeArea())
    }

    private func card<V: View>(_ title: String, _ text: String, @ViewBuilder art: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            art().frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
            Text(title).font(.system(.largeTitle, design: .serif))
            Text(text).font(.title3).foregroundStyle(palette.quietColor).lineSpacing(3)
            Spacer()
        }
        .padding(.horizontal, 28)
    }

    private func finish() { withAnimation { app.settings.onboarded = true } }
}
