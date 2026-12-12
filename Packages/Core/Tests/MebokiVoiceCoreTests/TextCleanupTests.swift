import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct TextCleanupTests {
    let en = CleanupOptions(language: "en")
    let off = CleanupOptions(removeFillers: false, spokenPunctuation: false, language: "en")

    // MARK: Repeat glitches (always on)

    @Test(arguments: [
        ("f f f f f f", ""),
        ("Send it to me f f f f f f", "Send it to me"),
        ("Send it f f f f. Thanks.", "Send it. Thanks."),
        ("F F F F hello there.", "Hello there."),
        ("s s s", ""),
        ("I'm going to I'm going to I'm going to I'm going to finish.", "I'm going to finish."),
        ("the the the the end", "the end"),
    ])
    func glitchesGoEvenWithSwitchesOff(input: String, expected: String) {
        #expect(TextCleanup.clean(input, options: off) == expected)
    }

    @Test(arguments: [
        "Plan A, plan B.",
        "No, no, no, no.",
        "I had had enough.",
        "Bye bye.",
        "It is what it is.",
        "Call 1 1 1 1 now.",
        "f f",
        "Is it a a b or a b?",
    ])
    func realTextStaysWithSwitchesOff(text: String) {
        #expect(TextCleanup.clean(text, options: off) == text)
    }

    // MARK: Fillers and stutters

    @Test(arguments: [
        ("Um, so we went home.", "So we went home."),
        ("But um, yes, I'll give you a guinea.", "But yes, I'll give you a guinea."),
        ("I think, uh, that works.", "I think that works."),
        ("Well, um, I don't know.", "Well, I don't know."),
        ("It was, uhm, fine. Uh.", "It was fine."),
        ("We need, hmm, more time um.", "We need more time."),
        ("I I think so.", "I think so."),
        ("I I I think so.", "I think so."),
        ("The the report is done.", "The report is done."),
        ("Let's go to to the shop.", "Let's go to the shop."),
        ("Hmm.", ""),
        ("Taken and uh and so on.", "Taken and so on."),
        ("No s sorry, I meant it.", "No sorry, I meant it."),
        ("Plan B before lunch.", "Plan B before lunch."),
    ])
    func removesFillers(input: String, expected: String) {
        #expect(TextCleanup.clean(input, options: en) == expected)
    }

    @Test(arguments: [
        "I like um-brellas.",
        "The uh-huh was clear.",
        "Bye bye, see you.",
        "I had had enough.",
        "He said that that was fine.",
        "No, no, I meant Tuesday.",
        "Knock knock.",
        "The UMass campus is nice.",
        "Uhura was on the bridge.",
        "Erma called.",
        "We work very very hard.",
    ])
    func fillerFalsePositivesStay(text: String) {
        #expect(TextCleanup.clean(text, options: en) == text)
    }

    @Test func germanUmIsAWord() {
        let de = CleanupOptions(language: "de")
        #expect(TextCleanup.clean("Wir treffen uns um fünf Uhr.", options: de) == "Wir treffen uns um fünf Uhr.")
        #expect(TextCleanup.clean("Ähm, wir treffen uns, äh, morgen.", options: de) == "Wir treffen uns morgen.")
        // "die die" is a relative pronoun after an article: only English doubles collapse.
        #expect(TextCleanup.clean("Die Leute, die die Regeln machen.", options: de) == "Die Leute, die die Regeln machen.")
    }

    @Test func unknownLanguageReadsEnglishByItsWords() {
        let auto = CleanupOptions(language: nil)
        #expect(TextCleanup.clean("I think um we should go.", options: auto) == "I think we should go.")
        #expect(TextCleanup.clean("Wir treffen uns um fünf Uhr am Bahnhof.", options: auto)
                == "Wir treffen uns um fünf Uhr am Bahnhof.")
    }

    // MARK: Spoken punctuation

    @Test(arguments: [
        ("Hi comma how are you question mark", "Hi, how are you?"),
        ("Hi, comma, how are you? Question mark.", "Hi, how are you?"),
        ("Hi comma. How are you", "Hi, how are you"),
        ("I'm done period. See you tomorrow.", "I'm done. See you tomorrow."),
        ("Dear Anna comma new line thanks for the notes period", "Dear Anna,\nThanks for the notes."),
        ("First point. New paragraph. Second point.", "First point.\n\nSecond point."),
        ("Wow exclamation mark", "Wow!"),
        ("Three things colon apples, pears", "Three things colon apples, pears"),
        ("Three things colon. Apples, pears.", "Three things: Apples, pears."),
        ("Wait semicolon then go", "Wait; then go"),
        ("It is called quote Meboki end quote.", "It is called “Meboki”."),
        ("It calls, quoted, Meboki, end of quoted.", "It calls “Meboki”."),
        ("She said open quote I'm in close quote and left.", "She said “I'm in” and left."),
        ("He wrote quote. Ship it. End quote.", "He wrote “Ship it.”"),
        ("Paste new line now.", "Paste\nNow."),
        ("If quoted new character and quoted are inserted.", "If “new character” are inserted."),
        ("Bread and quoted prices.", "Bread and quoted prices."),
    ])
    func spokenPunctuation(input: String, expected: String) {
        #expect(TextCleanup.clean(input, options: en) == expected)
    }

    @Test(arguments: [
        "The trial period ends today.",
        "Put a comma here.",
        "We launched a new line of shoes.",
        "End it with a question mark.",
        "The period of time was short.",
        "She studies colon cancer.",
        "The Oxford comma matters.",
        "He quoted Shakespeare.",
        "The quote was long.",
    ])
    func punctuationWordsUsedAsWordsStay(text: String) {
        #expect(TextCleanup.clean(text, options: en) == text)
    }

    @Test func spokenPunctuationIsOff() {
        let o = CleanupOptions(spokenPunctuation: false, language: "en")
        #expect(TextCleanup.clean("Hi comma there", options: o) == "Hi comma there")
    }

    @Test func spokenPunctuationIsEnglishOnly() {
        let fr = CleanupOptions(language: "fr")
        #expect(TextCleanup.clean("Une virgule, un point final.", options: fr) == "Une virgule, un point final.")
    }

    // MARK: Your words

    @Test func yourWords() {
        let o = CleanupOptions(yourWords: ["Meboki", "ChatGPT", "Kubernetes", "IT", "Anna Lee"], language: "en")
        #expect(TextCleanup.clean("I use meboki daily.", options: o) == "I use Meboki daily.")
        #expect(TextCleanup.clean("Try Me Boki now.", options: o) == "Try Meboki now.")
        #expect(TextCleanup.clean("Ask chat GPT.", options: o) == "Ask ChatGPT.")
        #expect(TextCleanup.clean("Ask Chat-GPT, then.", options: o) == "Ask ChatGPT, then.")
        #expect(TextCleanup.clean("We run Kubernetis here.", options: o) == "We run Kubernetes here.")
        #expect(TextCleanup.clean("We run Mebocki here.", options: o) == "We run Meboki here.")
        #expect(TextCleanup.clean("Call anna lee today.", options: o) == "Call Anna Lee today.")
        // Common words keep their case; near misses only when written as a name mid-sentence.
        #expect(TextCleanup.clean("It works and it is fine.", options: o) == "It works and it is fine.")
        #expect(TextCleanup.clean("Mebocki said hi.", options: o) == "Mebocki said hi.")
        #expect(TextCleanup.clean("We took a mebocki.", options: o) == "We took a mebocki.")
    }

    @Test func emptyAndSpacing() {
        #expect(TextCleanup.clean("   ", options: en) == "")
        #expect(TextCleanup.clean("  Hello   world. ", options: en) == "Hello world.")
    }
}

@Suite struct HallucinationFilterTests {
    @Test(arguments: ["[BLANK_AUDIO]", "(wind blowing)", "[silence]", ".", "*music*", "♪ ♪"])
    func tagsAndPunctuationGo(text: String) {
        #expect(HallucinationFilter.filter(text, speechSeconds: 5) == "")
    }

    @Test func tagsInsideSpeechGo() {
        #expect(HallucinationFilter.filter("Hello [MUSIC] there (laughs) friend.", speechSeconds: 3)
                == "Hello there friend.")
        #expect(HallucinationFilter.filter("See the notes (page two).", speechSeconds: 3) == "See the notes (page two).")
    }

    @Test(arguments: ["you", "Thank you.", "so", "Thanks for watching!", "වැහ"])
    func madeUpOnNoise(text: String) {
        #expect(HallucinationFilter.filter(text, speechSeconds: 0) == "")
    }

    @Test func realShortSpeechStays() {
        #expect(HallucinationFilter.filter("Thank you.", speechSeconds: 0.8) == "Thank you.")
        #expect(HallucinationFilter.filter("Okay.", speechSeconds: 0.3) == "Okay.")
        #expect(HallucinationFilter.filter("We meet at five.", speechSeconds: 0.05) == "We meet at five.")
    }

    @Test func speechSecondsOnSteadyNoiseAndSpeechLikeAudio() {
        // Steady tone: no frame stands out from the floor.
        let hum: [Float] = (0..<32_000).map { i in Float(sin(Double(i) * 2 * Double.pi * 50 / 16_000)) * 0.05 }
        #expect(HallucinationFilter.speechSeconds(hum) < 0.05)
        #expect(HallucinationFilter.speechSeconds([Float](repeating: 0, count: 32_000)) == 0)
        // 0.5 s quiet, 1 s loud, 0.5 s quiet.
        let burst: [Float] = (0..<32_000).map { i -> Float in
            let s = Float(sin(Double(i) * 2 * Double.pi * 220 / 16_000))
            return (8_000..<24_000).contains(i) ? s * 0.2 : s * 0.001
        }
        #expect(abs(HallucinationFilter.speechSeconds(burst) - 1.0) < 0.05)
    }
}
