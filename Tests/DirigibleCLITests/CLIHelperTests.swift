import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCLI
@testable import DirigibleMCP

/// The helper of CLI.swift waits for a child process with no thread of the concurrency pool, and
/// runs at most the bound of its slots. Each hold test has its own slots, so the other suites
/// cannot delay its children.
struct CLIHelperTests {
    /// As many children as the pool is wide wait for a release file. The test writes the file only
    /// after every child started. A helper that holds a pool thread for each child leaves no
    /// thread for this test, so the children end at the hang bound of the helper.
    @Test func manyChildrenHoldNoPoolThread() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount
        let statuses = try await holdChildren(count, Slots(bound: count)) { started in
            await untilHolds("every child starts") { started() == count }
        }
        #expect(statuses == Array(repeating: 0, count: count))
    }

    /// Two children more than the bound wait for a release file. The bound starts, and the other
    /// two wait for a slot until the release.
    @Test func theHelperRunsAtMostTheBoundOfChildren() async throws {
        let bound = ProcessInfo.processInfo.activeProcessorCount
        let slots = Slots(bound: bound)
        let statuses = try await holdChildren(bound + 2, slots) { started in
            guard await untilHolds("every slot is taken", { started() >= bound }),
                await untilHolds("two children wait for a slot", { slots.waiting == 2 })
            else { return }
            #expect(slots.peak == bound)
            #expect(started() == bound)
        }
        #expect(statuses == Array(repeating: 0, count: bound + 2))
    }

    /// A freed slot goes to a waiting child before each earlier waiter of `waitsLast`, so a short
    /// test does not queue behind the children of a fuzz test.
    @Test func aChildThatWaitsLastLetsEachOtherChildGoFirst() async throws {
        let slots = Slots(bound: 1)
        await slots.started()
        let order = OSAllocatedUnfairLock<[String]>(initialState: [])
        @Sendable func take(_ name: String) async {
            await slots.started()
            order.withLock { $0.append(name) }
            slots.ended()
        }
        async let last: Void = Slots.$waitsLast.withValue(true) { await take("last") }
        await untilHolds("the last child waits") { slots.waiting == 1 }
        async let first: Void = take("first")
        await untilHolds("both children wait") { slots.waiting == 2 }
        slots.ended()
        _ = await (last, first)
        #expect(order.withLock { $0 } == ["first", "last"])
    }

    /// A3: `dirigible apps` writes one line for each app: the bundle ID, the name with no tab
    /// or line break, and 1 when a process of the app plays.
    @Test func theAppsLinesHaveThreeFields() {
        let apps = [
            RunningApp(
                bundleID: "com.google.Chrome", name: "Google\tChrome", path: "/A", playing: true, processes: [1]),
            RunningApp(bundleID: "us.zoom.xos", name: "zoom\nus", path: "/B", playing: false, processes: [2]),
        ]
        #expect(appLines(apps) == "com.google.Chrome\tGoogle Chrome\t1\nus.zoom.xos\tzoom us\t0\n", "the apps lines")
    }

    /// W2: `dirigible devices` and the `devices` tool write one line for each device: the UID, the
    /// name with no tab or line break, the channels, and the rate, with its fraction when it has one.
    @Test func theDeviceLinesHaveFourFields() throws {
        let devices = try [
            #require(
                InputDevice(
                    uid: "BuiltIn", name: "Mac\tMic\nA", nominalRate: 48_000, availableRates: [48_000...48_000],
                    channelsPerBuffer: [1], latency: 0)),
            #require(
                InputDevice(
                    uid: "USB", name: "Desk", nominalRate: 44_099.5, availableRates: [44_099.5...44_099.5],
                    channelsPerBuffer: [1, 1], latency: 0)),
        ]
        #expect(deviceLines(devices) == "BuiltIn\tMac Mic A\t1\t48000\nUSB\tDesk\t2\t44099.5\n")
        #expect(deviceLines([]).isEmpty && appLines([]).isEmpty, "the command writes no line for an empty list")
    }

    /// The tools name an empty list, and with no process taps (macOS 14.0 and 14.1) the `apps`
    /// tool gives the cause, not an empty list (code gate 1 items 8 and 9).
    @Test func theToolTextsNameAnEmptyList() throws {
        let device = try #require(
            InputDevice(
                uid: "BuiltIn", name: "Mic", nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [1], latency: 0))
        let app = RunningApp(bundleID: "us.zoom.xos", name: "zoom", path: "/B", playing: false, processes: [2])
        #expect(deviceText([]) == "No input devices." && deviceText([device]) == deviceLines([device]))
        #expect(
            appText([], tapsAvailable: true) == "No apps." && appText([app], tapsAvailable: true) == appLines([app]))
        #expect(appText([app], tapsAvailable: false) == appSourcesUnavailableMessage)
    }

    /// A9: one warning line for each silent app track, in arm order. It does not change the exit
    /// code: the track has a clip (row 13:38, "silence line exit code").
    @Test func theSilenceLineNamesTheTrackAndTheApp() {
        #expect(
            silenceWarnings(["t2": "zoom.us", "t1": "Microsoft Teams"], armed: ["t1", "t3", "t2"]) == [
                "track \"t1\" got only silence from Microsoft Teams; check System Audio Recording in Privacy & Security.",
                "track \"t2\" got only silence from zoom.us; check System Audio Recording in Privacy & Security.",
            ], "the silence lines")
    }

    /// P17: one warning line for each armed track with a late start of a pre-roll take, in arm
    /// order. It does not change the exit code: the track has a clip.
    @Test func theLateStartLineNamesTheTrack() {
        #expect(
            lateStartWarnings(["t2", "t1"], armed: ["t1", "t3", "t2"]) == [
                "track \"t1\" started recording late, so the start of the take is missing from it.",
                "track \"t2\" started recording late, so the start of the take is missing from it.",
            ])
    }

    /// A child past the hang bound gets SIGTERM, and the wait records its command with the bound.
    @Test func aChildPastTheHangBoundIsEnded() async throws {
        let end = try await endedAtTheBound("exec sleep 3600")

        #expect(end.timedOut && end.signaled && end.status == SIGTERM, "\(end)")
    }

    /// A child that ignores SIGTERM gets SIGKILL after the grace time, so a hung child that traps
    /// the signal leaves no process behind. The bound starts after the child set its trap.
    @Test func aChildThatIgnoresTermIsKilledAtTheBound() async throws {
        let end = try await endedAtTheBound("trap '' TERM; touch \"$0\"; exec sleep 3600", writes: true)

        #expect(end.timedOut && end.signaled && end.status == SIGKILL, "\(end)")
    }

    /// A child that never writes its `ready` file ends at the failure of that wait. It gets no
    /// second bound: the only issue is the one of the file, and not `ends (hang bound 3.0 seconds)`.
    @Test func aChildThatWritesNoReadyFileEndsAtTheReadyBound() async throws {
        let folder = try newFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "stdout")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let process = childProcess(URL(filePath: "/bin/sh"), ["-c", "exec sleep 3600"], in: folder)
        var end: ChildEnd?
        await WaitSettings.$bound.withValue(.seconds(3)) {
            await withKnownIssue {
                end = try? await launch(
                    process, output: output, errors: nil, ready: folder.appending(path: "ready"),
                    readyBound: .seconds(1))
            } matching: { issue in
                issue.description.contains(" writes ready (hang bound 1.0 seconds)")
            }
        }

        let ended = try #require(end)
        #expect(ended.timedOut && ended.signaled && ended.status == SIGTERM, "\(ended)")
    }

    /// An open child writes its WAIT line with the test name while it runs.
    @Test func anOpenChildWritesItsWaitLine() async throws {
        let folder = try newFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = folder.appending(path: "release")
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        defer { FileManager.default.createFile(atPath: release.path, contents: nil) }

        let status: Int32? = await WaitSettings.$reportAge.withValue(.seconds(1)) {
            await WaitSettings.$sink.withValue({ line in lines.withLock { $0.append(line) } }) {
                async let result = dirigible(shell: "while [ ! -e \"$0\" ]; do sleep 0.05; done", release.path)
                await untilHolds("the child writes its WAIT line") {
                    lines.withLock { lines in
                        lines.contains {
                            $0.hasPrefix("anOpenChildWritesItsWaitLine() WAIT child ") && $0.hasSuffix(" ends")
                        }
                    }
                }
                FileManager.default.createFile(atPath: release.path, contents: nil)
                return try? await result.status
            }
        }

        #expect(status == 0)
    }

    /// A `waitpid` failure is an issue with the errno, not a false return that lets the caller skip
    /// its asserts. The parent of the test process is not a child of it, so `waitpid` gives ECHILD.
    @Test func aFailedWaitpidRecordsAnIssue() async {
        var status: Int32 = 0
        var ended = true
        await withKnownIssue {
            ended = await waitForExit(getppid(), &status, "the parent ends")
        } matching: { issue in
            issue.description.contains("waitpid") && issue.description.contains("errno \(ECHILD)")
        }

        #expect(!ended)
    }

    /// A child that exits before the helper waits still wakes the helper: a lost wake-up would
    /// hang the run.
    @Test func aChildThatExitsAtOnceWakesTheHelper() async throws {
        var wrong = 0
        for _ in 0..<200 {
            if try await dirigible(shell: "exit 3").status != 3 { wrong += 1 }
        }
        #expect(wrong == 0)
    }

    /// A child runs in the new temporary folder of its launcher, not in the working folder of the
    /// test process (the repo), so a red test that writes a relative path writes nothing there.
    @Test func aChildRunsInItsOwnTemporaryFolder() async throws {
        let result = try await dirigible(shell: "pwd -P")
        let folder = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        // The launcher deletes its folder before the assert, and Foundation does not resolve a
        // deleted path, so only the expected side goes through realpath: /var is /private/var.
        let temporary = try realPath(TestTemp.root.path)
        let working = try realPath(FileManager.default.currentDirectoryPath)
        #expect(result.status == 0)
        #expect(folder.hasPrefix(temporary + "/dirigible-run-"), "the child ran in \(folder)")
        #expect(folder != working)
    }
}

private func newFolder() throws -> URL {
    let folder = TestTemp.root.appending(path: "CLIHelperTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// Runs `/bin/sh -c script` through `launch` at a hang bound of 3 s, and expects the one issue of
/// the wait at the bound. With `writes`, the script writes the file `$0`, and the bound starts when
/// it shows. The bound counts the run of the child, never the spawn.
private func endedAtTheBound(_ script: String, writes: Bool = false) async throws -> ChildEnd {
    let folder = try newFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let output = folder.appending(path: "stdout")
    let ready = folder.appending(path: "ready")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let process = childProcess(URL(filePath: "/bin/sh"), ["-c", script, ready.path], in: folder)
    var end: ChildEnd?
    await WaitSettings.$bound.withValue(.seconds(3)) {
        await withKnownIssue {
            end = try? await launch(process, output: output, errors: nil, ready: writes ? ready : nil)
        } matching: { issue in
            issue.description.contains(" ends (hang bound 3.0 seconds)")
        }
    }
    return try #require(end)
}

/// The path of `path` with each symbolic link resolved, from `realpath(3)`. The path must exist.
private func realPath(_ path: String) throws -> String {
    guard let resolved = realpath(path, nil) else { throw CocoaError(.fileNoSuchFile) }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// Starts `count` children through the helper with `slots`. Each writes its marker file, then
/// waits for the release file. `whileHeld` gets the count of markers; after it, the release file
/// is written. Returns the exit status of each child.
private func holdChildren(
    _ count: Int, _ slots: Slots, whileHeld: (_ started: () -> Int) async throws -> Void
) async throws -> [Int32] {
    let folder = TestTemp.root.appending(path: "CLIHelperTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let release = folder.appending(path: "release")
    let script = "touch \"$0\"; while [ ! -e \"$1\" ]; do sleep 0.05; done"

    return try await withThrowingTaskGroup(of: Int32.self) { group in
        for child in 0..<count {
            group.addTask {
                try await dirigible(
                    shell: script, folder.appending(path: "started-\(child)").path, release.path,
                    slots: slots
                )
                .status
            }
        }
        func started() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasPrefix("started-") }.count
        }
        do {
            defer { FileManager.default.createFile(atPath: release.path, contents: nil) }
            try await whileHeld(started)
        }
        return try await group.reduce(into: []) { $0.append($1) }
    }
}
