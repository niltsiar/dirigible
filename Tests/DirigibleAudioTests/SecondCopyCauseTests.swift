import Foundation
import Testing

@testable import DirigibleAudio

/// The cause of a copy fault and the shown copy state of a take (C5 c and d).
struct SecondCopyCauseTests {
    @Test func eachStatusHasItsCause() {
        for status in [ENOENT, ENXIO, ENODEV] { #expect(SecondCopyCause(status: status) == .notAvailable) }
        for status in [ENOSPC, EDQUOT] { #expect(SecondCopyCause(status: status) == .full) }
        for status in [EIO, EISDIR, EEXIST, -40] { #expect(SecondCopyCause(status: status) == .writeFailed(status)) }
    }

    /// A stopped arm shows over a recording one, the order between stopped arms is `notAvailable`,
    /// `full`, `writeFailed`, `tooSlow`, and the outcome keeps the first cause of the take.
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
        #expect(arms.outcome(package: package, unfinished: false) == .incomplete(package, .writeFailed(EIO)))
        #expect(arms.outcome(package: package, unfinished: true) == .incomplete(package, .writeFailed(EIO)))

        var order = SecondCopyArms()
        order.apply(uid: "duo", arm: 1, .stopped(.tooSlow))
        order.apply(uid: "duo", arm: 2, .stopped(.writeFailed(EIO)))
        #expect(order.shown == .stopped(.writeFailed(EIO)))
        order.apply(uid: "mic", arm: 3, .stopped(.notAvailable))
        #expect(order.shown == .stopped(.notAvailable))
        #expect(order.outcome(package: package, unfinished: false) == .incomplete(package, .tooSlow))

        let clean = SecondCopyArms()
        #expect(clean.outcome(package: package, unfinished: false) == .complete(package))
        #expect(clean.outcome(package: package, unfinished: true) == .incomplete(package, .unfinished))
    }
}
