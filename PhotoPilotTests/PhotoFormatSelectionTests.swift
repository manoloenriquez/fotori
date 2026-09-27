import Testing
@testable import PhotoPilot

@Suite struct PhotoFormatSelectionTests {
    @Test func heifOnlyWhenHEVCIsAvailable() {
        #expect(PhotoFormatSelection.codec(preferred: .heif, hevcAvailable: true) == .heif)
        #expect(PhotoFormatSelection.codec(preferred: .heif, hevcAvailable: false) == .jpeg)
        #expect(PhotoFormatSelection.codec(preferred: .jpeg, hevcAvailable: true) == .jpeg)
    }

    private let proFormat = [
        PixelSize(width: 4032, height: 3024),
        PixelSize(width: 5712, height: 4284),
        PixelSize(width: 8064, height: 6048),
    ]

    @Test func standardTierPicksTwelveMegapixelClass() {
        #expect(PhotoFormatSelection.dimensions(from: proFormat, tier: .standard) == PixelSize(width: 4032, height: 3024))
    }

    @Test func highTierPicksTwentyFour() {
        #expect(PhotoFormatSelection.dimensions(from: proFormat, tier: .high) == PixelSize(width: 5712, height: 4284))
    }

    @Test func maximumTierPicksLargest() {
        #expect(PhotoFormatSelection.dimensions(from: proFormat, tier: .maximum) == PixelSize(width: 8064, height: 6048))
    }

    @Test func fallsBackToLargestWhenNothingFitsTheTier() {
        let only48 = [PixelSize(width: 8064, height: 6048)]
        #expect(PhotoFormatSelection.dimensions(from: only48, tier: .standard) == only48[0])
    }

    @Test func emptyListYieldsNil() {
        #expect(PhotoFormatSelection.dimensions(from: [], tier: .standard) == nil)
    }

    @Test func codecFileExtensions() {
        #expect(PhotoCodec.heif.fileExtension == "heic")
        #expect(PhotoCodec.jpeg.fileExtension == "jpg")
    }
}
