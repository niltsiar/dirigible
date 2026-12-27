import DirigibleAudio
import DirigibleCore
import Testing

@testable import DirigibleApp

/// The pure rules of the session window.
struct SessionWindowTests {
    /// Criterion 22 control.
    @Test func aOneChannelDeviceGivesNoStereoRoute() {
        #expect(routeOptions(channelCount: 1) == [.mono(1)])
        #expect(routeOptions(channelCount: 3) == [.mono(1), .mono(2), .mono(3), .stereo(1, 2)])
    }
}
