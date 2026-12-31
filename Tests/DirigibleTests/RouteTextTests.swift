import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The text of the input button of a track header.
struct RouteTextTests {
    private func device(_ uid: String, _ name: String, inputs: Int) throws -> InputDevice {
        try #require(
            InputDevice(
                uid: uid, name: name, nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [inputs], latency: 0))
    }

    /// C13: the button cuts the end of its text, so the channel comes first. Channel 1 of a device with one input
    /// shows no channel. A route that the device cannot record and a missing device keep their channel.
    @Test(arguments: [
        ("en", "Ch 2: Duo", "Ch 1+2: Duo", "Ch 1: Device Not Connected"),
        ("de", "Kan. 2: Duo", "Kan. 1+2: Duo", "Kan. 1: Ger\u{e4}t nicht verbunden"),
        ("es", "Can. 2: Duo", "Can. 1+2: Duo", "Can. 1: Dispositivo no conectado"),
        ("fr", "Can. 2\u{a0}: Duo", "Can. 1+2\u{a0}: Duo", "Can. 1\u{a0}: Appareil non connect\u{e9}"),
        ("it", "Can. 2: Duo", "Can. 1+2: Duo", "Can. 1: Dispositivo non collegato"),
        ("nl", "Kan. 2: Duo", "Kan. 1+2: Duo", "Kan. 1: Apparaat niet aangesloten"),
        ("pt", "Can. 2: Duo", "Can. 1+2: Duo", "Can. 1: Dispositivo N\u{e3}o Conectado"),
        ("pt-PT", "Can. 2: Duo", "Can. 1+2: Duo", "Can. 1: Dispositivo n\u{e3}o ligado"),
    ])
    func theHeaderTextStartsWithTheChannel(language: String, mono: String, pair: String, missing: String) throws {
        let table = try stringsTable(language)
        let devices = [try device("solo", "Desk Mic", inputs: 1), try device("duo", "Duo", inputs: 2)]
        func text(_ uid: String, _ channels: Route.Channels) -> String {
            routeButtonText(channels, uid: uid, devices: devices) { table[$0.rawValue] ?? $0.rawValue }
        }
        #expect(text("solo", .mono(1)) == "Desk Mic", "one input")
        #expect(text("solo", .mono(2)) == mono.replacing("Duo", with: "Desk Mic"), "channel 2 of one input")
        #expect(text("solo", .stereo(1, 2)) == pair.replacing("Duo", with: "Desk Mic"), "a pair of one input")
        #expect(text("duo", .mono(2)) == mono)
        #expect(text("duo", .stereo(1, 2)) == pair)
        #expect(text("gone", .mono(1)) == missing)
    }
}
