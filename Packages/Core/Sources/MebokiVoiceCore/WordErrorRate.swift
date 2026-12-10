import Foundation

/// Word error rate for the benchmark (PLAN §8): edits between normalized reference and hypothesis words.
public struct WordErrors: Codable, Sendable, Equatable {
    public var substitutions = 0
    public var deletions = 0
    public var insertions = 0
    /// Words in the reference.
    public var referenceWords = 0

    public init(substitutions: Int = 0, deletions: Int = 0, insertions: Int = 0, referenceWords: Int = 0) {
        self.substitutions = substitutions
        self.deletions = deletions
        self.insertions = insertions
        self.referenceWords = referenceWords
    }

    public var errors: Int { substitutions + deletions + insertions }

    /// Errors per reference word (can exceed 1). An empty reference gives 0 with no hypothesis, else 1.
    public var rate: Double {
        guard referenceWords > 0 else { return errors == 0 ? 0 : 1 }
        return Double(errors) / Double(referenceWords)
    }

    public static func + (a: WordErrors, b: WordErrors) -> WordErrors {
        WordErrors(substitutions: a.substitutions + b.substitutions, deletions: a.deletions + b.deletions,
                   insertions: a.insertions + b.insertions, referenceWords: a.referenceWords + b.referenceWords)
    }
}

public enum WordErrorRate {
    /// Compares normalized words (`TranscriptNormalizer.words`).
    public static func compute(reference: String, hypothesis: String, language: String = "en") -> WordErrors {
        align(reference: TranscriptNormalizer.words(reference, language: language),
              hypothesis: TranscriptNormalizer.words(hypothesis, language: language))
    }

    /// Levenshtein alignment over words, counting each edit kind.
    public static func align(reference ref: [String], hypothesis hyp: [String]) -> WordErrors {
        let n = ref.count, m = hyp.count
        if n == 0 { return WordErrors(insertions: m, referenceWords: 0) }
        if m == 0 { return WordErrors(deletions: n, referenceWords: n) }
        // cost[i][j] for ref[..<i], hyp[..<j]; ties prefer substitution, then deletion.
        var cost = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { cost[i][0] = i }
        for j in 0...m { cost[0][j] = j }
        for i in 1...n {
            for j in 1...m {
                let sub = cost[i - 1][j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1)
                cost[i][j] = min(sub, cost[i - 1][j] + 1, cost[i][j - 1] + 1)
            }
        }
        var e = WordErrors(referenceWords: n)
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1) {
                if ref[i - 1] != hyp[j - 1] { e.substitutions += 1 }
                i -= 1; j -= 1
            } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                e.deletions += 1; i -= 1
            } else {
                e.insertions += 1; j -= 1
            }
        }
        return e
    }
}

/// Normalizes transcripts before scoring, so case, punctuation and number style don't count as errors.
public enum TranscriptNormalizer {
    public static func words(_ text: String, language: String = "en") -> [String] {
        var s = text.precomposedStringWithCompatibilityMapping.lowercased()
        s = s.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        var out = ""
        out.unicodeScalars.reserveCapacity(s.unicodeScalars.count)
        let scalars = Array(s.unicodeScalars)
        for (k, c) in scalars.enumerated() {
            if CharacterSet.letters.contains(c) || CharacterSet.decimalDigits.contains(c) || CharacterSet.nonBaseCharacters.contains(c) {
                out.unicodeScalars.append(c)
            } else if c == "'" {
                // Keep an apostrophe inside a word ("don't"), drop quotes around words.
                let before = k > 0 && CharacterSet.letters.contains(scalars[k - 1])
                let after = k + 1 < scalars.count && CharacterSet.letters.contains(scalars[k + 1])
                out.unicodeScalars.append(before && after ? c : " ")
            } else {
                out.unicodeScalars.append(" ")
            }
        }
        var words = out.split(whereSeparator: { $0 == " " }).map(String.init)
        if language == "en" {
            words = words.flatMap { word -> [String] in
                guard let n = Int(word), (0...999).contains(n), word.count <= 3 else { return [word] }
                return EnglishNumbers.words(n)
            }
        }
        return words
    }
}

/// Spells 0…999 the way LibriSpeech references do ("one hundred and five" is written without "and").
enum EnglishNumbers {
    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                       "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                       "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    static func words(_ n: Int) -> [String] {
        if n < 20 { return [ones[n]] }
        if n < 100 { return n % 10 == 0 ? [tens[n / 10]] : [tens[n / 10], ones[n % 10]] }
        let rest = n % 100
        return [ones[n / 100], "hundred"] + (rest == 0 ? [] : words(rest))
    }
}
