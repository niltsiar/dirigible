import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

extension EffectPreview {
    /// True when the engine renders manually, so it binds no output device.
    var rendersManually: Bool { graph?.engine.isInManualRenderingMode == true }
}

/// The preview of a clip render (decision 0054): the clip, the window and its source, the levels,
/// the loop of the Result or the Removed Sound, and the thread of the render. The engine renders
/// offline, and each noise render runs AUSoundIsolation.
@Suite(.packageFolder) struct EffectPreviewTests {
    func request(_ effects: [Effect]) -> ClipRenderRequest { ClipRenderRequest(Treatment(effects)!) }

    /// The 26 s mono noise file "f1" and the clip "c1" on "t1", by default of 3 s at 12 s.
    func fixture(offset: Int = 576_000, length: Int = 144_000) throws -> RenderFixture {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 1_248_000, level: 0.05, seed: 7)], track: "t1", clips: [("c1", offset, length)])
        return fixture
    }

    /// The session after a render of c1 for each request of `requests`, one level each.
    func rendered(_ fixture: RenderFixture, _ requests: [ClipRenderRequest]) throws -> Session {
        var session = fixture.package.session
        for request in requests {
            session = try renderRequest(
                ["c1"], request: request, of: session, in: fixture.package.url, freeBytes: { .max },
                isDownloaded: { _ in true }
            ).session
        }
        return session
    }

    /// A preview of the package of `fixture` that renders offline.
    func engine(_ fixture: RenderFixture) -> EffectPreview {
        let url = fixture.package.url
        return EffectPreview(package: { url }, output: .offline, rate: 48_000, ended: { _ in })
    }
}
