import Foundation
import Synchronization
@testable import PhotoPilot

/// Returns canned stages per file name; counts calls; can fail selectively or hold analyses.
nonisolated final class FakeAnalyzer: PhotoAnalyzing, Sendable {
    private struct State {
        var calls: [URL] = []
        var failing: Set<String> = []
        var inFlight = 0
        var maxInFlight = 0
        var stages: [String: VisionAnalysisResult] = [:]
        var delayMilliseconds = 0
    }
    private let state = Mutex(State())

    var calls: [URL] { state.withLock { $0.calls } }
    var callCount: Int { state.withLock { $0.calls.count } }
    var maxInFlight: Int { state.withLock { $0.maxInFlight } }

    func fail(fileNamed name: String) { state.withLock { _ = $0.failing.insert(name) } }
    func succeed(fileNamed name: String) { state.withLock { _ = $0.failing.remove(name) } }
    func set(_ result: VisionAnalysisResult, for fileName: String) { state.withLock { $0.stages[fileName] = result } }
    func setDelay(milliseconds: Int) { state.withLock { $0.delayMilliseconds = milliseconds } }

    func analyze(photoAt url: URL) async throws -> VisionAnalysisResult {
        let name = url.lastPathComponent
        let (shouldFail, delay, canned) = state.withLock { s -> (Bool, Int, VisionAnalysisResult?) in
            s.calls.append(url)
            s.inFlight += 1
            s.maxInFlight = max(s.maxInFlight, s.inFlight)
            return (s.failing.contains(name), s.delayMilliseconds, s.stages[name])
        }
        defer { state.withLock { $0.inFlight -= 1 } }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        if shouldFail { throw VisionAnalysisError.unreadableImage }
        return canned ?? Self.result(sharpness: 0.7, print: [Float(name.hashValue % 7) / 10, 0.5])
    }

    static func stage(sharpness: Double = 0.7, blurred: Bool = false, faceQuality: Double? = nil, eyesOpen: Bool? = nil,
                      exposure: ExposureQuality = .good, framing: FramingCategory = .fullBody, fullBody: Bool? = true,
                      clipping: EdgeClipping = [], aesthetics: Double? = nil, tags: [String] = []) -> VisionStage {
        let face = faceQuality.map { FaceSignal(box: NormalizedBox(x: 0.4, y: 0.6, width: 0.2, height: 0.2), captureQuality: $0, yawDegrees: 0, rollDegrees: 0, eyesOpen: eyesOpen) }
        return VisionStage(
            analyzedAt: .now, pixelWidth: 1200, pixelHeight: 1600, sharpness: sharpness, likelyBlurred: blurred,
            meanLuminance: 0.5, clippedHighlightFraction: 0, crushedShadowFraction: 0, exposureQuality: exposure,
            faces: face.map { [$0] } ?? [], personCount: framing == .noPerson ? 0 : 1,
            personBoxes: framing == .noPerson ? [] : [NormalizedBox(x: 0.3, y: 0.1, width: 0.4, height: 0.8)],
            primarySubject: framing == .noPerson ? nil : NormalizedBox(x: 0.3, y: 0.1, width: 0.4, height: 0.8),
            fullBodyLikelyVisible: fullBody, framing: framing, edgeClipping: clipping, headroom: 0.1,
            sceneTags: tags, aestheticsScore: aesthetics, isUtilityImage: false, hasFeaturePrint: true
        )
    }

    static func result(sharpness: Double = 0.7, blurred: Bool = false, print: [Float]? = [0.1, 0.5]) -> VisionAnalysisResult {
        VisionAnalysisResult(stage: stage(sharpness: sharpness, blurred: blurred), featurePrint: print)
    }
}
