import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct LevelMeterTests {
    @Test func startsFlat() {
        let m = LevelMeter(count: 18)
        #expect(m.values.count == 18)
        #expect(m.heights().allSatisfy { $0 == 4 })
    }

    @Test func mapsDecibels() {
        let m = LevelMeter(floorDB: -60, ceilingDB: -20)
        #expect(m.normalized(0) == 0)
        #expect(m.normalized(0.001) == 0)  // -60 dBFS
        #expect(m.normalized(0.1) == 1)  // -20 dBFS
        #expect(abs(m.normalized(0.01) - 0.5) < 0.001)  // -40 dBFS
        #expect(m.normalized(1) == 1)
    }

    @Test func risesAtOnceAndFallsSlowly() {
        var m = LevelMeter(count: 4, floorDB: -60, ceilingDB: -20, release: 0.5)
        m.push(rms: 0.1)
        #expect(m.values.last == 1)
        m.push(rms: 0)
        #expect(m.values.last == 0.5)
        m.push(rms: 0)
        #expect(m.values.last == 0.25)
        #expect(m.values == [0, 1, 0.5, 0.25])
    }

    @Test func scrollsAndResets() {
        var m = LevelMeter(count: 3, floorDB: -60, ceilingDB: -20, release: 1)
        for _ in 0..<5 { m.push(rms: 0.1) }
        #expect(m.values == [1, 1, 1])
        #expect(m.heights(minHeight: 4, maxHeight: 20) == [20, 20, 20])
        m.reset()
        #expect(m.values == [0, 0, 0])
    }

    @Test func words() {
        #expect(DictationWords.clock(0) == "0:00")
        #expect(DictationWords.clock(7.9) == "0:07")
        #expect(DictationWords.clock(65) == "1:05")
        #expect(DictationWords.clock(720) == "12:00")
        #expect(DictationWords.inserted(1) == "Inserted 1 word")
        #expect(DictationWords.inserted(12) == "Inserted 12 words")
        #expect(DictationWords.elapsed(0.36) == "in 0.4 s")
    }
}
