import CMainStack
import Foundation
import MachO
import Testing
import os

/// The frames of the first walk of `thread` that `done` accepts, at most to the hang bound.
private func walk(_ thread: ms_thread, until done: ([UInt]) -> Bool) async -> [UInt]? {
    var frames = [UInt](repeating: 0, count: 128)
    var wait = BoundedWait("walk", "a walk of the thread gives the frames")
    defer { wait.end() }
    while !wait.isPastBound {
        let result = ms_walk(thread, &frames, Int32(frames.count))
        let stack = Array(frames.prefix(Int(result.count)))
        if result.status == KERN_SUCCESS, done(stack) { return stack }
        wait.report()
        try? await Task.sleep(for: .milliseconds(5))
    }
    wait.fail()
    return nil
}

/// The symbol of `address` from `dladdr`, or `?`.
private func symbol(_ address: UInt) -> String {
    var info = Dl_info()
    guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0, let name = info.dli_sname
    else { return "?" }
    return String(cString: name)
}
