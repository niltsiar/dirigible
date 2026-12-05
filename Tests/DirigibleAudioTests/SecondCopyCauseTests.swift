import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The cause of a copy fault and the shown copy state of a take (C5 c and d).
struct SecondCopyCauseTests {
    /// A package error that is not a disk fault of the folder is a write error (EIO); only a
    /// package that left its path is `notAvailable`.
    @Test func eachStatusHasItsCause() {
        for status in [ENOENT, ENXIO, ENODEV, EPERM, EACCES] {
            #expect(SecondCopyCause(status: status) == .notAvailable)
        }
        for status in [ENOSPC, EDQUOT] { #expect(SecondCopyCause(status: status) == .full) }
        for status in [EIO, EISDIR, EEXIST, -40] { #expect(SecondCopyCause(status: status) == .writeFailed(status)) }
        let errors: [(SessionFileError, Int32)] = [
            (.packageMoved, ENOENT), (.locked, EIO), (.unsafeItem("Capture"), EIO), (.wouldNotReadBack(nil), EIO),
            (.invalidSession(.unknownTrack("t1")), EIO), (.writeFailed(step: "flush", errno: ENOSPC), ENOSPC),
            (.readFailed(errno: EACCES), EACCES),
        ]
        for (error, status) in errors { #expect(error.captureStatus == status, "\(error)") }
    }

    /// A stopped arm shows over a recording one, the order between stopped arms is `notAvailable`,
    /// `full`, `writeFailed`, `tooSlow`, and the outcome keeps the cause of the lowest rank that the
    /// take reported.
    @Test func aRecoveredArmHidesNoFault() {
        let package = URL(filePath: "/Copies/Show take 1.dirigible")
        var arms = SecondCopyArms()
        #expect(arms.shown == .recording)
        arms.apply(uid: "mic", arm: 1, .stopped(.writeFailed(EIO)))
        arms.apply(uid: "duo", arm: 2, .stopped(.full))
        #expect(arms.shown == .stopped(.full))
        arms.apply(uid: "duo", arm: 2, .recording)
        #expect(arms.shown == .stopped(.writeFailed(EIO)))
        arms.apply(uid: "mic", arm: 1, .recording)
        #expect(arms.shown == .recording)
        #expect(arms.outcome(package: package, finished: 2, writers: 2) == .incomplete(package, .full))
        #expect(arms.outcome(package: package, finished: 1, writers: 2) == .incomplete(package, .full))

        var order = SecondCopyArms()
        order.apply(uid: "duo", arm: 1, .stopped(.tooSlow))
        order.apply(uid: "duo", arm: 2, .stopped(.writeFailed(EIO)))
        #expect(order.shown == .stopped(.writeFailed(EIO)))
        order.apply(uid: "mic", arm: 3, .stopped(.notAvailable))
        #expect(order.shown == .stopped(.notAvailable))
        #expect(order.outcome(package: package, finished: 2, writers: 2) == .incomplete(package, .notAvailable))

        var detach = SecondCopyArms()
        detach.apply(uid: "mic", arm: 1, .stopped(.writeFailed(EIO)))
        #expect(detach.outcome(package: package, finished: 1, writers: 1) == .incomplete(package, .writeFailed(EIO)))
        detach.apply(uid: "mic", arm: 1, .stopped(.notAvailable))
        #expect(detach.shown == .stopped(.notAvailable))
        #expect(detach.outcome(package: package, finished: 1, writers: 1) == .incomplete(package, .notAvailable))
        detach.apply(uid: "mic", arm: 1, .recording)
        #expect(detach.outcome(package: package, finished: 1, writers: 1) == .incomplete(package, .notAvailable))

        let clean = SecondCopyArms()
        #expect(clean.outcome(package: package, finished: 1, writers: 1) == .complete(package))
        #expect(clean.outcome(package: package, finished: 0, writers: 1) == .incomplete(package, .unfinished))
        #expect(clean.outcome(package: nil, finished: 0, writers: 1) == .incomplete(nil, .unfinished))
        #expect(clean.outcome(package: nil, finished: 1, writers: 1) == nil)
    }
}
