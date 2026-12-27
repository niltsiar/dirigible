import DirigibleCore
import Testing

@testable import DirigibleAudio

struct SegmentNameTests {
    @Test func theStemIsTheOnlyNameMaker() {
        #expect(SegmentName(take: 3, arm: 1, segment: 2).stem == "take3-1-2")
        #expect(SegmentName(fileName: "take3-1-2.caf")?.stem == "take3-1-2")
    }
}
