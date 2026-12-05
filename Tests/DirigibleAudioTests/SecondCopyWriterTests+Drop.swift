import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A drop of the copy buffer and a write fault of the copy on the same arms (C3, C5).
extension SecondCopyWriterTests {
    /// Each copy segment open fails with ENOSPC, and the buffer holds 3 records of 512 frames.
    /// With the fault before the drop or after it, the arms stay stopped as `full`: a drop reports
    /// `tooSlow` only for an arm with no write fault, and the first kept record after it reports
    /// `recording` only for an arm that the drop stopped and that has no write fault.
    @Test(arguments: [true, false])
    func aDropKeepsAWriteFault(faultFirst: Bool) async throws {
        let hold = CopyHold()
        defer { hold.gate.open() }
        let setup = SecondCopySetup(
            files: TakeFiles(
                take: 1,
                folder: { () throws(SessionFileError) -> URL in
                    throw .writeFailed(step: "flush", errno: ENOSPC)
                }),
            bufferSeconds: 30, bufferBytes: 12_288, gate: hold.closure, report: copyLog.closure, onEnd: {})
        let writer = SecondCopyWriter(
            segments: TrackSegments(
                device: duo, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
                files: setup.files, report: setup.segmentReport),
            setup: setup)
        var start = 0
        let fault: [SecondCopyReport] = [.writeFailed(arm: 1, status: ENOSPC), .writeFailed(arm: 2, status: ENOSPC)]

        if faultFirst {
            for record in duoRecords([512], from: &start) { writer.send(.write(record)) }
            await until("the copy did not fail") { copyLog.reports == fault && writer.heldFrames == 0 }
        }
        hold.hold()
        for record in duoRecords([512, 512, 512, 512], from: &start) { writer.send(.write(record)) }
        hold.gate.open()
        await until("the copy did not write its buffer") { writer.heldFrames == 0 }
        for record in duoRecords([512], from: &start) { writer.send(.write(record)) }
        writer.finish()
        await until("the copy did not finish") { writer.finished }

        let slow: [SecondCopyReport] = [.tooSlow(arm: 1), .tooSlow(arm: 2)]
        #expect(copyLog.reports == (faultFirst ? fault : slow + fault) + [.finished])
        var arms = SecondCopyArms()
        for report in copyLog.reports {
            switch report {
            case .recording(let arm): arms.apply(uid: "duo", arm: arm, .recording)
            case .writeFailed(let arm, let status):
                arms.apply(uid: "duo", arm: arm, .stopped(SecondCopyCause(status: status)))
            case .tooSlow(let arm): arms.apply(uid: "duo", arm: arm, .stopped(.tooSlow))
            case .finished: break
            }
        }
        #expect(arms.shown == .stopped(.full))
    }
}
