/// Words a language is known to use, with how often they occur (per corpus, any scale).
public struct Lexicon: Sendable {
    private let counts: [String: Double]

    public init(counts: [String: Double]) {
        self.counts = counts
    }

    /// Reads `word<TAB>count` lines.
    public init(parsing text: String) {
        var counts: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"),
                  let count = Double(line[line.index(after: tab)...])
            else { continue }
            counts[String(line[..<tab])] = count
        }
        self.counts = counts
    }

    public func count(_ word: String) -> Double {
        counts[word] ?? 0
    }

    public var size: Int { counts.count }

    /// Every word, sorted, for looking up by how a word starts.
    public func sortedWords(minimumCount: Double = 0) -> [String] {
        counts.filter { $0.value >= minimumCount }.keys.sorted()
    }
}

/// Words in order, to tell whether any of them starts a certain way: no English word
/// starts with dk, gk or tj, the keys of 아, 하, 서.
public struct WordStarts: Sendable {
    private let words: [String]

    public init(_ words: [String]) {
        self.words = words
    }

    public func anyWord(startingWith prefix: String) -> Bool {
        var low = 0, high = words.count
        while low < high {
            let middle = (low + high) / 2
            if words[middle] < prefix { low = middle + 1 } else { high = middle }
        }
        return low < words.count && words[low].hasPrefix(prefix)
    }
}
