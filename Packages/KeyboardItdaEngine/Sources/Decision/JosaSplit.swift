import Foundation
/// An English word with a Korean particle typed straight after it while the wrong input
/// source was on: `keyboard-itda가` typed in English mode is `keyboard-itdark`, and
/// `API를` typed in Korean mode is `APIfmf` in the key buffer (`몌ㅑ를` on screen).
/// Neither whole-word reading is right; only the tail is Korean. Spec 5.2.1.
public struct JosaSplit: Equatable, Sendable {
    /// The buffer text kept as English, including any `keyboard-` part before the last
    /// separator.
    public let head: String
    public let josa: String

    /// What the word should read once fixed.
    public var replacement: String { head + josa }
}

public enum JosaSplitter {
    /// Particles (and the copula forms written as often) worth splitting off. Chosen by how
    /// rarely their keys end an English word:
    /// 나 (sk), 요 (dy) and 야 (di) end too many English names (task, Cody, Audi) and are
    /// left out. Whether a candidate is taken is the decision engine's call (M3), which
    /// also rejects a word that is in the English dictionary as a whole (park, work).
    public static let particles: [String] = [
        "가", "이", "은", "는", "을", "를", "에", "에서", "에게", "의", "도",
        "로", "으로", "와", "과", "만", "랑", "이랑", "하고", "한테", "께서",
        "부터", "까지", "처럼", "보다", "에는", "에도", "로는", "으로는",
        "이다", "이고", "라고", "이라고", "입니다", "이에요", "예요",
        // Endings that follow a noun as often (condition이었어요, Docs에서는).
        "이었어요", "였어요", "이었다", "였다", "이었고", "인데", "이라서", "이지만", "이죠",
        "이네요", "인가요", "에서는", "에서도", "에게서", "한테서", "으로도", "로도", "까지는",
        "부터는", "마다", "밖에", "조차", "이나", "이라도", "라도", "와는", "과는", "에게는",
        "으로는", "께", "이랑은", "같은", "같이", "라는", "이라는", "란", "이란", "와의", "과의",
        "에서의", "로의", "으로의", "와도", "과도", "만큼", "이며", "이자", "로서", "으로서", "로써",
        "으로써", "에선", "에게도", "한테도", "대로",
    ]
    /// More of what Korean puts straight after an English word, beyond the particles: the
    /// copula, 하다 and 되다 forms, noun suffixes. Taken only after an English head for sure
    /// (`Decider`): their keys also end Korean words typed with a slip (ㅁ사합니다).
    public static let builtInTails: [String] = [
        // The copula on a noun (API야, Docker일까요).
        "이야", "이면", "일까요", "이니까", "인지", "이거나", "이든", "이겠죠", "이잖아요",
        // 하다 and 되다 on an English verb or noun, as Korean writers use them: commit했어요,
        // deploy됐습니다, push해 주세요.
        "하다", "해", "해요", "했다", "했어", "했어요", "했습니다", "합니다", "해서", "하면", "하는", "한", "할",
        "해야", "해도", "해줘", "해주세요", "해봐", "했는데", "하니까", "할게요", "할까요", "했고", "하려면", "하려고",
        "하기", "했던", "하게", "하면서", "하지", "하지만", "했지만", "하세요", "해야지", "하자", "할지", "했나요",
        "되다", "돼", "돼요", "됐다", "됐어", "됐어요", "됐습니다", "됩니다", "되는", "된", "될", "되면", "돼서",
        "되고", "되어", "되었다", "되었습니다", "되지", "되게", "됐는데", "되나요", "됐나요",
        // Suffixes on a noun, alone and with a particle (user들이, admin님께, global화된).
        "들", "님", "적", "적인", "적으로", "화", "화된", "용", "별", "상", "씩",
        "들이", "들을", "들은", "들도", "들의", "들에게", "들한테", "님이", "님께", "님은", "님을", "님의",
        "용으로", "별로", "상으로",
    ]
    /// The other tails the engine splits: the built-in ones and the language pack's
    /// (`tails.tsv`, made from Korean morphology and real text by Tools/langdata/make_tails.py).
    public nonisolated(unsafe) private(set) static var moreTails: [String] = builtInTails
    /// Particles, then the other tails.
    public nonisolated(unsafe) private(set) static var tails: [String] = Array(NSOrderedSet(array: particles + builtInTails)) as! [String]

    /// Takes the language pack's tails (`tails.tsv`: tail, kind, source; # comments), once,
    /// when the pack is loaded.
    public static func useTails(parsing text: String) {
        let forms = text.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.hasPrefix("tail\t") }
            .compactMap { $0.split(separator: "\t").first.map(String.init) }
            .filter { TwoSetKorean.decompose($0) != nil }
        moreTails = Array(NSOrderedSet(array: builtInTails + forms)) as! [String]
        tails = Array(NSOrderedSet(array: particles + moreTails)) as! [String]
        tailSet = Set(tails)
        longestTailKeys = tails.map { TwoSetKorean.decompose($0)!.count }.max()!
    }

    private static let particleSet = Set(particles)
    private nonisolated(unsafe) static var tailSet = Set(tails)
    public static func isTail(_ josa: String) -> Bool { tailSet.contains(josa) }
    public static func isMoreTail(_ josa: String) -> Bool { tailSet.contains(josa) && !particleSet.contains(josa) }
    private nonisolated(unsafe) static var longestTailKeys = tails
        .map { TwoSetKorean.decompose($0)!.count }
        .max()!

    /// Separators that may sit inside a word whose last piece can still be split.
    private static let separators: Set<Character> = ["-", "_", "."]

    /// Every way the end of `typed` (the key buffer as US-typed text) reads as a particle (or,
    /// unless `particlesOnly`, another tail), longest first. Empty when the word holds a digit,
    /// `@`, `/` or other symbols, or when nothing would be left in front of the particle.
    public static func candidates(typed: String, particlesOnly: Bool = false) -> [JosaSplit] {
        guard let lastPiece = splittablePiece(of: typed),
              let keys = KeyStroke.keys(typed: lastPiece)
        else { return [] }

        var found: [JosaSplit] = []
        // Leave at least one key of the piece in front of the particle.
        for length in stride(from: min(longestTailKeys, keys.count - 1), through: 1, by: -1) {
            let tail = keys.suffix(length)
            let reading = TwoSetKorean.compose(tail)
            guard particlesOnly ? particleSet.contains(reading) : tailSet.contains(reading) else { continue }
            found.append(JosaSplit(head: String(typed.dropLast(length)), josa: reading))
        }
        return found
    }

    /// The letters after the last separator, or nil when the word cannot be split.
    private static func splittablePiece(of typed: String) -> Substring? {
        func isBreak(_ c: Character) -> Bool { separators.contains(c) || (c.isASCII && c.isNumber) || "#+".contains(c) }
        guard typed.allSatisfy({ ($0.isASCII && $0.isLetter) || isBreak($0) })
        else { return nil }
        let piece = typed
            .split(omittingEmptySubsequences: false, whereSeparator: isBreak)
            .last!
        return piece.isEmpty ? nil : piece
    }
}
