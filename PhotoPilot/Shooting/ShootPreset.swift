import Foundation

/// Lightweight modes that just fill in delay / interval / shots. Editing any value
/// makes the shoot "Custom". Solo / Couple / Group come later as shoot modes.
nonisolated enum ShootPreset: String, CaseIterable, Identifiable, Sendable {
    case quick, outfit, travel, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: "Quick"
        case .outfit: "Outfit"
        case .travel: "Travel"
        case .custom: "Custom"
        }
    }

    var configuration: ShootConfiguration? {
        switch self {
        case .quick: ShootConfiguration(startDelay: .seconds(3), interval: .milliseconds(500), shotCount: 25)
        case .outfit: ShootConfiguration(startDelay: .seconds(10), interval: .seconds(1), shotCount: 50)
        case .travel: ShootConfiguration(startDelay: .seconds(10), interval: .seconds(2), shotCount: 25)
        case .custom: nil
        }
    }

    static func matching(_ configuration: ShootConfiguration) -> ShootPreset {
        allCases.first { $0.configuration == configuration } ?? .custom
    }
}

/// The three values the user tunes, for the per-parameter sheets.
nonisolated enum ShootParameter: String, Identifiable, Sendable {
    case delay, interval, shots

    var id: String { rawValue }

    var title: String {
        switch self {
        case .delay: "Delay"
        case .interval: "Interval"
        case .shots: "Shots"
        }
    }

    var footer: String {
        switch self {
        case .delay: "Time to get into position after you press Start."
        case .interval: "Time from one photo to the next. Very short intervals depend on what the camera and storage can sustain."
        case .shots: "How many photos to take before the shoot ends on its own. Unlimited keeps going until you tap Stop."
        }
    }
}

nonisolated extension ShootConfiguration {
    func value(for parameter: ShootParameter) -> String {
        switch parameter {
        case .delay: startDelay == .zero ? "Off" : startDelay.compactLabel
        case .interval: interval == .zero ? "Fast" : interval.compactLabel
        case .shots: shotCount.map(String.init) ?? "∞"
        }
    }

    /// Accessibility-friendly value ("3 seconds", "Unlimited").
    func spokenValue(for parameter: ShootParameter) -> String {
        switch parameter {
        case .delay: startDelay == .zero ? "Off" : "\(startDelay.shortLabel)"
        case .interval: interval == .zero ? "Fastest" : "every \(interval.shortLabel)"
        case .shots: shotCount.map { "\($0) photos" } ?? "Unlimited"
        }
    }
}

nonisolated extension Duration {
    /// "3s", "0.5s" — for the compact camera controls.
    var compactLabel: String {
        let seconds = totalSeconds
        let digits = seconds.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
        return seconds.formatted(.number.precision(.fractionLength(digits))) + "s"
    }
}
