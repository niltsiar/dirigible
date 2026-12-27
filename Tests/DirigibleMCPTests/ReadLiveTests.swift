import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `silences`, `nearest_pause`, `meter`, and `loudness` on a package that the app has open (decision
/// 0062, C11): they read the session of the window through `Studio.readMix`. Track `t1` plays the 3 s
/// tone of `addTone` as clip `c1`, so the session end is frame 144,000.
@MainActor
struct ReadLiveTests {
    let package: LivePackage

    init() throws {
        package = try LivePackage()
        try package.addTone()
    }

    var silences: [String: any Sendable] { ["package": package.path] }

    /// A clip gain of -60 dB that is not saved yet makes the clip a silence for the read.
    @Test func aReadSeesTheUnsavedEdit() async throws {
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let held = try await Self.unsavedEdit(studio)
        defer { held.gate.open() }

        let outcome = await send(folder.socket, "silences", silences)

        #expect(outcome == .reply(.result(text: "0\t144000", isError: false)), "\(outcome)")
        #expect(try Session(contentsOf: package.url).clip("c1")?.clip.gain.dB == 0, "the edit is saved")
        held.gate.open()
        await held.task.value
        await studio.settle()
    }

    /// A cancel of the caller stops the read at its next block.
    @Test func aCancelStopsTheRead() async throws {
        let studio = try await package.open()
        let hold = Gate(at: 2)
        defer { hold.open() }
        studio.environment.loudnessBlock = { hold.waitOnce() }
        let work = try ReadWork.meter(from: 0, to: nil, tracks: [], step: nil).get()
        let read = Task { try await Self.read(work, studio) }
        await until("the read does not hold") { hold.isHeld }

        read.cancel()
        hold.open()

        #expect(try await read.value == .failure(.cancelled))
        await studio.settle()
    }

    /// A read during a take start gets the busy text, and no scan runs.
    @Test(arguments: ["silences", "loudness"]) func aReadDuringATakeIsRefused(tool: String) async throws {
        let studio = try await package.open()
        let blocks = OSAllocatedUnfairLock(initialState: 0)
        studio.environment.loudnessBlock = { blocks.withLock { $0 += 1 } }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        studio.isStarting = true

        let outcome = await send(folder.socket, tool, silences)

        studio.isStarting = false
        #expect(outcome == .reply(.result(text: AgentBusy.task.message(package: package.path), isError: true)))
        let count = blocks.withLock { $0 }
        #expect(count == 0, "the read scanned \(count) blocks")
        await studio.settle()
    }

    /// The end that a take start runs ends a held read, and the read gives the take text.
    @Test(arguments: ["meter", "loudness"]) func aTakeStartStopsAHeldRead(tool: String) async throws {
        let studio = try await package.open()
        let hold = Gate(at: 2)
        defer { hold.open() }
        studio.environment.loudnessBlock = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (socket, arguments) = (folder.socket, ["package": package.path] as [String: any Sendable])
        let call = Task { await send(socket, tool, arguments) }
        await until("the read does not hold") { hold.isHeld }

        let end = try #require(studio.exportEnd(), "a take start does not wait for the read")
        await end()
        hold.open()
        let outcome = await call.value

        let text = "Dirigible started a take, so the read stopped."
        #expect(outcome == .reply(.result(text: text, isError: true)), "\(outcome)")
        #expect(studio.exportEnd() == nil, "the read still runs after its end")
        await studio.settle()
    }

    /// The close of the window (`settle()`) ends a held read with its text, and `settle()`
    /// returns after the end of the read.
    @Test(arguments: ["meter", "loudness"]) func theCloseOfTheWindowStopsAHeldRead(tool: String) async throws {
        let studio = try await package.open()
        let hold = Gate(at: 2)
        defer { hold.open() }
        studio.environment.loudnessBlock = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (socket, arguments) = (folder.socket, ["package": package.path] as [String: any Sendable])
        let call = Task { await send(socket, tool, arguments) }
        await until("the read does not hold") { hold.isHeld }

        let settle = Task { await studio.settle() }
        await until("settle() does not start") { studio.settling }
        hold.open()
        await settle.value

        #expect(studio.readRuns.isEmpty, "a read runs after settle()")
        let outcome = await call.value
        let text = "The session window closed, so the read stopped."
        #expect(outcome == .reply(.result(text: text, isError: true)), "\(outcome)")
    }

    /// Sets a clip gain of -60 dB on `c1` while the write turn is held, so the files keep 0 dB
    /// until the gate opens.
    static func unsavedEdit(_ studio: Studio) async throws -> (gate: EventGate, task: Task<Void, Never>) {
        let held = await holdWriteTurn(studio)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setGain(Gain(dB: -60)!, clip: "c1")
        }
        return held
    }

    /// `work` through `Studio.readMix`, as `liveJob` runs it.
    static func read(_ work: ReadWork, _ studio: Studio) async throws -> Result<ReadOutput, ReadFailure> {
        try await studio.readMix { session, package, progress, isCancelled in
            Result { () throws(ReadFailure) in
                try work.read(session, package: package, progress: progress, isCancelled: isCancelled)
            }
        }
    }
}
