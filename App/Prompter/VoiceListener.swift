import AVFoundation
import Foundation
import Speech

/// Turns the microphone into text on the phone. Audio is never saved or sent.
@MainActor
final class VoiceListener {
    enum Problem: LocalizedError {
        case noMicrophone, unsupported, noFormat
        var errorDescription: String? {
            switch self {
            case .noMicrophone: "Voice tracking needs the microphone. Allow it in Settings, under Apps, Undertone."
            case .unsupported: "On-device speech recognition doesn’t support this language on this iPhone. Timed reading still works."
            case .noFormat: "The microphone couldn’t be started. Close other apps that use it and try again."
            }
        }
    }

    private var analyzer: SpeechAnalyzer?
    private var microphone: Microphone?
    private var results: Task<Void, Never>?

    /// Asks for permission, downloads Apple's speech model for the language if it's missing, and starts.
    func start(language: String, heard: @escaping @MainActor (String) -> Void, failed: @escaping @MainActor (String) -> Void) async throws {
        await stop()
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.noMicrophone }
        guard SpeechTranscriber.isAvailable, let locale = await Self.locale(for: language) else { throw Problem.unsupported }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem.noFormat }
        try Task.checkCancellation()

        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try audio.setActive(true)

        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        results = Task {
            var final = ""
            do {
                for try await r in transcriber.results {
                    let text = String(r.text.characters)
                    if r.isFinal {
                        final = String((final + " " + text).suffix(240))
                        heard(final)
                    } else { heard(final + " " + text) }
                }
            } catch { if !Task.isCancelled { failed("Voice tracking stopped. Timed reading continues.") } }
        }
        let microphone = try Microphone(format: format, feed: feed)
        try await analyzer.start(inputSequence: input)
        try microphone.start()
        self.analyzer = analyzer
        self.microphone = microphone
    }

    /// `handOver` keeps the audio session alive when another listener is about to start.
    func stop(handOver: Bool = false) async {
        microphone?.stop()
        microphone = nil
        results?.cancel()
        results = nil
        if let a = analyzer {
            analyzer = nil
            await a.cancelAndFinishNow()
            if !handOver { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    /// The story's language, in the person's own region when that is offered.
    private static func locale(for language: String) async -> Locale? {
        let mine = Locale.preferredLanguages.first { $0.hasPrefix(language) }
        for id in [mine, language == "en" ? "en-US" : nil, language].compactMap({ $0 }) {
            if let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) { return l }
        }
        return nil
    }
}

/// Owns the audio engine. Deliberately not tied to the main actor: its tap runs on the audio thread.
private final class Microphone: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let feed: AsyncStream<AnalyzerInput>.Continuation

    init(format: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation) throws {
        self.feed = feed
        let source = engine.inputNode.outputFormat(forBus: 0)
        guard source.sampleRate > 0, let converter = AVAudioConverter(from: source, to: format) else { throw VoiceListener.Problem.noFormat }
        converter.primeMethod = .none
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: source) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / source.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var given = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
        }
        engine.prepare()
    }

    func start() throws { try engine.start() }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        feed.finish()
    }
}
