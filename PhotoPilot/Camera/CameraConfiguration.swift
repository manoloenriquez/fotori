import Foundation

nonisolated enum CameraPosition: String, Codable, Sendable, CaseIterable {
    case back, front

    var toggled: CameraPosition { self == .back ? .front : .back }
}

nonisolated enum PhotoCodec: String, Codable, Sendable, CaseIterable, Identifiable {
    case heif, jpeg

    var id: String { rawValue }
    var fileExtension: String { self == .heif ? "heic" : "jpg" }
    var label: String { self == .heif ? "HEIF (smaller files)" : "JPEG (most compatible)" }
}

/// Resolution tiers are a capability, not a promise: the engine picks the largest
/// dimension the active format supports that fits the tier.
nonisolated enum ResolutionTier: String, Codable, Sendable, CaseIterable, Identifiable {
    /// ≈12 MP. Fast, zero-shutter-lag capable, the sustainable default for interval shooting.
    case standard
    /// ≈24 MP where supported.
    case high
    /// The largest the sensor offers (48 MP on Pro models). Slow; disables responsive capture.
    case maximum

    var id: String { rawValue }
    var maxPixels: Int? {
        switch self {
        case .standard: 13_000_000
        case .high: 26_000_000
        case .maximum: nil
        }
    }
}

nonisolated struct PixelSize: Hashable, Sendable, Codable {
    var width: Int
    var height: Int

    var pixelCount: Int { width * height }
    var megapixels: Double { Double(pixelCount) / 1_000_000 }
}

nonisolated struct CameraConfiguration: Sendable, Equatable {
    var preferredCodec: PhotoCodec = .heif
    var resolutionTier: ResolutionTier = .standard
    var mirrorFrontPhotos = true
}

/// Pure selection logic so the codec/dimension policy is unit-testable without a device.
nonisolated enum PhotoFormatSelection {
    /// Prefers the requested codec when the output offers it; JPEG is always the fallback
    /// (the simulator and some formats have no HEVC encoder).
    static func codec(preferred: PhotoCodec, hevcAvailable: Bool) -> PhotoCodec {
        preferred == .heif && hevcAvailable ? .heif : .jpeg
    }

    /// Largest supported dimension within the tier; falls back to the largest overall so a
    /// format that only offers 48 MP still works.
    static func dimensions(from supported: [PixelSize], tier: ResolutionTier) -> PixelSize? {
        guard let largest = supported.max(by: { $0.pixelCount < $1.pixelCount }) else { return nil }
        guard let cap = tier.maxPixels else { return largest }
        return supported.filter { $0.pixelCount <= cap }.max(by: { $0.pixelCount < $1.pixelCount }) ?? largest
    }
}
