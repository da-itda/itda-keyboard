/// How likely a run of keys is to be one language typed on purpose: a character n-gram
/// model over the keys themselves, not over letters or jamo.
///
/// Korean typed on a QWERTY keyboard has its own key rhythm (`dkssud`: consonant and vowel
/// keys alternating), so both languages are scored in the same alphabet and the two
/// readings of a word can be compared directly. Witten-Bell smoothing lets unseen
/// words (names, new words) still score by their pieces.
public struct KeyModel: Sendable {
    public static let order = 4
    static let start: Character = "^"
    static let end: Character = "$"

    private let counts: [String: Double]
    /// Per context: total count of what followed it, and how many different keys did.
    private let totals: [String: Double]
    private let continuations: [String: Double]
    private let unigramTotal: Double
    /// Keys a model can predict: the letters plus the end of a word.
    private let alphabetSize: Double

    public init(counts: [String: Double]) {
        self.counts = counts
        var totals: [String: Double] = [:]
        var continuations: [String: Double] = [:]
        var unigramTotal = 0.0
        var symbols = Set<Character>()
        for (gram, count) in counts {
            if gram.count == 1 {
                unigramTotal += count
                symbols.insert(gram.first!)
            } else {
                let context = String(gram.dropLast())
                totals[context, default: 0] += count
                continuations[context, default: 0] += 1
            }
        }
        self.totals = totals
        self.continuations = continuations
        self.unigramTotal = unigramTotal
        self.alphabetSize = Double(max(symbols.count, 1))
    }

    /// Reads `gram<TAB>count` lines, as `Tools/langpack` writes them.
    public init(parsing text: String) {
        var counts: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"),
                  let count = Double(line[line.index(after: tab)...])
            else { continue }
            counts[String(line[..<tab])] = count
        }
        self.init(counts: counts)
    }

    /// Natural-log probability of the whole key run, end of word included.
    public func logProbability(_ keys: String) -> Double {
        var history = String(repeating: Self.start, count: Self.order - 1)
        var total = 0.0
        for key in keys + String(Self.end) {
            total += log(probability(key, after: history))
            history.removeFirst()
            history.append(key)
        }
        return total
    }

    /// Natural-log probability that a word starts with these keys: no end of word, so a
    /// word being typed is scored by what it is so far.
    public func logPrefixProbability(_ keys: String) -> Double {
        var history = String(repeating: Self.start, count: Self.order - 1)
        var total = 0.0
        for key in keys {
            total += log(probability(key, after: history))
            history.removeFirst()
            history.append(key)
        }
        return total
    }

    /// Average per key, so words of different lengths compare.
    public func score(_ keys: String) -> Double {
        logProbability(keys) / Double(keys.count + 1)
    }

    private func probability(_ key: Character, after history: String) -> Double {
        // Shorter contexts first, each one interpolated with the one below it.
        var estimate = ((counts[String(key)] ?? 0) + 1) / (unigramTotal + alphabetSize)
        var context = Substring("")
        for character in history.reversed() {
            context = Substring(String(character) + context)
            let contextKey = String(context)
            guard let total = totals[contextKey], let types = continuations[contextKey] else { break }
            let seen = counts[contextKey + String(key)] ?? 0
            estimate = (seen + types * estimate) / (total + types)
        }
        return estimate
    }

    // MARK: Building

    /// Adds every n-gram of `keys` (with start and end markers) to `counts`, `weight` times.
    public static func count(_ keys: String, weight: Double, into counts: inout [String: Double]) {
        let padded = Array(String(repeating: start, count: order - 1) + keys + String(end))
        for position in (order - 1)..<padded.count {
            for length in 1...order {
                let gram = String(padded[(position - length + 1)...position])
                counts[gram, default: 0] += weight
            }
        }
    }

    // MARK: Normalising keys per language

    /// English is case-blind: Shift only capitalises.
    public static func englishKeys(_ typed: some StringProtocol) -> String {
        typed.lowercased()
    }

    /// In two-set Korean Shift matters only on the seven double-jamo keys.
    public static func koreanKeys(_ typed: some StringProtocol) -> String {
        String(typed.map { character in
            "QWERTOP".contains(character) ? character : Character(character.lowercased())
        })
    }
}

// Foundation-free natural log for Double.
func log(_ value: Double) -> Double {
    // ln(x) = 2·atanh((x−1)/(x+1)) after scaling x into [1, 2) by powers of two.
    guard value > 0 else { return -.infinity }
    var exponent = 0
    var mantissa = value
    while mantissa >= 2 { mantissa /= 2; exponent += 1 }
    while mantissa < 1 { mantissa *= 2; exponent -= 1 }
    let y = (mantissa - 1) / (mantissa + 1)
    let y2 = y * y
    var term = y
    var sum = 0.0
    var n = 1.0
    while true {
        let next = term / n
        if abs(next) < 1e-17 { break }
        sum += next
        term *= y2
        n += 2
    }
    return 2 * sum + Double(exponent) * 0.6931471805599453
}
