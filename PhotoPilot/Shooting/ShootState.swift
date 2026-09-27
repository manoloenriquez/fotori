import Foundation

nonisolated struct ShotProgress: Sendable, Equatable {
    let sessionID: UUID
    let startedAt: Date
    /// Successful captures handed to the save pipeline (a failed save subtracts one).
    var captured = 0
    var failed = 0
    /// `nil` = unlimited.
    var target: Int?
    /// The last cycle could not honour the interval: capture latency or disk writes were
    /// slower than the configured interval.
    var limitedByDevice = false

    var isComplete: Bool {
        guard let target else { return false }
        return captured >= target
    }
}

nonisolated enum PauseReason: Sendable, Equatable {
    case cameraInterrupted(String)
}

nonisolated struct ShootSummary: Sendable, Equatable {
    enum EndReason: Sendable, Equatable {
        case countReached
        case stoppedByUser
        case backgrounded
        case tooManyFailures
        case storageFull
        case sessionDeleted
    }

    /// `nil` when nothing was captured (the empty session is removed).
    let sessionID: UUID?
    let captured: Int
    let failed: Int
    let elapsed: Duration
    let endReason: EndReason
}

/// Explicit state so the UI, tests, and a future Watch remote all read the same thing.
nonisolated enum ShootState: Sendable, Equatable {
    case idle
    case countdown(remaining: Int)
    case shooting(ShotProgress)
    case paused(ShotProgress, reason: PauseReason)
    /// Stop accepted; the in-flight capture and pending saves are draining.
    case finishing(ShotProgress)
    case finished(ShootSummary)

    var canStart: Bool {
        switch self {
        case .idle, .finished: true
        default: false
        }
    }

    var isActive: Bool {
        switch self {
        case .countdown, .shooting, .paused, .finishing: true
        case .idle, .finished: false
        }
    }

    var progress: ShotProgress? {
        switch self {
        case .shooting(let p), .paused(let p, _), .finishing(let p): p
        default: nil
        }
    }
}

nonisolated enum ShootStartError: Error, Equatable, Sendable {
    case busy
    case insufficientStorage(requiredBytes: Int64, availableBytes: Int64)
}

extension ShootStartError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .busy:
            "A shoot is already running."
        case .insufficientStorage(let required, let available):
            "Not enough free space. This shoot needs about \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)) and \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) is available."
        }
    }
}
