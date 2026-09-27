import Foundation
import Synchronization
@testable import PhotoPilot

/// Wraps the real store but holds every save until released, in the order requested.
nonisolated final class GatedFileStore: PhotoFileSaving, Sendable {
    private let real = PhotoFileStore()
    private struct State {
        var waiting: [(sequence: Int, continuation: CheckedContinuation<Void, Never>)] = []
        var started: [Int] = []
    }
    private let state = Mutex(State())

    var waitingSequences: [Int] { state.withLock { $0.waiting.map(\.sequence) } }
    var startedCount: Int { state.withLock { $0.started.count } }

    func save(_ photo: CapturedPhoto, sequence: Int, in sessionDirectory: URL) async throws -> PhotoFileStore.SavedFiles {
        state.withLock { $0.started.append(sequence) }
        await withCheckedContinuation { continuation in
            state.withLock { $0.waiting.append((sequence, continuation)) }
        }
        return try await real.save(photo, sequence: sequence, in: sessionDirectory)
    }

    /// Releases the save for `sequence` (or the oldest waiting one).
    func release(sequence: Int? = nil) {
        let continuation = state.withLock { s -> CheckedContinuation<Void, Never>? in
            guard let index = sequence.map({ seq in s.waiting.firstIndex { $0.sequence == seq } }) ?? (s.waiting.isEmpty ? nil : 0) else { return nil }
            return s.waiting.remove(at: index).continuation
        }
        continuation?.resume()
    }

    func releaseAll() {
        let all = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            let list = s.waiting.map(\.continuation)
            s.waiting.removeAll()
            return list
        }
        all.forEach { $0.resume() }
    }
}

/// Fails every save with the given error (default: disk full).
nonisolated struct FailingFileStore: PhotoFileSaving {
    var error: any Error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)

    func save(_ photo: CapturedPhoto, sequence: Int, in sessionDirectory: URL) async throws -> PhotoFileStore.SavedFiles {
        throw error
    }
}
