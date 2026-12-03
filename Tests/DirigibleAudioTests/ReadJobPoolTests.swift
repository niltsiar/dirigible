import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The read of a read job (`Studio.runReadJob`) holds no thread of the Swift concurrency pool. One
/// level job for each thread of the pool waits in its first loudness block. A probe task must still
/// run: else a hold that only a pool task can release never ends. No step during the hold needs the
/// pool, so a failure ends at the probe bound and does not hang.
struct ReadJobPoolTests {
    /// The width of the pool: one thread for each active processor.
    static let width = ProcessInfo.processInfo.activeProcessorCount
    /// The seconds that the probe gets while the reads wait. A free pool thread takes it in
    /// milliseconds, also under load.
    static let probeBound = 5

    /// A studio on a new package: t1 has c1, 1 s of a -24 dBFS sine.
    @MainActor static func studio() async throws -> (Studio, MixPackage) {
        let package = try MixPackage()
        try package.addFile("f1", channels: tone([(1, -24)], layout: .mono))
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 48_000)
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        return (studio, package)
    }

    @Test @MainActor func heldReadJobsLeaveThePoolFree() async throws {
        let hold = ReadHold()
        defer { hold.release() }
        var opened: [(Studio, MixPackage)] = []
        for _ in 0..<Self.width { opened.append(try await Self.studio()) }
        for (studio, _) in opened { studio.environment.loudnessBlock = hold.step }
        let levels = opened.map { studio, _ in Task { try await studio.level(["c1"], .eachClip) } }

        let bound = waitBound
        let watch = await withCheckedContinuation {
            (continuation: CheckedContinuation<(inside: Int, probeRan: Bool), Never>) in
            Thread {
                let inside = hold.entered(Self.width, within: bound)
                let probe = DispatchSemaphore(value: 0)
                Task.detached { probe.signal() }
                let ran = probe.wait(timeout: .now() + .seconds(Self.probeBound)) == .success
                hold.release()
                continuation.resume(returning: (inside, ran))
            }.start()
        }

        let onTask = hold.onTask
        #expect(onTask == 0, "\(onTask) loudness blocks ran in a task, so on the concurrency pool")
        #expect(watch.inside == Self.width, "reads inside the hold: \(watch.inside) of \(Self.width)")
        #expect(watch.probeRan, "no task ran in \(Self.probeBound) s while \(watch.inside) reads waited")
        for level in levels {
            let report = try await level.value.report
            #expect(report == LevelReport(changed: 1, atLimit: 0, unmeasured: 0), "level after the release: \(report)")
        }
    }
}

/// Holds each loudness block that comes before `release` on one semaphore, and counts the blocks
/// that run in a task. A block after `release` passes.
final class ReadHold: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (waiting: 0, inside: 0, onTask: 0, released: false))
    private let entries = DispatchSemaphore(value: 0)
    private let gate = DispatchSemaphore(value: 0)

    var onTask: Int { state.withLock { $0.onTask } }

    func step() {
        let inTask = withUnsafeCurrentTask { $0 != nil }
        let holds = state.withLock { state -> Bool in
            if inTask { state.onTask += 1 }
            guard !state.released else { return false }
            state.waiting += 1
            state.inside += 1
            return true
        }
        guard holds else { return }
        entries.signal()
        gate.wait()
    }

    /// Returns the blocks inside the hold when `count` are inside, or at `bound`.
    func entered(_ count: Int, within bound: Duration) -> Int {
        let deadline: DispatchTime = .now() + .seconds(Int(bound.components.seconds))
        for _ in 0..<count {
            guard entries.wait(timeout: deadline) == .success else { break }
        }
        return state.withLock { $0.inside }
    }

    func release() {
        let waiting = state.withLock { state -> Int in
            state.released = true
            defer { state.waiting = 0 }
            return state.waiting
        }
        for _ in 0..<waiting { gate.signal() }
    }
}
