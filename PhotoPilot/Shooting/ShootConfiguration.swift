import Foundation

/// What the user picks before pressing Start. `Duration` is `Codable`, so this is stored
/// verbatim in the session manifest.
nonisolated struct ShootConfiguration: Codable, Sendable, Hashable {
    /// Countdown before the first shot. `.zero` starts immediately.
    var startDelay: Duration
    /// Target time from the start of one capture to the start of the next (so "1 s" means
    /// about one photo per second; capture latency is subtracted from the wait). `.zero` =
    /// as fast as the camera and storage allow.
    var interval: Duration
    /// `nil` = unlimited, until the user stops.
    var shotCount: Int?

    static let delayPresets: [Duration] = [.zero, .seconds(3), .seconds(5), .seconds(10)]
    static let intervalPresets: [Duration] = [.zero, .milliseconds(500), .seconds(1), .seconds(2), .seconds(3), .seconds(5)]
    static let countPresets: [Int?] = [10, 25, 50, 100, nil]

    static let customDelayRange: ClosedRange<Int> = 1...60          // seconds
    static let customIntervalRange: ClosedRange<Double> = 0.5...60  // seconds
    static let customCountRange: ClosedRange<Int> = 1...1000

    /// 10 s: enough to set the phone down, walk 3–5 m and pose. Existing users keep theirs.
    static let `default` = ShootConfiguration(startDelay: .seconds(10), interval: .seconds(1), shotCount: 25)

    /// Sub-second intervals ask the camera to prioritise speed over processing quality.
    var prioritizesSpeed: Bool { interval < .seconds(1) }

    var isUnlimited: Bool { shotCount == nil }

    /// Rough disk budget: a 12 MP HEIF is ~3–6 MB; unlimited is budgeted as 100 shots.
    var estimatedBytes: Int64 { Int64(shotCount ?? 100) * 6_000_000 }
}

nonisolated extension Duration {
    /// "0.5 s", "3 s", "Fastest" style labels for pickers and the session list.
    var shortLabel: String {
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        if seconds == 0 { return "0 s" }
        let digits = seconds.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
        return seconds.formatted(.number.precision(.fractionLength(digits))) + " s"
    }

    var totalSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
