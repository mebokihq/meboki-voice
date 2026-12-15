import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct TimeSavedTests {
    @Test func oneDictationSavesTypingMinusSpeaking() {
        // 40 words at 40 wpm = 60 s of typing; spoken in 15 s.
        #expect(TimeSaved.saved(words: 40, spokenSeconds: 15) == 45)
        #expect(TimeSaved.saved(words: 0, spokenSeconds: 5) == 0)
        // Slow speech never counts as time lost.
        #expect(TimeSaved.saved(words: 2, spokenSeconds: 30) == 0)
    }

    @Test func addingSumsPerDictation() {
        let t = TimeSaved().adding(words: 40, spokenSeconds: 15).adding(words: 2, spokenSeconds: 30)
        #expect(t.words == 42)
        #expect(t.spokenSeconds == 45)
        #expect(t.savedSeconds == 45)
        #expect(TimeSaved().adding(words: 0, spokenSeconds: 9) == TimeSaved())
        #expect(TimeSaved().adding(words: 10, spokenSeconds: .nan).spokenSeconds == 0)
    }

    @Test func showsFromFiveMinutes() {
        #expect(!TimeSaved(savedSeconds: 299).shows)
        #expect(TimeSaved(savedSeconds: 300).shows)
    }

    @Test func formats() {
        #expect(TimeSaved.format(seconds: 59) == "0 min")
        #expect(TimeSaved.format(seconds: 12 * 60 + 30) == "12 min")
        #expect(TimeSaved.format(seconds: 3600) == "1 h")
        #expect(TimeSaved.format(seconds: 3600 + 5 * 60) == "1 h 5 min")
        #expect(TimeSaved.format(seconds: 14 * 3600 + 40 * 60) == "14 h")
    }

    @Test func storageRoundTripAndBadData() {
        let t = TimeSaved(words: 4310, spokenSeconds: 1900, savedSeconds: 4565)
        #expect(TimeSaved.decode(t.encoded) == t)
        #expect(TimeSaved.decode(nil) == TimeSaved())
        #expect(TimeSaved.decode(Data("nope".utf8)) == TimeSaved())
    }
}
