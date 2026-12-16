import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C6 b of run track-pan (decision 0085 D6): a pan change ramps the gain of each side of the
/// monitor linearly over 5 ms, 240 frames at 48 kHz, as a gain change does.
struct ListenRingMixPanTests {
    static func track(_ channels: Route.Channels, _ layout: ChannelLayout, _ position: Int) throws -> ListenTrack {
        ListenTrack(id: "t1", channels: channels, gain: 1, pan: try TrackPan(position).factors(for: layout))
    }

    /// On the constant input of `MixRun` (0.5 on channel 1, 0.25 on channel 2), a mono route and a
    /// stereo route move from p = 0 to p = -50: no frame of a side steps by more than the level
    /// change of that side over 240 frames plus 1e-6, and frame 240 after the change is at the new
    /// level. On tones, the left side of a mono route from p = 0 to -50 and to +50 is the
    /// crossfade of a run at the old pan and a run at the new pan.
    @Test func aPanChangeRamps() throws {
        let routes: [(Route.Channels, ChannelLayout, (Float, Float))] = [
            (.mono(1), .mono, (0.5, 0.5)), (.stereo(1, 2), .stereo, (0.5, 0.25)),
        ]
        for (channels, layout, inputs) in routes {
            var run = MixRun()
            defer { run.ring.deallocate() }
            run.ring.setMix([try Self.track(channels, layout, 0)])
            run.run(8)
            let before = run.played.left.count
            let factors = try TrackPan(-50).factors(for: layout)
            run.ring.setMix([try Self.track(channels, layout, -50)])
            run.run(4)
            let sides = [
                ("left", run.played.left, inputs.0, Float(Double(inputs.0) * factors.left)),
                ("right", run.played.right, inputs.1, Float(Double(inputs.1) * factors.right)),
            ]
            for (side, played, old, new) in sides {
                let name = "\(layout) \(side)"
                let frames = Array(played[(before - 1)...])
                let bound = abs(new - old) / 240 + 1e-6
                #expect(largestStep(frames) <= bound, "C6 b: \(name) steps by \(largestStep(frames)) over \(bound)")
                #expect(abs(frames[frames.count - 1] - new) < 1e-6, "C6 b: \(name) ends at \(frames.last!), not \(new)")
                guard abs(new - old) > 1e-6 else { continue }
                guard let first = frames.firstIndex(where: { abs($0 - old) > 1e-6 }) else {
                    Issue.record("C6 b: the pan change never reached the \(name) side")
                    continue
                }
                #expect(abs(frames[first - 1 + 240] - new) < 1e-6, "C6 b: \(name) frame 240 is not \(new)")
                #expect(abs(frames[first - 1 + 239] - new) > 1e-6, "C6 b: \(name) ramp ends before frame 240")
            }
        }
        let signal = ListenRingMixMatchTests.signal(ListenRingMixMatchTests.tones)
        for position in [-50, 50] {
            var (run, old, new, dry) = (SignalRun(signal), SignalRun(signal), SignalRun(signal), SignalRun(signal))
            defer { for ring in [run.ring, old.ring, new.ring, dry.ring] { ring.deallocate() } }
            let center = try Self.track(.mono(1), .mono, 0)
            let panned = try Self.track(.mono(1), .mono, position)
            run.ring.setMix([center])
            old.ring.setMix([center])
            new.ring.setMix([panned])
            dry.ring.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 1)])
            let all = { (blocks: Int) in
                run.run(blocks)
                old.run(blocks)
                new.run(blocks)
                dry.run(blocks)
            }
            all(8)
            run.ring.setMix([panned])
            all(8)
            ListenRingMixMatchTests.expectCrossfade(run, old: old, new: new, dry: dry, change: 8, "C6 b: p \(position)")
        }
    }
}
