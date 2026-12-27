import DirigibleAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Replace in Save as Template (decision 0079, code gate 1 item 1): a held package never moves, and the old
/// template leaves only after the new one is saved.
extension SaveTemplateTests {
    /// A window holds the key of the old template and no lock: here its open failed, as while an open runs.
    /// Replace does not move the package of that window.
    @Test func replaceRefusesATemplateWhoseWindowHasNoLock() async throws {
        let old = try await existing("Show", tracks: 1)
        let unreadable = Data("not a session".utf8)
        try unreadable.write(to: old.appending(path: "session.xml"))
        let holder = await app.open(old)
        await until("the open of the unreadable template fails") {
            if case .failed = holder.phase { true } else { false }
        }
        let (model, _) = try await window()
        panels.name = "Show"
        panels.replace = true

        await model.saveAsTemplate()

        #expect(model.alert == .templateOpen("Show"), "a window with the key and no lock keeps Replace off")
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty, "nothing went to the Trash")
        #expect(FileManager.default.contents(atPath: old.appending(path: "session.xml").path) == unreadable)
        await model.close()
        await holder.close()
    }

    /// A save that stops after Replace keeps the old template, and nothing goes to the Trash.
    @Test func aStoppedSaveKeepsTheOldTemplate() async throws {
        let old = try await existing("Show", tracks: 1)
        let before = try Data(contentsOf: old.appending(path: "session.xml"))
        let (model, studio) = try await window(tracks: 1, seconds: 40)
        studio.environment.templateCanClone = { _, _ in false }
        let gate = Gate()
        defer { gate.open() }
        studio.environment.templateWritten = { _, _ in gate.waitOnce() }
        panels.name = "Show"
        panels.replace = true

        let save = Task { await model.saveAsTemplate() }
        await until("the copy holds in a write") { gate.isHeld }
        studio.cancelExport()
        gate.open()
        await save.value

        #expect(FileManager.default.contents(atPath: old.appending(path: "session.xml").path) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty, "nothing went to the Trash")
        #expect(try FileManager.default.contentsOfDirectory(atPath: templates.path) == ["Show.dirigible"])
        #expect(model.alert == nil, "Cancel shows no alert")
        await model.close()
    }

    /// The claim rename fails too: the new template stays in its folder, and the alert names the Trash and the
    /// path of the new template.
    @Test func aFailedRenameWithNoSwapKeepsTheNewTemplate() async throws {
        _ = try await existing("Show", tracks: 1)
        let (model, _) = try await window()
        app.templatePanels.renames.swap = { _, _ in ENOTSUP }
        app.templatePanels.renames.exclusive = { _, _ in ENOTSUP }
        app.templatePanels.renames.plain = { _, _ in EIO }
        panels.name = "Show"
        panels.replace = true

        await model.saveAsTemplate()

        guard case .templateNewKept(let name, let path) = model.alert else {
            Issue.record("the alert is \(String(describing: model.alert))")
            return await model.close()
        }
        let kept = URL(filePath: path)
        defer { try? FileManager.default.removeItem(at: kept.deletingLastPathComponent()) }
        #expect(name == "Show")
        #expect(kept.lastPathComponent == "Show.dirigible")
        #expect(try Session(contentsOf: kept).tracks.map(\.id.rawValue) == ["t1", "t2", "t3"], "the new one stays")
        #expect(try Session(contentsOf: trash.appending(path: "Show.dirigible")).tracks.map(\.id.rawValue) == ["t1"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: templates.path) == [], "no claim stays")
        await model.close()
    }

    /// The Trash move and the swap back fail: the new template is at the name, and the alert gives the path of
    /// the old one, which stays in its folder.
    @Test func aFailedSwapBackKeepsTheOldTemplate() async throws {
        _ = try await existing("Show", tracks: 1)
        let (model, _) = try await window()
        trashFails.withLock { $0 = true }
        let swaps = OSAllocatedUnfairLock(initialState: 0)
        app.templatePanels.renames.swap = { from, to in
            guard
                swaps.withLock({
                    $0 += 1
                    return $0
                }) == 1
            else { return EIO }
            return renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
        }
        panels.name = "Show"
        panels.replace = true

        await model.saveAsTemplate()

        guard case .templateOldKept(let name, let path) = model.alert else {
            Issue.record("the alert is \(String(describing: model.alert))")
            return await model.close()
        }
        let kept = URL(filePath: path)
        defer { try? FileManager.default.removeItem(at: kept.deletingLastPathComponent()) }
        #expect(name == "Show")
        #expect(try templateTracks("Show") == ["t1", "t2", "t3"], "the name holds the new template")
        #expect(try Session(contentsOf: kept).tracks.map(\.id.rawValue) == ["t1"], "the old one stays")
        await model.close()
    }
}
