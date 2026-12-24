import AppKit
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The Preview of the Reduce Bleed sheet when the sheet closes or its reference changes (criterion C8 of
/// the release-9-hardening run).
extension ReduceBleedWindowTests {
    /// The sheet on the clip c2 with the app track t4 as its reference, and the count of the Preview
    /// calls that resolved. The file `f1` is no take file, so each resolve refuses with `noTakeTime`.
    func openSheet() async throws -> (
        model: SessionWindow, draft: ReduceBleedDraft, resolves: OSAllocatedUnfairLock<Int>
    ) {
        let (model, studio, _, _) = try await open()
        let resolves = OSAllocatedUnfairLock(initialState: 0)
        studio.environment.effectPreviewResolved = { resolves.withLock { $0 += 1 } }
        model.timeline.selection = set("c2")
        model.run(.reduceBleed)
        let draft = try #require(model.debleedDraft)
        try #require(draft.reference == "t4")
        return (model, draft, resolves)
    }

    /// C8 a: a Preview that starts after Cancel, from the task of a click before it, resolves nothing.
    /// Near input: with the sheet open, it resolves.
    @Test func aPreviewAfterCancelStartsNothing() async throws {
        let (model, draft, resolves) = try await openSheet()
        await model.previewDebleed(draft, listen: .result)
        #expect(resolves.withLock { $0 } == 1, "the Preview of the open sheet")

        model.cancelDebleed()
        await model.previewDebleed(draft, listen: .result)

        #expect(resolves.withLock { $0 } == 1, "a Preview started after Cancel")
        await model.close()
    }

    /// C8 b: a Preview that starts after Reduce Bleed closed the sheet resolves nothing.
    @Test func aPreviewAfterApplyStartsNothing() async throws {
        let (model, draft, resolves) = try await openSheet()

        model.applyDebleed(draft)
        #expect(model.debleedDraft == nil && model.importJob != nil, "the sheet closed and the render started")
        await model.previewDebleed(draft, listen: .result)

        #expect(resolves.withLock { $0 } == 0, "a Preview started after Reduce Bleed")
        await until("the render ends") { model.importJob == nil }
        await model.close()
    }

    /// C8 d: the refusal of a Preview against t4 that comes after the user chose t1 in the popup gives no
    /// line. Near input: with no new choice, the draft has the refusal.
    @Test func aRefusalStaysWithItsReference() async throws {
        let (model, draft, _) = try await openSheet()
        await model.previewDebleed(draft, listen: .result)
        #expect(model.debleedDraft?.refusal == .noTakeTime(clip: "c2"), "the refusal of the shown reference")

        model.studio?.environment.effectPreviewResolved = { [weak model] in model?.debleedDraft?.select("t1") }
        await model.previewDebleed(draft, listen: .result)

        #expect(model.debleedDraft?.reference == "t1", "the user chose t1 during the resolve")
        #expect(
            model.debleedDraft?.refusal == nil && model.debleedDraft?.previewFault == nil,
            "the refusal of t4 shows on t1")
        await model.close()
    }

    /// C8 e: another reference that the user chooses while the first Preview resolves starts the Preview
    /// of that reference, and its refusal shows. Fail: no second resolve and no line.
    @Test func aNewReferenceInTheFirstResolveStartsItsPreview() async throws {
        let (model, draft, resolves) = try await openSheet()
        let studio = try #require(model.studio)
        let host: NSView = NSHostingView(rootView: ReduceBleedSheet(model: model, studio: studio, draft: draft))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        await until("the sheet shows") {
            host.layoutSubtreeIfNeeded()
            return !host.subviews.isEmpty
        }
        studio.environment.effectPreviewResolved = { [weak model, weak host] in
            let call = resolves.withLock { count in
                count += 1
                return count
            }
            guard call == 1 else { return }
            model?.debleedDraft?.select("t1")
            await until("the Preview of t1 resolves") {
                host?.layoutSubtreeIfNeeded()
                return resolves.withLock { $0 } > 1
            }
        }

        await model.previewDebleed(draft, listen: .result)

        #expect(resolves.withLock { $0 } > 1, "the choice of t1 started no Preview")
        await until("the refusal of t1 shows") { model.debleedDraft?.refusal != nil }
        #expect(model.debleedDraft?.reference == "t1" && model.debleedDraft?.refusal == .noTakeTime(clip: "c2"))
        window.close()
        await model.close()
    }
}
