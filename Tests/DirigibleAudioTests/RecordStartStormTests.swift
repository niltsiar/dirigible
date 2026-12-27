import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The largest physical footprint of the process so far, in bytes (`ri_lifetime_max_phys_footprint`,
/// the ledger of `TASK_VM_INFO`). 0 when the read fails. The slow recipes of the `Makefile` run each
/// file that calls it in its own process.
func peakFootprint() -> UInt64 {
    var info = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
        }
    }
    return status == 0 ? info.ri_lifetime_max_phys_footprint : 0
}
