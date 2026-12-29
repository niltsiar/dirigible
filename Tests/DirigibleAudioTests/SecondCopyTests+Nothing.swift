import DirigibleCore
import Foundation
import Observation
import Testing

@testable import DirigibleAudio

/// `Studio.savesNothing`: the session disk gives no answer, and no file gets the audio of the take.
extension SecondCopyTests {
    enum Writes: CaseIterable {
        case nothing, stoppedCopy, liveCopy, oneTrack, anAnswerAfterOneCheck, anAnswerWithNoFile
    }

    /// The first segment of each track fails to open, and the disk gives no answer. The state is set
    /// with no second copy and with a stopped one, and it goes when a track records again. A live second
    /// copy, a second track that records, or an answer after one check never sets it. An answer after
    /// that opens no file, so the state stays.
    @Test(arguments: Writes.allCases)
    func aTakeWithNoFileSaysThatNothingIsSaved(writes: Writes) async throws {
        let hal = TestHAL([duo])
        let missing = folder.url.appending(path: "Missing")
        let folders: [Writes: URL] = [.stoppedCopy: missing, .liveCopy: copies]
        let studio = try await studio(hal, copyFolder: folders[writes])
        let (away, checks) = (LockedBox<Bool>(), StepCounter())
        studio.environment.freeBytes = { _ in
            guard away.value == true else { return 100_000_000_000 }
            _ = checks.next()
            let silent: [Writes: Int] = [.anAnswerAfterOneCheck: 1, .anAnswerWithNoFile: 2]
            return checks.calls > silent[writes] ?? .max ? 100_000_000_000 : nil
        }
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        let input = SyntheticInput(hal, "duo")
        for arm in writes == .oneTrack ? [1] : [1, 2] {
            try FileManager.default.createDirectory(
                at: url.appending(path: "Capture/take1-\(arm)-1.sidecar"), withIntermediateDirectories: true)
        }
        let changed = LockedBox<Bool>()
        withObservationTracking {
            _ = studio.savesNothing
        } onChange: {
            changed.value = true
        }
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(run(&clock, 0.5))
        await input.wait()
        await until("no write error") {
            studio.liveStates["t1"] == .writeFailed
                && studio.liveStates["t2"] == (writes == .oneTrack ? .recording : .writeFailed)
        }
        if writes == .stoppedCopy {
            await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        }

        away.value = true
        let sets = [.nothing, .stoppedCopy, .anAnswerWithNoFile].contains(writes)
        if sets {
            await until("the state is not set") { studio.savesNothing }
            #expect(checks.calls >= 2, "one check set the state")
        }
        if !sets || writes == .anAnswerWithNoFile {
            await until("no five disk checks") { checks.calls >= 5 }
            #expect(studio.savesNothing == sets, "an answer with no file ended the state")
        }
        #expect(studio.transport == .recording(take: 1))

        input.play(run(&clock, 1.5))
        await input.wait()
        await until("t1 does not record again") { studio.liveStates["t1"] == .recording }
        await until("the state stays") { !studio.savesNothing }
        #expect((changed.value == true) == sets)
        try await studio.stopRecording()
        await studio.settle()
    }

    /// One track has a write error and the device of the other one is lost: no file gets audio.
    @Test func aLostDeviceBesideAWriteErrorSavesNothing() async throws {
        let hal = TestHAL([duo, usbMic])
        let studio = try await studio(hal, copyFolder: nil)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setRoute(.device(uid: "mic", channels: .mono(1)), track: "t2")
        }
        let away = LockedBox<Bool>()
        studio.environment.freeBytes = { _ in away.value == true ? nil : 100_000_000_000 }
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        try FileManager.default.createDirectory(
            at: url.appending(path: "Capture/take1-1-1.sidecar"), withIntermediateDirectories: true)
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(run(&clock, 0.5))
        await input.wait()
        let mic = hal.current("mic")
        hal.set("mic", id: nil)
        studio.writer("mic")?.post(.alive(false), from: mic)
        await until("no write error beside a lost device") {
            studio.liveStates["t1"] == .writeFailed && studio.liveStates["t2"] == .deviceLost
        }

        away.value = true
        await until("the lost device hides the state") { studio.savesNothing }
        try await studio.stopRecording()
        await studio.settle()
    }
}
