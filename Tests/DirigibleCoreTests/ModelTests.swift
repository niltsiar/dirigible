import DirigibleCore
import Testing

struct ModelTests {
    @Test func gainRefusesValuesThatAreNotFinite() {
        #expect(Gain(dB: .nan) == nil)
        #expect(Gain(dB: .infinity) == nil)
        #expect(Gain(dB: -.infinity) == nil)
        #expect(Gain(dB: -6.5)?.dB == -6.5)
        #expect(Gain.zero.dB == 0)
    }
}
