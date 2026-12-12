import Foundation

/// What Settings › Text turns on (design_code.md §5.5).
public struct CleanupOptions: Sendable, Equatable {
    /// Drop "um", "uh" and stutters ("I I think" → "I think").
    public var removeFillers: Bool
    /// "comma", "period", "new line" … become the mark (English).
    public var spokenPunctuation: Bool
    /// The user's spellings of names and terms (Settings › Text › Your words).
    public var yourWords: [String]
    /// ISO 639-1 code of the speech (set in Settings or detected by the engine), or nil when unknown.
    public var language: String?

    public init(removeFillers: Bool = true, spokenPunctuation: Bool = true, yourWords: [String] = [],
                language: String? = nil) {
        self.removeFillers = removeFillers
        self.spokenPunctuation = spokenPunctuation
        self.yourWords = yourWords
        self.language = language
    }
}

/// The text clean-up after transcription (PLAN §6.2 step 5): pure functions, no audio. The order is fixed:
/// fillers, repeat glitches (always) and stutters, spoken punctuation, Your words, spacing.
/// `HallucinationFilter` runs before this, on the transcript and its audio.
public enum TextCleanup {
    /// The whole clean-up of one dictation: `HallucinationFilter` on the transcript and its audio, then `clean`.
    public static func process(_ transcript: String, samples: [Float], options: CleanupOptions) -> String {
        clean(HallucinationFilter.filter(transcript, samples: samples), options: options)
    }

    public static func clean(_ text: String, options: CleanupOptions = CleanupOptions()) -> String {
        var t = Tokens(text)
        guard !t.items.isEmpty else { return "" }
        let english = isEnglish(text, language: options.language)
        // Fillers first, so "and uh and so on" becomes a stutter the next step sees.
        if options.removeFillers { t.removeFillers(language: options.language, english: english) }
        t.collapseRepeats(stutters: options.removeFillers, english: english)
        if options.spokenPunctuation, english { t.applySpokenPunctuation() }
        if !options.yourWords.isEmpty { t.applyYourWords(options.yourWords) }
        return t.rendered()
    }

    /// The speech is English: the language is set or detected as English, or (unknown) the text reads as
    /// English by its common words. Language-specific rules (spoken punctuation, "um", stutters) need it.
    public static func isEnglish(_ text: String, language: String?) -> Bool {
        if let language { return language == "en" }
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard !words.isEmpty else { return false }
        let hits = words.filter { englishCommon.contains($0) }.count
        // Short commands ("comma", "new line") have few common words; any hit or an all-ASCII short text counts.
        if words.count <= 3 { return hits > 0 || words.allSatisfy { $0.allSatisfy(\.isASCII) } }
        return Double(hits) / Double(words.count) >= 0.2
    }

    static let englishCommon: Set<String> = [
        "the", "a", "an", "and", "or", "but", "to", "of", "in", "on", "at", "for", "with", "is", "are", "was",
        "were", "be", "it", "this", "that", "i", "you", "we", "they", "he", "she", "my", "your", "our", "not",
        "do", "does", "did", "have", "has", "had", "will", "would", "can", "could", "should", "so", "if", "what",
        "how", "why", "when", "where", "there", "here", "from", "about", "just", "me", "it's", "i'm", "don't",
        "let's", "please", "thanks", "yes", "no", "okay", "hi", "hello", "new", "line", "comma", "period",
    ]
}

/// A word with the punctuation around it: `“Hello,` is lead `“`, core `Hello`, trail `,`. A line break from
/// spoken punctuation is a token of its own (`isBreak`).
struct Token: Equatable {
    var lead = ""
    var core = ""
    var trail = ""
    var isBreak: Bool { core.first == "\n" }
    var key: String { core.lowercased() }
    var raw: String { lead + core + trail }
    /// Ends a sentence: `.`, `?`, `!` or `…` in the trailing punctuation.
    var endsSentence: Bool { isBreak || trail.contains { ".?!…".contains($0) } }

    init(lead: String = "", core: String, trail: String = "") {
        self.lead = lead
        self.core = core
        self.trail = trail
    }

    static let leadChars: Set<Character> = ["\"", "'", "“", "‘", "(", "[", "¿", "¡", "«", "„"]
    static let trailChars: Set<Character> = [".", ",", "!", "?", ";", ":", "…", "\"", "'", "”", "’", ")", "]", "»"]

    init(piece: Substring) {
        var s = piece[...]
        while let c = s.first, Token.leadChars.contains(c) { lead.append(c); s = s.dropFirst() }
        var tail = ""
        while let c = s.last, Token.trailChars.contains(c) { tail.insert(c, at: tail.startIndex); s = s.dropLast() }
        core = String(s)
        trail = tail
        // All punctuation ("." on its own): keep it as trailing punctuation.
        if core.isEmpty, !lead.isEmpty { trail = lead + trail; lead = "" }
    }
}

struct Tokens {
    var items: [Token]

    init(_ text: String) {
        items = text.split(whereSeparator: { $0.isWhitespace }).map(Token.init(piece:))
    }

    /// Words joined by single spaces, no space before a line break or after one.
    func rendered() -> String {
        var out = ""
        for t in items {
            if t.isBreak {
                while out.last == " " { out.removeLast() }
                out += t.core
            } else if t.raw.isEmpty {
                continue
            } else {
                if !out.isEmpty, out.last != "\n" { out += " " }
                out += t.raw
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The token starts a sentence: first, or after one that ends a sentence.
    func startsSentence(_ i: Int) -> Bool {
        i == 0 || items[i - 1].endsSentence
    }

    // MARK: Removing words

    /// Removes `items[range]` and keeps the text right: sentence-end punctuation of the last removed word moves to
    /// the word before (when it has none), and a removed sentence start gives its capital to the next word.
    mutating func remove(_ range: Range<Int>) {
        guard !range.isEmpty else { return }
        let first = items[range.lowerBound], last = items[range.upperBound - 1]
        let wasStart = startsSentence(range.lowerBound)
        let capital = first.core.first?.isUppercase == true
        let end = last.trail.filter { ".?!…".contains($0) }
        if range.lowerBound > 0, !end.isEmpty, items[range.lowerBound - 1].trail.isEmpty, !items[range.lowerBound - 1].isBreak {
            items[range.lowerBound - 1].trail = end
        } else if range.lowerBound > 0, !end.isEmpty, items[range.lowerBound - 1].trail == "," {
            items[range.lowerBound - 1].trail = end
        }
        // A quote or bracket opened on the removed word stays.
        let lead = first.lead
        items.removeSubrange(range)
        if range.lowerBound < items.count {
            if !lead.isEmpty { items[range.lowerBound].lead = lead + items[range.lowerBound].lead }
            if wasStart, capital { items[range.lowerBound].core = capitalized(items[range.lowerBound].core) }
        }
    }

    // MARK: Repeats

    /// Glitches the engines make on breath or noise ("f f f f f f", a phrase looping) are removed always:
    /// a one-letter non-word said 3+ times goes; a word 4+ times, or a phrase of 2–6 words 3+ times, is kept
    /// once. With `stutters` (Remove filler words), a word 3+ times is kept once too, and in English a word said
    /// twice in a row ("I I think") is kept once, except words that double for real ("had had", "that that").
    mutating func collapseRepeats(stutters: Bool, english: Bool) {
        var i = 0
        while i < items.count {
            var done = false
            for n in 1...6 {
                let reps = repeats(at: i, length: n)
                guard reps > 1 else { continue }
                let single = n == 1 && Self.isStrayLetter(items[i].core)
                let needed: Int
                if single { needed = 3 }
                else if n == 1 { needed = stutters ? (english && Self.canStutterTwice(items[i]) ? 2 : 3) : 4 }
                else { needed = 3 }
                guard reps >= needed else { continue }
                let runEnd = i + n * reps
                if single {
                    remove(i..<runEnd)
                } else {
                    // Keep the first copy with the last copy's trailing punctuation.
                    items[i + n - 1].trail = items[runEnd - 1].trail
                    items.removeSubrange((i + n)..<runEnd)
                    i += n
                }
                done = true
                break
            }
            // A word started and said again ("s sorry"): a lowercase stray letter before a word it begins.
            if !done, stutters, english, i + 1 < items.count, Self.isStrayLetter(items[i].core),
               items[i].core.first?.isLowercase == true, items[i].trail.isEmpty, items[i + 1].lead.isEmpty,
               items[i + 1].key.count > 1, items[i + 1].key.hasPrefix(items[i].key) {
                remove(i..<(i + 1))
                done = true
            }
            if !done { i += 1 }
        }
    }

    /// How many times `items[i..<i+n]` repeats back to back (1 = no repeat). Copies are words only; punctuation
    /// inside a copy other than at its end, or a comma between copies of one word ("no, no"), ends the run.
    private func repeats(at i: Int, length n: Int) -> Int {
        guard i + n <= items.count else { return 1 }
        let first = Array(items[i..<(i + n)])
        guard first.allSatisfy({ !$0.core.isEmpty && !$0.isBreak && $0.core.contains(where: \.isLetter) }),
              first.dropLast().allSatisfy({ $0.trail.isEmpty }) else { return 1 }
        var count = 1
        var j = i + n
        while j + n <= items.count {
            let copy = items[j..<(j + n)]
            guard zip(first, copy).allSatisfy({ $0.key == $1.key }) else { break }
            // The copy before this one must not end in punctuation for single words ("No, no." is meant).
            if n == 1, !items[j - 1].trail.isEmpty, !Self.isStrayLetter(items[j].core) { break }
            count += 1
            j += n
        }
        return count
    }

    /// One letter that isn't a word ("f", "s"); "a", "I" and "o" are words.
    static func isStrayLetter(_ core: String) -> Bool {
        core.count == 1 && core.first!.isLetter && !["a", "i", "o", "y", "e", "à", "è", "é", "ó", "u"].contains(core.lowercased())
    }

    /// English words that often double for real.
    static let realDoubles: Set<String> = [
        "had", "that", "is", "do", "no", "very", "so", "bye", "ha", "haha", "really", "too", "well", "yeah", "yes",
        "knock", "blah", "chop", "hush", "there", "many", "more", "long", "far", "now", "again", "never", "go",
        "come", "boo", "tut", "pom", "bang", "night", "wait", "please", "hey", "oh", "ok", "okay", "right", "sorry",
        "over", "round", "away", "up", "little", "slowly",
    ]

    private static func canStutterTwice(_ t: Token) -> Bool {
        !realDoubles.contains(t.key) && t.core.allSatisfy { $0.isLetter || $0 == "'" }
    }

    // MARK: Fillers

    /// Fillers that are words in no catalog language. "um" is English only (German "um", Portuguese "um"),
    /// "eh" and "er" are left alone (Italian, Spanish, German words).
    static let fillersAnywhere: Set<String> = [
        "uh", "uhh", "uhm", "umm", "ummm", "uhhh", "erm", "hmm", "hmmm", "mmm", "ähm", "äh", "ähh", "öhm", "ehm",
        "euh", "eeh", "ehh",
    ]
    static let fillersEnglish: Set<String> = ["um", "er", "uhmm", "mm", "hm"]

    mutating func removeFillers(language: String?, english: Bool) {
        let set = english ? Self.fillersAnywhere.union(Self.fillersEnglish) : Self.fillersAnywhere
        var i = 0
        while i < items.count {
            let t = items[i]
            guard set.contains(t.key), t.lead.isEmpty || t.lead == "\"" || t.lead == "“" else { i += 1; continue }
            // "I think, uh, that" → "I think that"; "Well, um, I" keeps the comma after a sentence's first word.
            if i > 0, items[i - 1].trail == ",", t.trail.hasPrefix(",") || t.trail.isEmpty, !startsSentence(i - 1) {
                if i + 1 < items.count, !items[i + 1].endsSentence || t.trail.hasPrefix(",") { items[i - 1].trail = "" }
            }
            remove(i..<(i + 1))
        }
    }

    // MARK: Spoken punctuation (English)

    static let commands: [(words: [String], mark: String)] = [
        (["new", "paragraph"], "\n\n"), (["new", "line"], "\n"), (["newline"], "\n"), (["next", "line"], "\n"),
        (["question", "mark"], "?"), (["exclamation", "mark"], "!"), (["exclamation", "point"], "!"),
        (["full", "stop"], "."), (["period"], "."), (["comma"], ","), (["semicolon"], ";"), (["semi", "colon"], ";"),
        (["colon"], ":"),
    ]
    /// A command word after one of these is a noun ("the period", "a new line of shoes", "my comma").
    static let notAfter: Set<String> = [
        "the", "a", "an", "this", "that", "these", "those", "my", "your", "his", "her", "its", "our", "their",
        "each", "every", "any", "no", "one", "same", "trial", "grace", "time", "waiting", "cooling", "given",
        "whole", "first", "last", "next", "final", "short", "long", "another", "oxford", "serial", "of", "per",
    ]
    /// Marks that need the end of a clause after them: the next word starts a sentence or nothing follows
    /// ("colon cancer" and "period costume" stay words).
    static let clauseEnd: Set<String> = [".", ":"]

    static let quoteOpeners: [[String]] = [
        ["open", "quote"], ["open", "quotes"], ["begin", "quote"], ["start", "quote"], ["quote"], ["quoted"],
    ]
    static let quoteClosers: [[String]] = [
        ["end", "of", "quote"], ["end", "of", "quoted"], ["end", "of", "quotes"], ["end", "quote"], ["end", "quotes"],
        ["end", "quoted"], ["close", "quote"], ["close", "quotes"], ["unquote"],
        // Parakeet often hears "end" as "and"; a closer only counts after an opener, so "and" alone is safe.
        ["and", "of", "quote"], ["and", "of", "quoted"], ["and", "quote"], ["and", "quoted"], ["and", "quotes"],
    ]

    /// "quote … end quote" (also "quoted … end of quoted", "open quote … close quote", "… unquote") puts the
    /// words between in “ ”. Only with a closer: "he quoted Shakespeare" stays.
    mutating func applySpokenQuotes() {
        var i = 0
        while i < items.count {
            guard let opener = Self.quoteOpeners.first(where: { matches($0, at: i) }),
                  i == 0 || items[i - 1].isBreak || !Self.notAfter.contains(items[i - 1].key) || !items[i - 1].trail.isEmpty
            else { i += 1; continue }
            let start = i + opener.count
            var found: (at: Int, length: Int)?
            var j = start + 1
            while j < items.count, found == nil {
                if let c = Self.quoteClosers.first(where: { matches($0, at: j) }) { found = (j, c.count) }
                j += 1
            }
            guard let (close, length) = found else { i += 1; continue }
            // The closer's sentence end stays after the closing quote ("… end quote." → “…”.).
            var after = items[close + length - 1].trail.filter { ".?!".contains($0) }
            var last = items[close - 1].trail
            while let c = last.last, ",;:".contains(c) { last.removeLast() }
            if !after.isEmpty, let c = last.last, ".?!".contains(c) { after = "" }
            items[close - 1].trail = last + "”" + after
            items.removeSubrange(close..<(close + length))
            items[start].lead = "“" + items[start].lead
            // Commas the engine put around the opener go ("calls, quote, Meboki").
            if i > 0, items[i - 1].trail == "," { items[i - 1].trail = "" }
            items.removeSubrange(i..<start)
            i = close - opener.count
        }
    }

    mutating func applySpokenPunctuation() {
        applySpokenQuotes()
        var i = 0
        while i < items.count {
            guard let (words, mark) = Self.commands.first(where: { matches($0.words, at: i) }) else { i += 1; continue }
            let n = words.count
            let prev = i > 0 ? items[i - 1] : nil
            if let prev, !prev.isBreak, Self.notAfter.contains(prev.key), prev.trail.isEmpty { i += 1; continue }
            let next = i + n < items.count ? items[i + n] : nil
            if Self.clauseEnd.contains(mark), let next, items[i + n - 1].trail.isEmpty,
               next.core.first?.isUppercase != true || next.key == "i" {
                i += 1
                continue
            }
            let saidEnd = items[i + n - 1].trail.contains { ".?!".contains($0) }
            items.removeSubrange(i..<(i + n))
            if mark.first == "\n" {
                items.insert(Token(core: mark), at: i)
                i += 1
                if i < items.count { items[i].core = capitalized(items[i].core) }
                continue
            }
            if i > 0, !items[i - 1].isBreak {
                // The engine may have punctuated before the command ("Hi, comma"): the spoken mark replaces it,
                // after any closing quote.
                var trail = items[i - 1].trail
                while let c = trail.last, ".,!?;:…".contains(c) { trail.removeLast() }
                items[i - 1].trail = trail + mark
            }
            guard i < items.count else { break }
            if ".?!".contains(mark) {
                items[i].core = capitalized(items[i].core)
            } else if saidEnd, Self.lowerAfterComma(items[i]) {
                // The engine ended a sentence at the command ("Hi comma. How are you"): not a sentence start now.
                items[i].core = items[i].core.prefix(1).lowercased() + items[i].core.dropFirst()
            }
        }
    }

    /// `items[i...]` are `words` with no punctuation inside the phrase (after its last word is fine: "quote, Meboki").
    private func matches(_ words: [String], at i: Int) -> Bool {
        guard i + words.count <= items.count else { return false }
        for (k, w) in words.enumerated() {
            let t = items[i + k]
            guard t.key == w, t.lead.isEmpty else { return false }
            if k < words.count - 1, !t.trail.isEmpty { return false }
        }
        return true
    }

    /// Common words the engine capitalized only because it began a sentence.
    private static func lowerAfterComma(_ t: Token) -> Bool {
        guard let f = t.core.first, f.isUppercase, t.core.dropFirst().allSatisfy({ !$0.isUppercase }) else { return false }
        return t.key != "i" && !t.key.hasPrefix("i'") && TextCleanup.englishCommon.contains(t.key)
    }

    // MARK: Your words

    /// Writes the user's spelling: the same word in any case ("meboki"), the word split by the engine
    /// ("Me Boki", "chat GPT"), or (words of 5+ letters) a near miss the engine wrote as a name mid-sentence
    /// ("Mebocki"): one letter off, two for 8+ letters, same first letter.
    mutating func applyYourWords(_ words: [String]) {
        let entries = words.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
        for entry in entries {
            let parts = entry.split(separator: " ").map(String.init)
            let squashed = Self.letters(entry)
            guard !squashed.isEmpty else { continue }
            var i = 0
            while i < items.count {
                if let n = matchLength(parts: parts, squashed: squashed, at: i) {
                    let lead = items[i].lead, trail = items[i + n - 1].trail
                    let replacement = parts.enumerated().map { k, p in
                        Token(lead: k == 0 ? lead : "", core: p, trail: k == parts.count - 1 ? trail : "")
                    }
                    items.replaceSubrange(i..<(i + n), with: replacement)
                    i += parts.count
                } else {
                    i += 1
                }
            }
        }
    }

    private func matchLength(parts: [String], squashed: String, at i: Int) -> Int? {
        // Same words, any case. A common word is left alone ("IT" doesn't capitalize every "it").
        if i + parts.count <= items.count {
            let slice = items[i..<(i + parts.count)]
            if zip(parts, slice).allSatisfy({ $0.lowercased() == $1.key }), slice.dropLast().allSatisfy({ $0.trail.isEmpty }) {
                let common = parts.count == 1 && TextCleanup.englishCommon.contains(slice.first!.key)
                return slice.map(\.core) == parts || common ? nil : parts.count
            }
        }
        // Split or joined differently: "me boki", "Chat-GPT", "Chat GPT".
        for n in 1...3 {
            guard i + n <= items.count else { break }
            let slice = items[i..<(i + n)]
            guard slice.dropLast().allSatisfy({ $0.trail.isEmpty }), slice.dropFirst().allSatisfy({ $0.lead.isEmpty }),
                  !slice.contains(where: \.isBreak) else { break }
            let cores = slice.map(\.core)
            if Self.letters(cores.joined()) == squashed, cores != parts,
               !(n == 1 && TextCleanup.englishCommon.contains(slice.first!.key)) { return n }
        }
        // Near miss: one word, written as a name mid-sentence.
        if parts.count == 1, squashed.count >= 5, i < items.count, !startsSentence(i) {
            let t = items[i]
            let candidate = Self.letters(t.core)
            guard t.core.first?.isUppercase == true, candidate != squashed, candidate.first == squashed.first
            else { return nil }
            let allowed = squashed.count >= 8 ? 2 : 1
            if Self.editDistance(candidate, squashed) <= allowed { return 1 }
        }
        return nil
    }

    static func letters(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}

func capitalized(_ s: String) -> String {
    s.prefix(1).uppercased() + s.dropFirst()
}
