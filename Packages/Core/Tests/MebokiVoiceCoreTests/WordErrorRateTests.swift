import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct WordErrorRateTests {
    @Test func identicalAfterNormalizing() {
        let e = WordErrorRate.compute(reference: "HE SAID HELLO TO TWO MEN", hypothesis: "He said, “Hello” to 2 men.")
        #expect(e.errors == 0)
        #expect(e.referenceWords == 6)
    }

    @Test func countsEachEditKind() {
        let e = WordErrorRate.align(reference: ["a", "b", "c", "d"], hypothesis: ["a", "x", "c", "d", "e"])
        #expect(e.substitutions == 1)
        #expect(e.insertions == 1)
        #expect(e.deletions == 0)
        #expect(e.rate == 0.5)
        let d = WordErrorRate.align(reference: ["a", "b", "c"], hypothesis: ["a", "c"])
        #expect(d.deletions == 1 && d.errors == 1)
    }

    @Test func emptySides() {
        #expect(WordErrorRate.compute(reference: "", hypothesis: "").rate == 0)
        #expect(WordErrorRate.compute(reference: "", hypothesis: "Thanks for watching.").rate == 1)
        #expect(WordErrorRate.compute(reference: "one two", hypothesis: "").deletions == 2)
    }

    @Test func keepsApostrophesInsideWordsAndAccents() {
        #expect(TranscriptNormalizer.words("Don't 'quote' me — über-schön!", language: "de")
                == ["don't", "quote", "me", "über", "schön"])
    }

    @Test func spellsSmallNumbersInEnglishOnly() {
        #expect(TranscriptNormalizer.words("105 and 40") == ["one", "hundred", "five", "and", "forty"])
        #expect(TranscriptNormalizer.words("1984") == ["1984"])
        #expect(TranscriptNormalizer.words("40", language: "de") == ["40"])
    }

    @Test func sumsErrors() {
        let total = WordErrors(substitutions: 1, referenceWords: 4) + WordErrors(deletions: 2, referenceWords: 6)
        #expect(total.errors == 3 && total.referenceWords == 10)
        #expect(total.rate == 0.3)
    }
}

@Suite struct AudioLevelTests {
    @Test func silenceAndTone() {
        #expect(AudioLevel.isNearSilent([Float](repeating: 0, count: 16_000)))
        let tone = (0..<16_000).map { Float(sin(Double($0) * 0.1)) * 0.3 }
        #expect(!AudioLevel.isNearSilent(tone))
        // Quiet speech around -50 dBFS (a quiet microphone) still goes to the engine.
        #expect(!AudioLevel.isNearSilent(tone.map { $0 * 0.01 }))
        #expect(abs(AudioLevel.rms(tone) - Float(0.3 / 2.0.squareRoot())) < 0.01)
        #expect(AudioLevel.decibels(0) == -100)
    }
}

@Suite struct CatalogTests {
    @Test func idsAreUniqueAndRecommendedListed() {
        #expect(Set(Catalog.all.map(\.id)).count == Catalog.all.count)
        #expect(Catalog.model(id: Catalog.recommended.id) == Catalog.recommended)
        #expect(LanguageSupport.european25Codes.count == 25)
        #expect(LanguageSupport.european25.supports("de"))
        #expect(!LanguageSupport.european25.supports("ja"))
    }
}
