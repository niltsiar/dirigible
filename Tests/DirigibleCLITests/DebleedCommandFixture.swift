import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A short conversation of two seeded voices of speech-shaped noise at 48 kHz, for the commands of
/// decision 0087 D8. The guest talks from 0 to 12 s, the host from 12 to 24 s, and the guest again from 16 s
/// (double talk). The mic is the host plus the guest through a room with its direct path at 30 ms, with the
/// bleed `bleedDecibels` under the host.
struct DebleedConversation {
    static let rate = 48_000
    static let seconds = 24
    static let frames = rate * seconds
    private static let guestSpans: [Range<Int>] = [0..<12, 16..<24]
    private static let hostSpans: [Range<Int>] = [12..<24]
    /// The room of the bleed: a delay in frames and a gain for each tap.
    private static let room: [(delay: Int, gain: Float)] = [
        (1_440, 1), (1_537, -0.6), (1_651, 0.45), (1_829, -0.3), (2_141, 0.25), (2_743, -0.15), (3_500, 0.1),
        (4_800, -0.06),
    ]

    let host: [Float]
    let guest: [Float]
    let mic: [Float]

    /// The conversation of the default arguments. Its seeds fix its samples, and a build holds a test
    /// thread for seconds, so the tests share this one.
    static let standard = DebleedConversation()

    /// `bleedDecibels` is 0 or less. With `silentGuest`, the guest is in no span, so the mic holds no bleed.
    init(bleedDecibels: Double = -10, silentGuest: Bool = false) {
        let host = Self.voice(seed: 11, spans: Self.hostSpans)
        let guest =
            silentGuest ? [Float](repeating: 0, count: Self.frames) : Self.voice(seed: 23, spans: Self.guestSpans)
        var bleed = [Float](repeating: 0, count: Self.frames)
        for (delay, gain) in Self.room {
            for index in delay..<Self.frames { bleed[index] += gain * guest[index - delay] }
        }
        let scale = Float(pow(10, bleedDecibels / 20)) * Self.activeRMS(host) / max(Self.activeRMS(bleed), 1e-9)
        var noise = Seeded(seed: 99)
        self.mic = (0..<Self.frames).map { host[$0] + scale * bleed[$0] + 1e-4 * noise.gauss() }
        (self.host, self.guest) = (host, guest)
    }

    /// The reference of a device track that also records the host: the guest and the host `decibels`
    /// under the guest, `milliseconds` after it reaches the mic.
    func reference(hostDecibels decibels: Double, delayMilliseconds milliseconds: Int) -> [Float] {
        let (delay, gain) = (milliseconds * Self.rate / 1_000, Float(pow(10, decibels / 20)))
        return (0..<Self.frames).map { guest[$0] + ($0 >= delay ? gain * host[$0 - delay] : 0) }
    }

    private static func activeRMS(_ samples: [Float]) -> Float {
        let active = samples.filter { abs($0) > 1e-6 }
        guard !active.isEmpty else { return 0 }
        return (active.reduce(0) { $0 + $1 * $1 } / Float(active.count)).squareRoot()
    }

    /// Syllables of low-passed noise in each span, with 10 ms edges, at an active level of 0.1.
    private static func voice(seed: UInt64, spans: [Range<Int>]) -> [Float] {
        var random = Seeded(seed: seed)
        var out = [Float](repeating: 0, count: frames)
        var low: Float = 0
        for span in spans {
            var at = span.lowerBound * rate
            while at < span.upperBound * rate {
                let on = Int(random.uniform(0.25, 0.5) * Float(rate))
                let end = min(at + on, span.upperBound * rate)
                for index in at..<end {
                    low = random.gauss() + 0.6 * low
                    let edge = Float(min(index - at, end - index, 480)) / 480
                    out[index] = low * edge
                }
                at = end + Int(random.uniform(0.08, 0.2) * Float(rate))
            }
        }
        let gain = 0.1 / activeRMS(out)
        return out.map { $0 * gain }
    }
}

/// A seeded generator, so each run of a test has the same samples.
struct Seeded {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    mutating func uniform(_ low: Float, _ high: Float) -> Float {
        low + (high - low) * Float(next() >> 40) / Float(1 << 24)
    }

    /// The sum of 12 uniform values less 6: close to a normal value.
    mutating func gauss() -> Float { (0..<12).reduce(0) { total, _ in total + uniform(0, 1) } - 6 }
}

extension DebleedCommandTests {
    /// A session package with the take 1 mic file on `mic` (a device track) and the reference file
    /// on `reference`: an app track named `call`, or a device track. With `second`, a clip of the mic
    /// file on another track `mic2`; with `split`, the mic clip cut at 12 s into two clips of one track.
    /// With `ownClip`, a clip of the mic file on the reference track; with no `callClip`, no clip of the
    /// reference file; with `ownLevel`, the mic clip on a stored debleed level of its own recording.
    static func package(
        _ conversation: DebleedConversation = .standard, reference: [Float]? = nil,
        track: TrackID = "call", device: Bool = false, second: Bool = false, split: Bool = false,
        ownClip: Bool = false, callClip: Bool = true, ownLevel: Bool = false
    ) throws -> TemporaryPackage {
        let start: UInt64 = 1_000_000_000_000
        var session = Session(sampleRate: DebleedConversation.rate)
        var tracks: [TrackID] = ["mic", track]
        try session.addTrack("mic", name: "mic", layout: .mono)
        try session.setRoute(.device(uid: "usb", channels: .mono(1)), track: "mic")
        try session.addTrack(track, name: track.rawValue, layout: .mono)
        try session.setRoute(
            device ? .device(uid: "usb2", channels: .mono(1)) : .app(bundleID: "us.zoom.xos"), track: track)
        if second {
            try session.addTrack("mic2", name: "mic2", layout: .mono)
            try session.setRoute(.device(uid: "usb", channels: .mono(2)), track: "mic2")
            tracks.append("mic2")
        }
        let length = Frames(DebleedConversation.frames)
        for (arm, owner, uid) in [(1, TrackID("mic"), "usb"), (2, track, device ? "usb2" : appUID("us.zoom.xos"))] {
            let id = "take1-\(arm)-1"
            try session.addCapture(
                Capture(
                    id: CaptureID(id), deviceUID: uid, deviceName: uid, hostTimeNanos: start, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
            try session.addFile(
                AudioFile(id: FileID(id), path: "\(id).wav", layout: .mono, length: length, capture: CaptureID(id)))
            try session.place(
                Clip(id: ClipID(id), file: FileID(id), start: 0, offset: 0, length: length), on: owner)
        }
        if second {
            try session.place(
                Clip(
                    id: "second", file: "take1-1-1", start: 0, offset: 0, length: Frames(DebleedConversation.frames / 2)
                ),
                on: "mic2")
        }
        if split { try session.split("take1-1-1", at: Frames(DebleedConversation.frames / 2), rightID: "right") }
        if ownClip {
            try session.place(Clip(id: "own", file: "take1-1-1", start: length, offset: 0, length: length), on: track)
        }
        if !callClip { try session.removeClips(["take1-2-1"]) }
        if ownLevel {
            let debleed = try #require(Debleed(reference: track, decibels: 10, files: ["take1-1-1"]))
            let origin = RenderOrigin(
                source: "take1-1-1", offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
            try session.addFile(
                AudioFile(id: "mic RB", path: "mic RB.wav", layout: .mono, length: length, origin: origin))
            try session.removeClips(["take1-1-1"])
            try session.place(Clip(id: "take1-1-1", file: "mic RB", start: 0, offset: 0, length: length), on: "mic")
        }
        let package = try TemporaryPackage(session)
        let anchors = package.url.appending(path: captureFolderName)
        try FileManager.default.createDirectory(at: anchors, withIntermediateDirectories: true)
        try TakeAnchor.write(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: start, armedTracks: tracks), in: package.url)
        let clips = package.url.appending(path: clipsFolderName)
        try write(conversation.mic, to: clips.appending(path: "take1-1-1.wav"))
        try write(reference ?? conversation.guest, to: clips.appending(path: "take1-2-1.wav"))
        if ownLevel { try write(conversation.mic, to: clips.appending(path: "mic RB.wav")) }
        return package
    }

    /// A 32-bit float mono WAV at 48 kHz.
    static func write(_ samples: [Float], to url: URL) throws {
        let format = try #require(
            AVAudioFormat(standardFormatWithSampleRate: Double(DebleedConversation.rate), channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer {
            buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count)
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }

    /// The frames of the first channel of the WAV that `clip` plays in `package`.
    static func samples(of clip: ClipID, in package: TemporaryPackage) throws -> [Float] {
        let played = try DenoiseCommandTests.played(clip.rawValue, in: package)
        let audio = try AVAudioFile(forReading: package.url.appending(path: "\(clipsFolderName)/\(played.path)"))
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}
