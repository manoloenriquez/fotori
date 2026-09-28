import AVFoundation
import Foundation

/// What the person in front of the camera hears. The engine reports events; `ShootCues`
/// decides what they mean; `ShootAnnouncer` plays them. No haptics during a shoot: the phone
/// is on a tripod and vibration shakes the frame.
protocol ShootFeedback {
    func countdownStarted(seconds: Int)
    func countdownTick(_ remaining: Int)
    func shootStarted(target: Int?)
    func photoCaptured(count: Int, target: Int?, shutterSoundSuppressed: Bool)
    func shootPaused()
    func shootResumed()
    func shootFinished(_ summary: ShootSummary)
}

nonisolated enum ShootTone: String, Sendable, CaseIterable {
    case tick, go, capture, done, stopped
}

nonisolated enum ShootCue: Equatable, Sendable {
    case tone(ShootTone)
    case speech(String)
}

/// Pure rules: which cues each event produces. Few and meaningful — a 25-photo shoot says
/// "Starting in 10 seconds", "Halfway", "Five left", "Done. 25 photos." and nothing else.
nonisolated enum ShootCues {
    static func countdownStarted(seconds: Int) -> [ShootCue] {
        seconds >= 5 ? [.speech("Starting in \(seconds) seconds.")] : []
    }

    static func countdownTick(_ remaining: Int) -> [ShootCue] {
        remaining <= 3 ? [.tone(.tick)] : []
    }

    static func shootStarted() -> [ShootCue] {
        [.tone(.go)]
    }

    static func photoCaptured(count: Int, target: Int?, shutterSoundSuppressed: Bool) -> [ShootCue] {
        var cues: [ShootCue] = []
        // The tick replaces the system shutter; where iOS plays its own, add nothing.
        if shutterSoundSuppressed { cues.append(.tone(.capture)) }
        if let milestone = milestone(count: count, target: target) { cues.append(.speech(milestone)) }
        return cues
    }

    static func milestone(count: Int, target: Int?) -> String? {
        guard count > 0 else { return nil }
        guard let target else {
            return count % 25 == 0 ? "\(count) photos." : nil
        }
        if target >= 15, count == target - 5 { return "Five left." }
        if target >= 20, count == target / 2 { return "Halfway." }
        return nil
    }

    static func paused() -> [ShootCue] { [.speech("Paused.")] }
    static func resumed() -> [ShootCue] { [.speech("Resuming.")] }

    static func finished(_ summary: ShootSummary) -> [ShootCue] {
        let photos = "\(summary.captured) photo\(summary.captured == 1 ? "" : "s")"
        switch summary.endReason {
        case .countReached:
            return [.tone(.done), .speech("Done. \(photos).")]
        case .stoppedByUser:
            // Cancelled during the countdown: the user is at the phone and just tapped.
            return summary.captured == 0 ? [.tone(.stopped)] : [.tone(.done), .speech("Stopped. \(photos).")]
        case .backgrounded:
            return []   // the app is in the background; nothing would be heard
        case .storageFull:
            return [.tone(.stopped), .speech("Shoot stopped. Storage is full.")]
        case .tooManyFailures:
            return [.tone(.stopped), .speech("Shoot stopped. The camera stopped working.")]
        case .sessionDeleted:
            return [.tone(.stopped), .speech("Shoot stopped.")]
        }
    }
}

/// Plays cues through a playback audio session mixed with other audio, so they are heard
/// with the ringer switch off: the user started a hands-free shoot and cannot see the
/// phone. Voice and sounds are separate settings. Settings are read here on the main actor;
/// everything that touches audio happens on `ShootAudioOutput`'s own queue.
final class ShootAnnouncer: ShootFeedback {
    var voiceEnabled: () -> Bool
    var soundsEnabled: () -> Bool
    private let output = ShootAudioOutput()

    init(voiceEnabled: @escaping () -> Bool = { true }, soundsEnabled: @escaping () -> Bool = { true }) {
        self.voiceEnabled = voiceEnabled
        self.soundsEnabled = soundsEnabled
    }

    func countdownStarted(seconds: Int) { play(ShootCues.countdownStarted(seconds: seconds)) }
    func countdownTick(_ remaining: Int) { play(ShootCues.countdownTick(remaining)) }
    func shootStarted(target: Int?) { play(ShootCues.shootStarted()) }
    func photoCaptured(count: Int, target: Int?, shutterSoundSuppressed: Bool) {
        play(ShootCues.photoCaptured(count: count, target: target, shutterSoundSuppressed: shutterSoundSuppressed))
    }
    func shootPaused() { play(ShootCues.paused()) }
    func shootResumed() { play(ShootCues.resumed()) }
    func shootFinished(_ summary: ShootSummary) { play(ShootCues.finished(summary)) }

    private func play(_ cues: [ShootCue]) {
        let wanted = cues.filter { cue in
            switch cue {
            case .tone: soundsEnabled()
            case .speech: voiceEnabled()
            }
        }
        guard !wanted.isEmpty else { return }
        output.play(wanted)
    }
}

/// Owns the audio session, the tone players and the speech synthesizer, and touches them only
/// on its serial queue. On a device, activating the session and starting speech from the main
/// thread inside Swift concurrency logged "can lead to UI unresponsiveness" and
/// "unsafeForcedSync called from Swift Concurrent context" around every countdown.
nonisolated final class ShootAudioOutput: @unchecked Sendable {
    // All mutable state below is confined to `queue`.
    private let queue = DispatchQueue(label: "com.manoloenriquez.photopilot.shoot-audio", qos: .userInitiated)
    private let synthesizer = AVSpeechSynthesizer()
    private var players: [ShootTone: AVAudioPlayer] = [:]
    private var isSessionActive = false
    private var interruptionObserver: (any NSObjectProtocol)?

    init() {
        // iOS deactivates our session on interruptions (calls, Siri, backgrounding): note it so
        // the next cue activates it again instead of assuming it is still on.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.isSessionActive = false }
        }
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    func play(_ cues: [ShootCue]) {
        queue.async { [self] in
            activateSession()
            for cue in cues {
                switch cue {
                case .tone(let tone):
                    let player = players[tone] ?? makePlayer(tone)
                    players[tone] = player
                    player?.currentTime = 0
                    player?.play()
                case .speech(let text):
                    let utterance = AVSpeechUtterance(string: text)
                    utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.language.languageCode.map { "\($0.identifier)" } ?? "en")
                    utterance.preUtteranceDelay = 0.15
                    synthesizer.speak(utterance)
                }
            }
        }
    }

    private func activateSession() {
        guard !isSessionActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            isSessionActive = true
        } catch {
            Log.shoot.error("audio session: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func makePlayer(_ tone: ShootTone) -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(data: ToneSynth.wav(for: tone))
        player?.volume = tone == .capture ? 0.45 : 0.9
        player?.prepareToPlay()
        return player
    }
}

/// Short sine tones rendered once into in-memory WAV data. No bundled assets.
nonisolated enum ToneSynth {
    static let sampleRate = 44_100

    static func wav(for tone: ShootTone) -> Data {
        switch tone {
        case .tick: pcm([(1_000, 0.07)])
        case .go: pcm([(1_400, 0.18)])
        case .capture: pcm([(2_200, 0.025)])
        case .done: pcm([(880, 0.12), (1_320, 0.22)])
        case .stopped: pcm([(620, 0.15), (410, 0.25)])
        }
    }

    /// 16-bit mono PCM with 5 ms fades so tones never click.
    static func pcm(_ segments: [(frequency: Double, seconds: Double)]) -> Data {
        var samples: [Int16] = []
        for segment in segments {
            let count = Int(Double(sampleRate) * segment.seconds)
            let fade = max(1, Int(Double(sampleRate) * 0.005))
            for i in 0..<count {
                let envelope = min(1, Double(i) / Double(fade), Double(count - i) / Double(fade))
                let value = sin(2 * .pi * segment.frequency * Double(i) / Double(sampleRate)) * envelope * 0.6
                samples.append(Int16(value * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8)); data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for sample in samples { append(sample) }
        return data
    }
}
