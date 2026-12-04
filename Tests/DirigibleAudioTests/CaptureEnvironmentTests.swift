import Testing

@testable import DirigibleAudio

/// `DIRIGIBLE_AUDIO_OUTPUT` sets the output of the live environment once, at the boundary
/// (decision 0016, amended).
struct CaptureEnvironmentTests {
    @Test func onlyNonePlaysToNoDevice() {
        let environment = CaptureEnvironment.live(
            output: AudioOutputSetting(environment: ["DIRIGIBLE_AUDIO_OUTPUT": "none"]))
        #expect(environment.playerOutput == .paced)
        #expect(!environment.listenOutput.isLive)
    }

    @Test(arguments: [nil, "", "device", "nnone", "Device", "None"] as [String?])
    func unsetEmptyDeviceAndUnknownValuesPlayToTheDevice(value: String?) {
        let environment = CaptureEnvironment.live(
            output: AudioOutputSetting(environment: value.map { ["DIRIGIBLE_AUDIO_OUTPUT": $0] } ?? [:]))
        #expect(environment.playerOutput == .device)
        #expect(environment.listenOutput.isLive)
        #expect(environment.ioBuffers.isLive)
    }

    /// With no output device, the monitor writes no IO buffer size of a real device (decision
    /// 0044). The test calls no request: a live registry would write the device.
    @Test func theNoDeviceEnvironmentMakesNoRequest() {
        let environment = CaptureEnvironment.live(
            output: AudioOutputSetting(environment: ["DIRIGIBLE_AUDIO_OUTPUT": "none"]))
        #expect(!environment.ioBuffers.isLive)
    }
}
