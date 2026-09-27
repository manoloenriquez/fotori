import Foundation
import Synchronization

/// Deterministic clock for engine tests. Time only moves through `advance(by:)`, which
/// fires every sleeper whose deadline has passed, in deadline order.
nonisolated final class ManualClock: Clock, Sendable {
    struct Instant: InstantProtocol, Sendable {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        /// Cancellations that arrived before the sleeper registered its continuation.
        var cancelledBeforeRegistration: Set<UUID> = []
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    var pendingSleeps: Int { state.withLock { $0.sleepers.count } }
    var pendingDeadlines: [Duration] { state.withLock { s in s.sleepers.map { $0.deadline.offset - s.now.offset }.sorted() } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        enum Outcome { case fireNow, cancelled, parked }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome = state.withLock { s -> Outcome in
                    if s.cancelledBeforeRegistration.remove(id) != nil { return .cancelled }
                    if deadline <= s.now { return .fireNow }
                    s.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .parked
                }
                switch outcome {
                case .fireNow: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .parked: break
                }
            }
        } onCancel: {
            // The handler can run before the body registers the sleeper; remember it.
            let removed = state.withLock { s -> Sleeper? in
                guard let index = s.sleepers.firstIndex(where: { $0.id == id }) else {
                    s.cancelledBeforeRegistration.insert(id)
                    return nil
                }
                return s.sleepers.remove(at: index)
            }
            removed?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { s -> [Sleeper] in
            s.now = s.now.advanced(by: duration)
            let now = s.now
            let due = s.sleepers.filter { $0.deadline <= now }.sorted { $0.deadline < $1.deadline }
            s.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }

    /// Waits (real time, up to `timeout`) until at least `count` tasks are parked in `sleep`.
    /// The anti-flake primitive: `start()` returns before the engine reaches its first sleep.
    func waitForSleepers(_ count: Int = 1, timeout: Duration = .seconds(5)) async {
        let deadline = ContinuousClock.now + timeout
        while pendingSleeps < count, ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
}

/// Waits (real time, up to `timeout`) until `condition` holds. Real sleeps let background
/// file saves and actor hops complete; the engine's own timing still runs on `ManualClock`.
@MainActor
func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(1))
    }
}

/// Lets in-flight work settle for a short real-time window (used to assert that nothing else happens).
func settle(_ duration: Duration = .milliseconds(150)) async {
    try? await Task.sleep(for: duration)
}
