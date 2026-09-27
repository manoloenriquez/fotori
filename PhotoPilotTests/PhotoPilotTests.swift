import Testing
@testable import PhotoPilot

@Suite struct LogTests {
    @Test func subsystemMatchesBundleIdentifier() {
        #expect(Log.subsystem == "com.manoloenriquez.photopilot")
    }
}
