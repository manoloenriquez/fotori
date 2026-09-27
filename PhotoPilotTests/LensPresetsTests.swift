import Testing
@testable import PhotoPilot

@Suite struct LensPresetsTests {
    private func displays(_ presets: [LensPreset]) -> [Double] { presets.map(\.displayFactor) }

    @Test func tripleCameraYieldsHalfOneThree() {
        let presets = LensPresets.compute(switchOverFactors: [2, 6], secondaryNativeFactors: [], displayMultiplier: 0.5, nativeRange: 1...30)
        #expect(displays(presets) == [0.5, 1, 3])
        #expect(presets.map(\.nativeFactor) == [1, 2, 6])
    }

    @Test func proMaxYieldsHalfOneFive() {
        let presets = LensPresets.compute(switchOverFactors: [2, 10], secondaryNativeFactors: [], displayMultiplier: 0.5, nativeRange: 1...50)
        #expect(displays(presets) == [0.5, 1, 5])
    }

    @Test func dualWideYieldsHalfOne() {
        let presets = LensPresets.compute(switchOverFactors: [2], secondaryNativeFactors: [], displayMultiplier: 0.5, nativeRange: 1...16)
        #expect(displays(presets) == [0.5, 1])
    }

    @Test func legacyDualYieldsOneTwo() {
        let presets = LensPresets.compute(switchOverFactors: [2], secondaryNativeFactors: [], displayMultiplier: 1, nativeRange: 1...16)
        #expect(displays(presets) == [1, 2])
    }

    @Test func singleWideAndFrontYieldOne() {
        let presets = LensPresets.compute(switchOverFactors: [], secondaryNativeFactors: [], displayMultiplier: 1, nativeRange: 1...6)
        #expect(displays(presets) == [1])
    }

    @Test func fortyEightMegapixelFormatAddsTwo() {
        let presets = LensPresets.compute(switchOverFactors: [2, 6], secondaryNativeFactors: [4], displayMultiplier: 0.5, nativeRange: 1...30)
        #expect(displays(presets) == [0.5, 1, 2, 3])
    }

    @Test func dedupesAndSorts() {
        let presets = LensPresets.compute(switchOverFactors: [6, 2, 2], secondaryNativeFactors: [2], displayMultiplier: 0.5, nativeRange: 1...30)
        #expect(presets.map(\.nativeFactor) == [1, 2, 6])
    }

    @Test func clampsToZoomRange() {
        let presets = LensPresets.compute(switchOverFactors: [2, 6], secondaryNativeFactors: [], displayMultiplier: 0.5, nativeRange: 1...4)
        #expect(displays(presets) == [0.5, 1])
    }

    @Test func invalidMultiplierFallsBackToOne() {
        let presets = LensPresets.compute(switchOverFactors: [2], secondaryNativeFactors: [], displayMultiplier: 0, nativeRange: 1...16)
        #expect(displays(presets) == [1, 2])
    }

    @Test(arguments: [(0.5, "0.5×"), (1.0, "1×"), (2.0, "2×"), (3.0, "3×")])
    func labels(display: Double, expected: String) {
        #expect(LensPreset(displayFactor: display, nativeFactor: display).label == expected)
    }

    @Test func roundTripsDisplayAndNative() {
        let native = LensPresets.nativeFactor(forDisplay: 3, displayMultiplier: 0.5)
        #expect(native == 6)
        #expect(LensPresets.displayFactor(forNative: native, displayMultiplier: 0.5) == 3)
    }
}
