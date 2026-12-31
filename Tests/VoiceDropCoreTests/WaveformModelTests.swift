import Testing
@testable import VoiceDropCore

@Suite struct WaveformModelTests {
    @Test func startsFlat() {
        let m = WaveformModel()
        for b in m.bars(count: 18) { #expect(abs(b - 0.08) < 1e-9) }
    }

    @Test func attackIsFast() {
        var m = WaveformModel()
        m.push(1)
        m.tick()
        // newest history slot is smoothed 0.35; the rightmost bar reads index 0 with env 0.35
        let last = m.bars(count: 18).last!
        #expect(abs(last - 0.35 * 0.35 * 1.15) < 1e-6)
    }

    @Test func releaseIsSlow() {
        var m = WaveformModel()
        m.push(1)
        for _ in 0..<300 { m.tick() }
        m.push(0)
        m.tick()
        let last = m.bars(count: 18).last!
        #expect(abs(last - 0.88 * 0.35 * 1.15) < 1e-6)
    }

    @Test func middleBarIsTallestAndNoneAboveOne() {
        var m = WaveformModel()
        m.push(1)
        for _ in 0..<200 { m.tick() }
        let bars = m.bars(count: 18)
        #expect(bars.allSatisfy { $0 <= 1 && $0 >= WaveformModel.floor })
        let maxV = bars.max()!
        #expect(maxV == bars[8] || maxV == bars[9])
        #expect(bars[8] > bars[0])
        #expect(bars[9] > bars[17])
    }

    @Test func badLevelsAreClamped() {
        for level in [Float.nan, -1, 5, .infinity, -.infinity] {
            var m = WaveformModel()
            m.push(level)
            for _ in 0..<50 { m.tick() }
            for b in m.bars(count: 18) {
                #expect(b.isFinite && b >= 0.08 && b <= 1)
            }
        }
    }

    @Test func zeroAndOneBar() {
        var m = WaveformModel()
        #expect(m.bars(count: 0) == [])
        #expect(m.bars(count: -3) == [])
        m.push(1)
        m.tick()
        let one = m.bars(count: 1)
        #expect(one.count == 1)
        #expect(one[0].isFinite && one[0] >= 0.08 && one[0] <= 1)
    }

    @Test func tinyHistoryDoesNotCrash() {
        var m = WaveformModel(historyLength: 1)
        m.push(1)
        m.tick()
        #expect(m.bars(count: 40).count == 40)
        var z = WaveformModel(historyLength: 0)
        z.tick()
        #expect(z.bars(count: 5).count == 5)
    }

    @Test func historyScrollsToTheLeftEdge() {
        var m = WaveformModel()
        m.push(1)
        m.tick()
        m.push(0)
        var bars = m.bars(count: 18)
        #expect(bars[17] > 0.08)
        #expect(abs(bars[16] - 0.08) < 1e-9)
        m.tick()
        m.tick()
        bars = m.bars(count: 18)
        #expect(bars[16] > 0.08)
    }
}
