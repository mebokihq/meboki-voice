import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct LiveTextTests {
    @Test func waitsForEnoughAudio() {
        #expect(!LiveText.shouldRun(recordedSeconds: 0.5, lastPreviewSeconds: nil))
        #expect(LiveText.shouldRun(recordedSeconds: 1.0, lastPreviewSeconds: nil))
        #expect(!LiveText.shouldRun(recordedSeconds: 1.2, lastPreviewSeconds: 1.0))
        #expect(LiveText.shouldRun(recordedSeconds: 1.5, lastPreviewSeconds: 1.0))
    }

    @Test func showsShortTextWhole() {
        #expect(LiveText.line("Hello there", cutAtStart: false) == "Hello there")
        #expect(LiveText.line("  ", cutAtStart: false) == "")
    }

    @Test func keepsTheLastWholeWords() {
        let line = LiveText.line("one two three four five", cutAtStart: false, maxCharacters: 15)
        #expect(line == "…three four five")
    }

    @Test func dropsTheCutFirstWord() {
        #expect(LiveText.line("lo world again", cutAtStart: true) == "…world again")
        #expect(LiveText.line("lo", cutAtStart: true) == "")
    }

    @Test func cutsOneLongWord() {
        #expect(LiveText.line("abcdefghij", cutAtStart: false, maxCharacters: 5) == "…ghij")
    }
}
