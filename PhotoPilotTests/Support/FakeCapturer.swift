import Foundation
import Synchronization
import UIKit
@testable import PhotoPilot

nonisolated enum TestImages {
    /// A small but valid JPEG so `PhotoFileStore` can make real thumbnails.
    static func jpeg(width: Int = 96, height: Int = 72, seed: Int = 0) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            let hue = CGFloat(seed % 12) / 12
            UIColor(hue: hue, saturation: 0.6, brightness: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return image.jpegData(compressionQuality: 0.7)!
    }
}

/// Scriptable `PhotoCapturing`: immediate results, held captures, failures, and simulated
/// latency (advances the shared `ManualClock` inside `capture`).
nonisolated final class FakeCapturer: PhotoCapturing, Sendable {
    private struct State {
        var hold = false
        /// Hold every capture after this many have been served (nil = use `hold`).
        var holdAfter: Int?
        var failures: [any Error] = []
        var latency: Duration = .zero
        var captureCount = 0
        var held: [CheckedContinuation<Result<CapturedPhoto, any Error>, Never>] = []
    }

    private let state = Mutex(State())
    private let clock: ManualClock?

    init(clock: ManualClock? = nil) {
        self.clock = clock
    }

    var captureCount: Int { state.withLock { $0.captureCount } }
    var heldCount: Int { state.withLock { $0.held.count } }

    func setHold(_ hold: Bool) { state.withLock { $0.hold = hold } }
    func setHoldAfter(_ count: Int) { state.withLock { $0.holdAfter = count } }
    func setLatency(_ latency: Duration) { state.withLock { $0.latency = latency } }
    /// Queue errors to return for the next captures, in order.
    func failNext(_ errors: [any Error]) { state.withLock { $0.failures.append(contentsOf: errors) } }

    func capture(_ request: CaptureRequest) async -> Result<CapturedPhoto, any Error> {
        let (hold, failure, latency, count) = state.withLock { s -> (Bool, (any Error)?, Duration, Int) in
            s.captureCount += 1
            let failure = s.failures.isEmpty ? nil : s.failures.removeFirst()
            let hold = s.hold || (s.holdAfter.map { s.captureCount > $0 } ?? false)
            return (hold, failure, s.latency, s.captureCount)
        }
        if latency > .zero { clock?.advance(by: latency) }
        if hold {
            return await withCheckedContinuation { continuation in
                state.withLock { $0.held.append(continuation) }
            }
        }
        if let failure { return .failure(failure) }
        return .success(Self.photo(number: count))
    }

    /// Completes the oldest held capture.
    func completeNext(success: Bool = true) {
        let continuation = state.withLock { s -> CheckedContinuation<Result<CapturedPhoto, any Error>, Never>? in
            s.held.isEmpty ? nil : s.held.removeFirst()
        }
        let count = captureCount
        continuation?.resume(returning: success ? .success(Self.photo(number: count)) : .failure(CameraError.captureFailed("held failure")))
    }

    static func photo(number: Int) -> CapturedPhoto {
        CapturedPhoto(data: TestImages.jpeg(seed: number), codec: .jpeg, pixelSize: PixelSize(width: 96, height: 72),
                      capturedAt: .now, cameraPosition: .back, lensLabel: "1×")
    }
}

final class SpyFeedback: CountdownFeedback {
    private(set) var ticks: [Int] = []
    private(set) var started = 0
    private(set) var shots: [Int] = []
    private(set) var finished = 0

    func countdownTick(_ remaining: Int) { ticks.append(remaining) }
    func shootStarted() { started += 1 }
    func shotCaptured(_ number: Int) { shots.append(number) }
    func shootFinished() { finished += 1 }
}

/// Fresh on-disk store per test; removed on deinit.
final class TemporaryStore {
    let url: URL
    let store: SessionStore

    init() {
        // A space in the path, like "Application Support", so percent-encoding bugs surface here.
        url = URL.temporaryDirectory.appending(path: "PhotoPilot Tests \(UUID().uuidString)", directoryHint: .isDirectory)
        store = SessionStore(rootURL: url)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
