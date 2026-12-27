import SwiftUI
import UIKit
import UndertoneCore

/// Drives the teleprompter. The canvas asks it for the time on every frame; the controls read the
/// slower-changing values below, so they don't redraw 120 times a second.
@Observable @MainActor
final class PrompterEngine {
    enum Phase: Equatable { case ready, countdown(Int), running, waiting, paused, finished }

    @ObservationIgnored private(set) var clock: ReadingClock
    @ObservationIgnored private var follower: VoiceFollower
    let script: ReadingScript
    private(set) var phase: Phase = .ready
    private(set) var remaining = 0
    private(set) var percent = 0
    private(set) var voiceOn = false
    private(set) var voiceProblem: String?
    private(set) var voiceStarting = false

    @ObservationIgnored var settings: PrompterSettings { didSet { clock.speed = settings.speed; follower.sensitivity = settings.sensitivity } }
    @ObservationIgnored private let listener = VoiceListener()
    @ObservationIgnored private var lastHeard = Date.distantPast
    @ObservationIgnored private var voiceTask: Task<Void, Never>?

    init(script: ReadingScript, start: Int, settings: PrompterSettings) {
        self.script = script
        self.settings = settings
        clock = ReadingClock(script: script, startWord: start)
        clock.speed = settings.speed
        follower = VoiceFollower(script: script, start: start, sensitivity: settings.sensitivity)
        publish()
    }

    var isMoving: Bool { phase == .running || phase == .waiting }
    var currentWord: Int { clock.word }

    // MARK: Controls

    func toggle() {
        switch clock.phase {
        case .ready: start()
        case .countdown, .running: clock.pause()
        case .paused: follower.jump(to: clock.word); clock.resume()
        case .finished: clock.restart(); follower.jump(to: 0); start()
        }
        Haptic.soft()
        publish()
    }

    func start() {
        clock.start(countdown: settings.countdownOn ? settings.countdown : 0)
        follower.jump(to: clock.word)
        publish()
    }
    func pause() { clock.pause(); publish() }
    func restart() { clock.restart(); follower.jump(to: 0); Haptic.tap(); publish() }
    func next() { clock.nextParagraph(); moved() }
    func previous() { clock.previousParagraph(); moved() }
    func seek(_ word: Int) { clock.seek(word: word); moved(haptic: false) }

    private func moved(haptic: Bool = true) {
        follower.jump(to: clock.word)
        lastHeard = Date()
        if haptic { Haptic.tap() }
        publish()
    }

    // MARK: Frame

    func tick(_ dt: Double) {
        if voiceOn, clock.phase == .running {
            // The voice leads. The script waits when the speaker stops.
            clock.follow(word: follower.position, dt: dt)
        } else {
            clock.tick(dt)
        }
        publish()
    }

    private func publish() {
        let p: Phase
        switch clock.phase {
        case .ready: p = .ready
        case .countdown(let s): p = .countdown(Int(s.rounded(.up)))
        case .running: p = voiceOn && Date().timeIntervalSince(lastHeard) > settings.pauseAfter ? .waiting : .running
        case .paused: p = .paused
        case .finished: p = .finished
        }
        if p != phase { phase = p }
        let r = Int(clock.remaining.rounded(.up)), n = Int(clock.progress * 100)
        if r != remaining { remaining = r }
        if n != percent { percent = n }
    }

    // MARK: Voice

    func setVoice(_ on: Bool) {
        voiceTask?.cancel()
        voiceProblem = nil
        guard on else {
            voiceOn = false
            voiceStarting = false
            Task { await listener.stop() }
            return
        }
        voiceStarting = true
        let sample = script.paragraphs.prefix(12).map(\.text).joined(separator: " ")
        voiceTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.listener.start(language: Language.detect(sample)) { [weak self] heard in
                    guard let self, self.voiceOn else { return }
                    self.lastHeard = Date()
                    if self.clock.phase == .running { self.follower.hear(heard) }
                } failed: { [weak self] why in
                    self?.voiceOn = false
                    self?.voiceProblem = why
                }
                guard !Task.isCancelled else { await self.listener.stop(); return }
                self.follower.jump(to: self.clock.word)
                self.lastHeard = Date()
                self.voiceOn = true
            } catch {
                if !Task.isCancelled { self.voiceProblem = error.localizedDescription }
            }
            self.voiceStarting = false
        }
    }

    func shutDown(handOver: Bool = false) {
        clock.pause()
        voiceTask?.cancel()
        voiceOn = false
        Task { await listener.stop(handOver: handOver) }
    }
}
