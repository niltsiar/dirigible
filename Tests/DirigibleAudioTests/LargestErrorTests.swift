import Testing

/// The error measures of the render tests on a channel with a NaN after its first frame.
struct LargestErrorTests {
    static let broken: [Float] = [0, 0.5, .nan, 0.5]

    @Test func aNaNIsTheLargestError() {
        #expect(maxError(Self.broken, [0, 0.5, 0.5, 0.5] as [Float]) == .infinity)
        #expect(maxError(Self.broken, [0, 0.5, 0.5, 0.5] as [Double]) == .infinity)
        let played = Played(left: Self.broken, right: [0, 0.5, 0.5, 0.5])
        let reference: [[Float]] = [[0, 0.5, 0.5, 0.5], [0, 0.5, 0.5, 0.5]]
        #expect(played.largestError(to: reference, first: 0, in: 0..<4) == .infinity)
    }

    @Test func theLargestErrorIsInAnyPlace() {
        #expect([0.1, 0.3, 0.2].largestError() == 0.3)
        #expect([Double]().largestError() == nil)
    }
}
