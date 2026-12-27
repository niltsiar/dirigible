import Foundation
import Testing

@testable import DirigibleCore

/// The ride layer in `session.xml` (decision 0060): one `<rides>` element with one text list for
/// each distinct ride list, at `rideSessionVersion`.
extension SessionFileTests {
    /// Clip "A" of file "f" (60 000 frames) on track "t", with the ride `ride` and the envelope
    /// `points`.
    static func rideSession(_ ride: GainEnvelope, points: GainEnvelope = .empty) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 60_000))
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.place(Clip(id: "A", file: "f", start: 0, offset: 0, length: 60_000, envelope: points), on: "t")
        try session.setRides(["A": ride])
        return session
    }

    /// Each point and each sharing of a list survives a write and a read, with the gains of the
    /// fast path and of `Double`.
    @Test func rideRoundTrips() throws {
        var session = try Self.rideSession(envelope([(0, 0), (1, -0.5), (2, 5.25), (3, -5.345678), (60_000, 1e-05)]))
        try session.place(Clip(id: "B", file: "f", start: 60_000, offset: 0, length: 60_000), on: "t")
        try session.setRides(["B": envelope([(5, -3)])])

        try session.write(to: package)
        let read = try Session(contentsOf: package)

        #expect(read == session)
        #expect(read.clip("A")?.clip.ride.points.map(\.gain.dB) == [0, -0.5, 5.25, -5.345678, 1e-05])
    }

    /// Gains off the 0.01 dB grid: a ride moved with `fitted` edge points, and a corner of a range
    /// Remove (a value on a ramp). Each saves through `checkedData` and reads back equal.
    @Test func offGridRideRoundTrips() throws {
        let moved = envelope([(100, -1.37), (900, 2.41), (2_000, -3.33)]).moved(by: -500, fileLength: 1_000)
        #expect(moved.points.contains { ($0.gain.dB * 100).rounded() != $0.gain.dB * 100 })
        let corner = envelope([(1_000, -1.37 + (2.41 + 1.37) * 0.3333), (24_000, 0)])
        for ride in [moved, corner] {
            let session = try Self.rideSession(ride)
            #expect(try Session(xml: try session.checkedData()) == session)
        }
    }

    /// A ridden 2 h clip in 200 parts writes one list, and after an open the parts
    /// share one array.
    @Test func splitRideIsStoredOnce() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 345_600_000))
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.place(Clip(id: "A", file: "f", start: 0, offset: 0, length: 345_600_000), on: "t")
        try session.setRides(["A": SessionRideTests.ride(2_000)])
        try session.splitClips(at: (1..<200).map { Frames($0 * 1_728_000) }, on: ["t"])

        let text = try session.xmlText()
        let read = try Session(xml: Data(text.utf8))

        #expect(text.components(separatedBy: "<ride id=").count == 2)
        #expect(text.components(separatedBy: #"ride="r1""#).count == 201)
        #expect(read == session && SessionRideTests.shareOneArray(read.tracks[0].clips.map(\.ride)))
    }
}
