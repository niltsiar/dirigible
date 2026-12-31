import Testing

@testable import DirigibleCore

/// An edit that makes a clip from another clip changes only the fields that it names.
struct ClipCopyTests: StereoClipSuite {
    /// Each field but `link` has a value that is not the default. The crossfade is with a clip "B" at 200 000.
    static let source = Clip(
        id: "A", file: "f", start: 100_000, offset: 1_000_000, length: 100_000, gain: Gain(dB: -3)!,
        fades: Fades(fadeIn: 480, fadeOut: 0)!, crossfades: Crossfades(start: 0, end: 960)!,
        envelope: envelope([(1_000_000, -6), (1_100_000, -2)]), ride: envelope([(1_000_000, 1), (1_100_000, 2)]))

    /// `source` with the changes of an edit.
    func part(_ change: (inout Clip) -> Void) -> Clip {
        var clip = Self.source
        change(&clip)
        return clip
    }

    /// Control: a copy that sets the ride to empty.
    @Test func aCopyWithANewIDKeepsEachField() {
        var source = Self.source
        source.link = PassageLink(passage: "take-4-1", position: 5)
        let plain = Clip(id: "", file: "", start: 0, offset: 0, length: 0)
        for (field, unset) in zip(Mirror(reflecting: source).children, Mirror(reflecting: plain).children) {
            #expect("\(field.value)" != "\(unset.value)", "give `source` a value for \(field.label ?? "a field")")
        }
        let copy = source.copy(id: "C")
        #expect(copy.id == "C")
        #expect(copy.copy(id: "A") == source)
    }

    /// The crossfade at the end adds half of its length, and becomes the fade of that edge.
    @Test func theSoundingClipKeepsItsOtherFields() {
        let expected = part {
            $0.length = 100_480
            $0.fades = Fades(fadeIn: 480, fadeOut: 960)!
            $0.crossfades = .zero
        }
        #expect(Self.source.sounding == expected)
    }

    enum Edit: CaseIterable { case cut, trim, rippleTrim, split, paste, splitStereo }

    /// Decisions 0035 and 0036 give the fades and the crossfade of each part.
    @Test(arguments: Edit.allCases) func eachEditThatCutsAClipKeepsItsOtherFields(_ edit: Edit) throws {
        var session = try session(at: 200_000, clips: [("B", 1_200_000, 100_000)])
        try session.place(Self.source, on: "t")
        try session.setCrossfades(["A": 960])
        try #require(session.clip("A")?.clip == Self.source)

        let expected: [Clip]
        switch edit {
        case .cut:
            try session.clear(120_000..<130_000, on: ["t"])
            expected = [
                part {
                    $0.length = 20_000
                    $0.crossfades = .zero
                },
                part {
                    $0.id = "A@130000"
                    $0.start = 130_000
                    $0.offset = 1_030_000
                    $0.length = 70_000
                    $0.fades = .zero
                },
            ]
        case .trim:
            try session.trim("A", to: 110_000..<200_000)
            expected = [
                part {
                    $0.start = 110_000
                    $0.offset = 1_010_000
                    $0.length = 90_000
                }
            ]
        case .rippleTrim:
            try session.rippleTrim("A", edge: .start, by: 10_000, on: ["t"], naming: [])
            expected = [
                part {
                    $0.offset = 1_010_000
                    $0.length = 90_000
                }
            ]
        case .split:
            try session.split("A", at: 150_000)
            expected = [
                part {
                    $0.length = 50_000
                    $0.crossfades = .zero
                },
                part {
                    $0.id = "A@150000"
                    $0.start = 150_000
                    $0.offset = 1_050_000
                    $0.length = 50_000
                    $0.fades = .zero
                },
            ]
        case .paste:
            let copied = try session.excerpt(of: ["A", "B"])
            try session.paste(copied, at: 1_000_000, on: ["t"])
            expected = [
                part {
                    $0.id = "A@1000000"
                    $0.start = 1_000_000
                }
            ]
        case .splitStereo:
            // The run starts 10 s before the offset of "A", at frame 520 000 of "f".
            let pairs = try session.clipRuns(of: ["A", "B"]).map {
                MonoPair(run: $0, leftStem: "f L", rightStem: "f R")
            }
            _ = try session.splitStereo(pairs, names: ("L", "R"))
            expected = [("A L", "f L"), ("A R", "f R")].map { id, file in
                part {
                    $0.id = ClipID(id)
                    $0.file = FileID(file)
                    $0.offset = 480_000
                    $0.envelope = envelope([(480_000, -6), (580_000, -2)])
                    $0.ride = envelope([(480_000, 1), (580_000, 2)])
                }
            }
        }
        for clip in expected { #expect(session.clip(clip.id)?.clip == clip) }
    }
}
