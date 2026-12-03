/// Finishes a Korean word from its first keys, for Tab: the word the keys most likely start,
/// offered only when it is likely enough.
///
/// Odds mix the language's word counts with the person's own words and the word they
/// typed before (`Tools/langdata/complete_sim.py`, 58,111 Korean words of the development
/// log, 2026-12-03: from the third key at 0.8, general counts alone finish 27% of words and
/// 29% of offers are wrong; mixed with the person's words and the word before, 38% and 22%).
public struct Completer: Sendable {
    /// The language's words by their keys, sorted, and their counts.
    private let generalKeys: [String]
    private let generalWords: [String]
    private let generalCounts: [Float]
    /// The person's words: how often each was typed, and after which word.
    public private(set) var personal = PersonalWords()
    private var personalKeys: [String] = []

    /// How likely the best word must be.
    public var threshold = 0.8
    /// Keys typed before anything is offered.
    public var minimumKeys = 3

    /// - Parameter words: the language's words with their counts; only Hangul words of two
    ///   syllables or more are kept, and only those seen `minimumCount` times.
    public init(words: Lexicon, minimumCount: Double = 10) {
        var entries: [(keys: String, word: String, count: Float)] = []
        for word in words.sortedWords(minimumCount: minimumCount) where Self.isWord(word) {
            guard let keys = Self.keys(of: word) else { continue }
            entries.append((keys, word, Float(words.count(word))))
        }
        entries.sort { $0.keys < $1.keys }
        // One entry per keys: the commoner spelling.
        var keys: [String] = [], list: [String] = [], counts: [Float] = []
        for entry in entries {
            if keys.last == entry.keys {
                if entry.count > counts[counts.count - 1] {
                    list[list.count - 1] = entry.word
                    counts[counts.count - 1] = entry.count
                }
                continue
            }
            keys.append(entry.keys)
            list.append(entry.word)
            counts.append(entry.count)
        }
        generalKeys = keys
        generalWords = list
        generalCounts = counts
    }

    public mutating func use(_ words: PersonalWords) {
        personal = words
        personalKeys = words.counts.keys.compactMap(Self.keys(of:)).sorted()
    }

    /// A word typed in full: counted, and counted after `previous`.
    public mutating func learn(_ word: String, after previous: String?) {
        guard Self.isWord(word), let keys = Self.keys(of: word) else { return }
        if personal.counts[word] == nil {
            let at = Self.lowerBound(personalKeys, keys)
            if at == personalKeys.count || personalKeys[at] != keys { personalKeys.insert(keys, at: at) }
        }
        personal.add(word, after: previous.flatMap { Self.isWord($0) ? $0 : nil })
    }

    public mutating func forgetAll() {
        personal = PersonalWords()
        personalKeys = []
    }

    /// The word `keys` most likely start, and its keys; nil when none is likely enough or
    /// the keys are the word already.
    public func complete(_ keys: String, after previous: String?) -> (word: String, keys: String)? {
        guard keys.count >= minimumKeys, keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        // The language's words.
        var general: [String: Double] = [:]
        var total = 0.0
        var at = Self.lowerBound(generalKeys, keys)
        var seen = 0
        while at < generalKeys.count, generalKeys[at].hasPrefix(keys), seen < 4000 {
            general[generalWords[at], default: 0] += Double(generalCounts[at])
            total += Double(generalCounts[at])
            at += 1
            seen += 1
        }
        var odds: [String: Double] = [:]
        if total > 0 { for (word, count) in general { odds[word] = count / total } }
        // The person's words, weighed by how many there are: three typed weigh as much as
        // the language.
        var mine: [String: Double] = [:]
        var mineTotal = 0.0
        at = Self.lowerBound(personalKeys, keys)
        while at < personalKeys.count, personalKeys[at].hasPrefix(keys) {
            if let word = Self.word(ofKeys: personalKeys[at]), let count = personal.counts[word] {
                mine[word] = Double(count)
                mineTotal += Double(count)
            }
            at += 1
        }
        if mineTotal > 0 {
            let weight = mineTotal / (mineTotal + 3)
            odds = odds.mapValues { $0 * (1 - weight) }
            for (word, count) in mine { odds[word, default: 0] += weight * count / mineTotal }
        }
        // After the word before: two typed after it weigh as much as the rest.
        if let previous, let after = personal.pairs[previous] {
            var follow: [String: Double] = [:]
            var followTotal = 0.0
            for (word, count) in after {
                guard let wordKeys = Self.keys(of: word), wordKeys.hasPrefix(keys) else { continue }
                follow[word] = Double(count)
                followTotal += Double(count)
            }
            if followTotal > 0 {
                let weight = followTotal / (followTotal + 2)
                odds = odds.mapValues { $0 * (1 - weight) }
                for (word, count) in follow { odds[word, default: 0] += weight * count / followTotal }
            }
        }
        guard let best = odds.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
              best.value >= threshold, let bestKeys = Self.keys(of: best.key), bestKeys != keys
        else { return nil }
        return (best.key, bestKeys)
    }

    /// Two syllables or more, all Hangul.
    public static func isWord(_ word: String) -> Bool {
        word.count >= 2 && word.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// The 2-set keys that type `word`.
    public static func keys(of word: String) -> String? {
        TwoSetKorean.decompose(word)?.typedText
    }

    private static func word(ofKeys keys: String) -> String? {
        let word = TypingSession.reading(keys, .korean)
        return isWord(word) ? word : nil
    }

    private static func lowerBound(_ list: [String], _ key: String) -> Int {
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle] < key { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

/// What the person typed, for completion: each Korean word and how often, and which word
/// came before it. Kept on this Mac only, and only when the person turns it on.
public struct PersonalWords: Codable, Equatable, Sendable {
    public var counts: [String: Int] = [:]
    /// Word before → word → how often.
    public var pairs: [String: [String: Int]] = [:]

    public init() {}

    public mutating func add(_ word: String, after previous: String?) {
        counts[word, default: 0] += 1
        if let previous { pairs[previous, default: [:]][word, default: 0] += 1 }
    }
}
