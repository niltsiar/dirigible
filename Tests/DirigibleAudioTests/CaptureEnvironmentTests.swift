import CoreAudio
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
    /// 0044): a request of the default output device holds nothing.
    @Test func theNoDeviceEnvironmentMakesNoRequest() throws {
        let environment = CaptureEnvironment.live(
            output: AudioOutputSetting(environment: ["DIRIGIBLE_AUDIO_OUTPUT": "none"]))
        try #require(!environment.ioBuffers.isLive, "a request of the live registry writes the real device")
        let device = try #require(
            AudioDefaults.liveDefault(kAudioHardwarePropertyDefaultOutputDevice), "this Mac has no default output")
        let hold = environment.ioBuffers.request(device, rate: 48_000)
        if let hold { environment.ioBuffers.release(hold) }
        #expect(hold == nil, "the registry of the no-device environment holds the default output")
    }
}
