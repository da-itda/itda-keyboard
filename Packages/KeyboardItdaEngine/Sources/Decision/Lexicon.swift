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
}
