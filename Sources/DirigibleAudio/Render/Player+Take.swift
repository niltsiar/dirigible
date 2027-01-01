import AVFoundation
import DirigibleCore

/// Starts the node of a play: at a host time in nanoseconds, or at once when nil. Tests record the
/// host time.
typealias NodeStart = @Sendable (AVAudioPlayerNode, UInt64?) -> Void

/// The take play of a pre-roll take (decision 0070, **One start path**): `apply` starts it at a
/// host time that keeps the lead.
extension Player {
    /// The take start of a play: the pre-roll span T - S, and the least time in nanoseconds from the host
    /// time read before the start to T.
    struct TakeStart: Sendable {
        let span: Frames
        var lead = Player.lead
    }

    /// The start of a take feed: the host time in nanoseconds that frame `frame` plays at.
    struct TakeBase: Sendable {
        let host: UInt64
        let frame: Frames
    }

    /// The least time from a read of the host clock to the start host time that it picks.
    static let startMargin: UInt64 = 100_000_000
    /// The lead of each take start that asks for no longer one.
    static let lead: UInt64 = 500_000_000
    /// A pick that is less than this ahead of the host clock after its schedule is late.
    static let lateMargin: UInt64 = 10_000_000

    /// Only the device clock follows the host time: manual rendering ignores it (probe U20).
    /// `AVAudioTime` takes host ticks, not nanoseconds.
    static func nodeStart(on output: Output) -> NodeStart {
        guard output == .device else { return { node, _ in node.play() } }
        return { node, host in node.play(at: host.map { AVAudioTime(hostTime: AudioConvertNanosToHostTime($0)) }) }
    }

    /// Starts the take feed of `take` at frame `frame`, after the first refill. The start host time
    /// is the later of 100 ms after the host time read and the lead of `take` after it less the
    /// pre-roll span (P18). The paced pull owes its first frame at that host time.
    func startTake(_ take: TakeStart, node: AVAudioPlayerNode, from frame: Frames) -> TakeBase {
        let (host, instant) = (hostNanos(), now())
        let span = UInt64((Double(take.span.count) * 1e9 / Double(session.sampleRate)).rounded())
        let start = max(host + Self.startMargin, host + take.lead - min(span, take.lead))
        startNode(node, start)
        pacedBase = instant + .nanoseconds(Int64(start) - Int64(host))
        return TakeBase(host: start, frame: frame)
    }

    /// The restart of a take feed after an underrun (P28): it keeps the map from host time to
    /// frame of `base`. It picks a host time 100 ms after the clock, plus the time of the last
    /// schedule after a late pick, and schedules from the frame due then, so the frames whose time
    /// passed are skipped. A pick that is late after its schedule picks again; after 3 late picks
    /// the node plays at once. The node is stopped. A failed schedule plays the node at once, as a
    /// plain refill does, so the next refill can restart it.
    func restartTake(_ dry: Feed, base: TakeBase, graph: Graph, ahead: Int) -> Feed {
        var (feed, now, loop) = (dry, hostNanos(), UInt64(0))
        for pick in 1...3 {
            let host = now + Self.startMargin + loop
            let due = Double(Int64(host) - Int64(base.host)) * Double(session.sampleRate) / 1e9
            feed = Feed(
                anchor: base.frame + Frames(Int(due.rounded())), shuttle: dry.shuttle, end: dry.end, speed: dry.speed,
                mix: dry.mix, fadeFrom: dry.fadeFrom, take: base)
            guard schedule(&feed, graph, ahead: ahead) else { break }
            let checked = hostNanos()
            if checked + Self.lateMargin <= host {
                startNode(graph.node, host)
                return feed
            }
            guard pick < 3 else { break }
            graph.node.stop()
            // The dropped chunks never played.
            loudness.restart(scheduled: 0)
            compression.restart(scheduled: 0)
            (now, loop) = (checked, checked - now)
        }
        startNode(graph.node, nil)
        return feed
    }
}
