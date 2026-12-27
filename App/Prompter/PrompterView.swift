import SwiftUI
import UIKit
import UndertoneCore

/// The reading and recording screen.
struct PrompterView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var engine: PrompterEngine?
    @State private var controls = true
    @State private var showSettings = false
    @State private var whole = false
    @State private var pinchBase: Double?
    @State private var hint: String?
    private let startAt: Int

    init(session: ProjectSession, startAt: Int) { self.session = session; self.startAt = startAt }

    private var settings: PrompterSettings { app.settings.prompter }
    private var ink: Color { settings.background == .black ? Color(uiColor: UIColor(hex: 0xF4F4EF)) : palette.textColor }

    var body: some View {
        ZStack {
            (settings.background == .black ? Color.black : palette.pageColor).ignoresSafeArea()
            if let engine, engine.script.wordCount > 0 {
                PrompterSurface(engine: engine, look: PrompterLook(settings, palette), mirrored: settings.mirrored,
                                onKey: key, onTap: { engine.toggle() }, onPinch: pinch)
                    .ignoresSafeArea()
                if case .countdown(let n) = engine.phase { countdown(n) }
                overlay(engine)
            } else if engine != nil {
                ContentUnavailableView("Nothing to read yet", systemImage: "text.page", description: Text("Write something in this chapter first."))
                VStack { HStack { Spacer(); close }; Spacer() }.padding()
            }
        }
        .foregroundStyle(ink)
        .tint(settings.background == .black ? Color(uiColor: Palette.ink.accent) : palette.accentColor)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if engine == nil { rebuild(from: startingWord()) }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            engine?.shutDown()
        }
        .onChange(of: settings) { old, new in
            engine?.settings = new
            if old.useNarration != new.useNarration || old.showMarkers != new.showMarkers { rebuild(from: nil) }
            if old.voice != new.voice { engine?.setVoice(new.voice) }
        }
        .onChange(of: whole) { rebuild(from: nil) }
        .onChange(of: session.pace) { rebuild(from: nil) }
        .onChange(of: scenePhase) { _, p in if p != .active { engine?.pause() } }
        .task(id: engine?.isMoving) {
            // Controls fade shortly after reading starts and return on pause.
            guard engine?.isMoving == true else { withAnimation { controls = true }; return }
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled, !showSettings { withAnimation(.easeOut(duration: 0.6)) { controls = false } }
        }
        .sheet(isPresented: $showSettings) { PrompterSettingsView(session: session, whole: $whole).themed() }
    }

    // MARK: Script

    private func startingWord() -> Int? {
        // Start where the cursor is, unless it's at the end.
        let text = session.text(session.current)
        guard startAt > 0, startAt < text.utf16Count - 40 else { return nil }
        return TextScan.words(text.slice(0..<startAt)).count
    }

    private func rebuild(from word: Int?) {
        let old = engine
        let share = old.map { $0.script.wordCount > 0 ? Double($0.currentWord) / Double($0.script.wordCount) : 0 } ?? 0
        let script = session.script(whole: whole, narration: settings.useNarration, pace: session.pace, showMarkers: settings.showMarkers)
        old?.shutDown(handOver: settings.voice)
        let e = PrompterEngine(script: script, start: word ?? Int(share * Double(script.wordCount)), settings: settings)
        engine = e
        if settings.voice { e.setVoice(true) }
    }

    // MARK: Overlays

    private func countdown(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 150, weight: .light, design: .serif))
            .contentTransition(.numericText(countsDown: true))
            .animation(.easeInOut(duration: 0.3), value: n)
            .frame(width: 240, height: 240)
            .background(.black.opacity(0.55), in: Circle())
            .foregroundStyle(.white)
            .allowsHitTesting(false)
            .accessibilityLabel("Starting in \(n)")
    }

    private var close: some View {
        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle()) }
            .accessibilityLabel("Close")
    }

    private func overlay(_ e: PrompterEngine) -> some View {
        VStack {
            if controls {
                HStack(alignment: .top) {
                    close
                    Spacer()
                    VStack(spacing: 2) {
                        Text(Format.clock(Double(e.remaining))).font(.title3.weight(.medium)).monospacedDigit()
                        Text(status(e)).font(.caption).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button { e.pause(); showSettings = true } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold)).frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle()) }
                        .accessibilityLabel("Reading settings")
                }
                .transition(.opacity)
            }
            Spacer()
            if let hint { Text(hint).font(.headline).monospacedDigit().padding(.horizontal, 18).padding(.vertical, 10).background(.ultraThinMaterial, in: Capsule()).transition(.opacity) }
            if controls { transport(e).transition(.opacity) }
            else if settings.keepSpeedButtons { speedButtons(e).opacity(0.35) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func status(_ e: PrompterEngine) -> String {
        if e.voiceStarting { return "Preparing voice tracking" }
        if let p = e.voiceProblem { return p }
        switch e.phase {
        case .waiting: return "Waiting for you"
        case .finished: return "Finished"
        default: return e.voiceOn ? "Following your voice, \(e.percent)%" : "\(Int((session.pace * settings.speed).rounded())) words a minute, \(e.percent)%"
        }
    }

    private func transport(_ e: PrompterEngine) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 22) {
                round("backward.end.alt", "Previous paragraph", 60) { e.previous() }
                round(e.isMoving ? "pause.fill" : e.phase == .finished ? "arrow.counterclockwise" : "play.fill", e.isMoving ? "Pause" : "Start reading", 84) { e.toggle() }
                round("forward.end.alt", "Next paragraph", 60) { e.next() }
            }
            HStack(spacing: 10) {
                small("arrow.counterclockwise", "Restart") { e.restart() }
                small("bookmark", "Bookmark here") { bookmark() }
                small(settings.voice ? "mic.fill" : "mic.slash", settings.voice ? "Turn voice tracking off" : "Turn voice tracking on") { app.settings.prompter.voice.toggle() }
                small("eye.slash", "Hide controls") { withAnimation { controls = false } }
            }
            if !settings.voice { speedButtons(e) }
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
        .frame(maxWidth: 420)
    }

    private func speedButtons(_ e: PrompterEngine) -> some View {
        HStack(spacing: 18) {
            round("minus", "Slower", 54) { speed(-0.05) }
            Text("\(Int((settings.speed * 100).rounded()))%").font(.headline).monospacedDigit().frame(width: 64)
            round("plus", "Faster", 54) { speed(0.05) }
        }
    }

    private func round(_ icon: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.36, weight: .semibold)).frame(width: size, height: size)
                .background(ink.opacity(0.14), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func small(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 17)).frame(width: 52, height: 46).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    // MARK: Actions

    private func speed(_ by: Double) {
        app.settings.prompter.speed = min(2.5, max(0.4, ((settings.speed + by) * 20).rounded() / 20))
        Haptic.tap()
        flash("\(Int((app.settings.prompter.speed * 100).rounded()))%")
    }

    private func flash(_ s: String) {
        withAnimation { hint = s }
        Task { try? await Task.sleep(for: .seconds(1.2)); if hint == s { withAnimation { hint = nil } } }
    }

    private func pinch(_ scale: CGFloat, _ ended: Bool) {
        let base = pinchBase ?? settings.size
        pinchBase = ended ? nil : base
        let size = min(90, max(20, (base * scale).rounded()))
        if size != settings.size { app.settings.prompter.size = size }
    }

    private func key(_ k: PrompterCanvas.Key) {
        guard let e = engine else { return }
        switch k {
        case .toggle: e.toggle()
        case .next: e.next()
        case .previous: e.previous()
        case .faster: speed(0.05)
        case .slower: speed(-0.05)
        case .bookmark: bookmark()
        case .restart: e.restart()
        case .controls: withAnimation { controls.toggle() }
        case .close: dismiss()
        }
    }

    private func bookmark() {
        guard let e = engine, e.script.wordCount > 0 else { return }
        let word = e.currentWord
        let id = e.script.paragraphs[e.script.paragraph(ofWord: word)].sectionID ?? session.current
        let expected = word - (e.script.firstWord(ofSection: id) ?? 0)
        let place = e.script.passage(at: word, in: session.text(id), expected: expected)
        session.updateSection(id) { $0.annotations.append(Annotation(kind: .bookmark, range: place.range, quote: place.quote)) }
        Haptic.success()
        flash("Bookmarked")
    }
}

struct PrompterSettingsView: View {
    let session: ProjectSession
    @Binding var whole: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { PrompterForm(session: session, whole: $whole).toolbar { Button("Done") { dismiss() } } }
            .presentationDetents([.medium, .large])
    }
}

struct PrompterForm: View {
    let session: ProjectSession?
    @Binding var whole: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var app = app
        Form {
            Section {
                Picker("Reveal", selection: $app.settings.prompter.mode) { ForEach(RevealMode.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                Text(app.settings.prompter.mode.detail).font(.footnote).foregroundStyle(palette.quietColor)
                if app.settings.prompter.mode != .scroll {
                    LabeledSlider("Show text early by", value: $app.settings.prompter.lead, in: 0...4, step: 0.1) { "\($0.formatted(.number.precision(.fractionLength(1)))) sec" }
                }
                Picker("Text kept behind you", selection: $app.settings.prompter.linesKept) {
                    Text("None").tag(-1)
                    ForEach(1...8, id: \.self) { Text($0 == 1 ? "1 line" : "\($0) lines").tag($0) }
                    Text("Whole paragraph").tag(0)
                }
            }
            .listRowBackground(palette.raisedColor)

            if let session, session.project.sections.count > 1 || session.project.sections.contains(where: \.hasNarration) {
                Section("Read") {
                    if session.project.sections.count > 1 { Picker("Read", selection: $whole) { Text("This chapter").tag(false); Text("Whole story").tag(true) }.pickerStyle(.segmented) }
                    Toggle("Use narration text when there is one", isOn: $app.settings.prompter.useNarration)
                }
                .listRowBackground(palette.raisedColor)
            }

            Section("Pace") {
                if let session { LabeledSlider("Speaking pace", value: Binding(get: { session.pace }, set: { v in session.update { $0.settings.speakingPace = v } }), in: 80...220, step: 5) { "\(Int($0)) words a minute" } }
                else { LabeledSlider("Speaking pace", value: $app.settings.pace, in: 80...220, step: 5) { "\(Int($0)) words a minute" } }
                LabeledSlider("Speed", value: $app.settings.prompter.speed, in: 0.4...2.5, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                Toggle("Countdown", isOn: $app.settings.prompter.countdownOn)
                if app.settings.prompter.countdownOn { LabeledSlider("Countdown length", value: $app.settings.prompter.countdown, in: 1...15, step: 1) { "\(Int($0)) sec" } }
            }
            .listRowBackground(palette.raisedColor)

            Section("Text") {
                Picker("Typeface", selection: $app.settings.prompter.font) { ForEach(WritingFont.allCases) { Text($0.label).tag($0) } }
                LabeledSlider("Size", value: $app.settings.prompter.size, in: 20...90, step: 1) { "\(Int($0)) pt" }
                LabeledSlider("Line spacing", value: $app.settings.prompter.lineSpacing, in: 1.1...2.2, step: 0.05) { $0.formatted(.number.precision(.fractionLength(2))) }
                LabeledSlider("Reading line", value: $app.settings.prompter.anchor, in: 0.15...0.7, step: 0.01) { "\(Int($0 * 100))% down the screen" }
                Picker("Background", selection: $app.settings.prompter.background) { ForEach(PrompterBackground.allCases) { Text($0.label).tag($0) } }
                Toggle("Underline the current word", isOn: $app.settings.prompter.highlightWord)
                Toggle("Show narration markers", isOn: $app.settings.prompter.showMarkers)
                Toggle("Mirror for teleprompter glass", isOn: $app.settings.prompter.mirrored)
                Toggle("Keep speed buttons visible", isOn: $app.settings.prompter.keepSpeedButtons)
            }
            .listRowBackground(palette.raisedColor)

            Section {
                Toggle("Follow my voice", isOn: $app.settings.prompter.voice)
                if app.settings.prompter.voice {
                    LabeledSlider("Sensitivity", value: $app.settings.prompter.sensitivity, in: 0...1, step: 0.05) { $0 < 0.35 ? "Careful" : $0 > 0.65 ? "Eager" : "Balanced" }
                    LabeledSlider("Counts as a pause after", value: $app.settings.prompter.pauseAfter, in: 0.5...5, step: 0.5) { "\($0.formatted(.number.precision(.fractionLength(1)))) sec" }
                }
            } header: { Text("Voice tracking") } footer: {
                Text("Your iPhone listens and moves the script as you speak. Speech is recognised on the device and never recorded or sent. The first time, iOS may download its speech model. You can always drag the text, or switch this off while reading.")
            }
            .listRowBackground(palette.raisedColor)
        }
        .pageBackground(palette)
        .navigationTitle("Reading")
        .navigationBarTitleDisplayMode(.inline)
    }
}
