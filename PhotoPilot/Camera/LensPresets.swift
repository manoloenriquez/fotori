import Foundation

/// One tappable lens option, shown Apple-Camera style (0.5×, 1×, 2×, 3×, 5×).
/// `displayFactor` is what the user sees; `nativeFactor` is the `videoZoomFactor` to apply
/// on the (virtual) device, whose 1.0 is its widest constituent lens.
nonisolated struct LensPreset: Hashable, Sendable, Identifiable {
    let displayFactor: Double
    let nativeFactor: Double

    var id: Double { nativeFactor }

    var label: String {
        let digits = displayFactor.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
        return displayFactor.formatted(.number.precision(.fractionLength(digits))) + "×"
    }
}

/// Pure mapping from AVFoundation's zoom facts to presets. No device-model tables: the
/// inputs come from `virtualDeviceSwitchOverVideoZoomFactors`,
/// `activeFormat.secondaryNativeResolutionZoomFactors` and `displayVideoZoomFactorMultiplier`.
nonisolated enum LensPresets {
    static func compute(
        switchOverFactors: [Double],
        secondaryNativeFactors: [Double],
        displayMultiplier: Double,
        nativeRange: ClosedRange<Double>
    ) -> [LensPreset] {
        let multiplier = displayMultiplier.isFinite && displayMultiplier > 0 ? displayMultiplier : 1
        let natives = ([1.0] + switchOverFactors + secondaryNativeFactors)
            .filter { $0.isFinite && nativeRange.contains($0) }
        let unique = Set(natives.map { ($0 * 1000).rounded() / 1000 }).sorted()
        return unique.map { native in
            LensPreset(displayFactor: roundedDisplay(native * multiplier), nativeFactor: native)
        }
    }

    static func displayFactor(forNative native: Double, displayMultiplier: Double) -> Double {
        native * (displayMultiplier > 0 ? displayMultiplier : 1)
    }

    static func nativeFactor(forDisplay display: Double, displayMultiplier: Double) -> Double {
        display / (displayMultiplier > 0 ? displayMultiplier : 1)
    }

    /// Presets read as 0.5 / 1 / 2 / 3 / 5, so snap the display value to a half step.
    private static func roundedDisplay(_ value: Double) -> Double {
        (value * 2).rounded() / 2
    }
}
