import AudioToolbox
import UIKit

/// Sound and haptic cues. Main-actor by default like the engine that calls it.
protocol CountdownFeedback {
    func countdownTick(_ remaining: Int)
    func shootStarted()
    func shotCaptured(_ number: Int)
    func shootFinished()
}

/// System sounds respect the silent switch and need no bundled assets. The per-shot
/// shutter sound is AVFoundation's own and cannot be suppressed, so nothing extra plays
/// on capture.
final class SystemCountdownFeedback: CountdownFeedback {
    var soundsEnabled: () -> Bool
    var hapticsEnabled: () -> Bool

    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let notification = UINotificationFeedbackGenerator()

    init(soundsEnabled: @escaping () -> Bool = { true }, hapticsEnabled: @escaping () -> Bool = { true }) {
        self.soundsEnabled = soundsEnabled
        self.hapticsEnabled = hapticsEnabled
    }

    func countdownTick(_ remaining: Int) {
        if soundsEnabled() { AudioServicesPlaySystemSound(1057) }   // short tick
        if hapticsEnabled() { impact.impactOccurred(intensity: remaining == 1 ? 1.0 : 0.6) }
    }

    func shootStarted() {
        if soundsEnabled() { AudioServicesPlaySystemSound(1054) }   // begin tone
        if hapticsEnabled() { notification.notificationOccurred(.success) }
    }

    func shotCaptured(_ number: Int) {
        if hapticsEnabled() { impact.impactOccurred(intensity: 0.4) }
    }

    func shootFinished() {
        if soundsEnabled() { AudioServicesPlaySystemSound(1055) }
        if hapticsEnabled() { notification.notificationOccurred(.success) }
    }
}
