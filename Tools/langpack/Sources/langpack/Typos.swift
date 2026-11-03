import Foundation
import KeyboardItdaEngine

/// `langpack typos <pack> <raw> [--words n]`: the switch while typing, against slips.
///
/// Real use (2026-10-29 to 11-02) showed half the words switched to English while typed were
/// Korean with a slip: a key left out (그런데 as rfjsep), one more pressed, two the wrong way
/// round, or the first keys missed. This types held-out Korean words through the session as
/// the app does (switch while typing on, a Korean word before), correctly and with each kind
/// of slip, and counts how often the word is switched before it ends: never is right. English
/// typed in Korean mode and Korean typed in English mode are the other side: how often they
/// are switched before their last key.
enum Typos {
    /// Keys next to each key on a US keyboard, for a slip onto a neighbour.
    static let neighbours: [Character: String] = [
        "q": "wa", "w": "qes", "e": "wrd", "r": "etf", "t": "ryg", "y": "tuh", "u": "yij", "i": "uok", "o": "ipl", "p": "o",
        "a": "qsz", "s": "awdx", "d": "sefc", "f": "drgv", "g": "fthb", "h": "gyjn", "j": "hukm", "k": "jil", "l": "ko",
        "z": "ax", "x": "zsc", "c": "xdv", "v": "cfb", "b": "vgn", "n": "bhm", "m": "nj",
    ]

    enum Slip: String, CaseIterable {
        case none = "바르게"
        case dropped = "키 빠뜨림"
        case extra = "옆 키 더 누름"
        case swapped = "두 키 순서 바뀜"
        case startMissed = "앞 키 놓침"
        /// Shift held a moment long on a consonant (느낌을 as Smrladmf, 드릴께요 as emflfRpDy).
        case shiftHeld = "Shift 눌린 채"
    }

    /// The keys with one slip, picked by the word itself so the run is the same every time.
    static func slipped(_ keys: String, _ slip: Slip) -> String? {
        var k = Array(keys)
        guard k.count >= 3 else { return nil }
        let seed = keys.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        let at = 1 + seed % (k.count - 1)
        switch slip {
        case .none: return keys
        case .dropped: k.remove(at: at)
        case .extra:
            let base = Character(k[at - 1].lowercased())
            guard let options = neighbours[base], !options.isEmpty else { return nil }
            k.insert(Array(options)[seed % options.count], at: at)
        case .swapped:
            guard at < k.count, k[at] != k[at - 1] else { return nil }
            k.swapAt(at, at - 1)
        case .startMissed:
            // The keys of the first syllable or two never reached the app (된다는 seen as se…).
            let drop = min(k.count - 2, 2 + seed % 2)
            k.removeFirst(drop)
        case .shiftHeld:
            // A consonant before a vowel, on a key Shift does nothing to in Korean.
            let starts = k.indices.dropLast().filter { i in
                !"QWERTOPqwertop".contains(k[i]) && !"yuiophjklbnm".contains(k[i]) && "yuiophjklbnm".contains(k[i + 1])
            }
            guard !starts.isEmpty else { return nil }
            let i = starts[seed % starts.count]
            k[i] = Character(k[i].uppercased())
        }
        return String(k)
    }

    /// Whether the session switches `keys` while they are typed in `mode`, after a Korean word.
    static func switchesWhileTyping(_ keys: String, mode: InputMode, decider: Decider) -> Bool {
        var session = TypingSession(decider: decider)
        var now = 0.0
        for c in "dlrjs " {   // 이건, then a space
            now += 0.12
            _ = session.key(c == " " ? .boundary(" ") : .letter(c), screen: .korean, inTerminal: false, at: now)
        }
        for c in keys {
            now += 0.12
            let effects = session.key(.letter(c), screen: mode, inTerminal: false, at: now)
            if let conversion = effects.conversion, conversion.kind == .whileTyping {
                return true
            }
        }
        return false
    }

    static func main(arguments: [String]) throws {
        var decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        // --early-from n, --no-start: try the first-keys switch other ways.
        if let index = arguments.firstIndex(of: "--early-from"), let n = Int(arguments[index + 1]) { decider.thresholds.earlyFrom = n }
        if arguments.contains("--no-start") { decider.thresholds.earlyNeedsStart = false }
        if let index = arguments.firstIndex(of: "--early-odds"), let x = Double(arguments[index + 1]) { decider.thresholds.earlyOdds = x }
        let raw = URL(fileURLWithPath: arguments[3])
        let limit = arguments.firstIndex(of: "--words").flatMap { Int(arguments[$0 + 1]) } ?? 6000
        let korean = try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv"))
            .filter { !markupWords.contains($0.0) && $0.0.count >= 2 }
            .sorted { $0.1 > $1.1 }.prefix(limit)
        var tally: [Slip: (switched: Double, total: Double)] = [:]
        var examples: [Slip: [(String, Double)]] = [:]
        for (word, count) in korean {
            guard let keys = TwoSetKorean.decompose(word)?.typedText else { continue }
            for slip in Slip.allCases {
                guard let typed = slipped(keys, slip), typed.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
                let switched = switchesWhileTyping(typed, mode: .korean, decider: decider)
                var t = tally[slip, default: (0, 0)]
                t.total += count
                if switched {
                    t.switched += count
                    examples[slip, default: []].append(("\(word)→\(TwoSetKorean.compose(KeyStroke.keys(typed: typed) ?? []))(\(typed))", count))
                }
                tally[slip] = t
            }
        }
        print("한국어를 한글 상태로 칠 때 치는 중 영어로 바꿈 (자주 쓰는 \(korean.count)어절, 빈도 가중)")
        for slip in Slip.allCases {
            guard let t = tally[slip] else { continue }
            let top = (examples[slip] ?? []).sorted { $0.1 > $1.1 }.prefix(6).map { $0.0 }.joined(separator: ", ")
            print("\(slip.rawValue)\t\(String(format: "%.2f%%", t.switched / max(t.total, 1) * 100))\t\(top)")
        }

        // At the word's end: the slip left as the person typed it, or made into English (or a
        // part of it: 드릴RPDy) by the app. Typed after 이건 in Korean mode, as the app sees it.
        print("\n한국어 오타가 단어 끝에서 영어(또는 일부 영어)로 바뀜")
        var ended: [Slip: (worse: Double, total: Double)] = [:]
        var endedExamples: [Slip: [(String, Double)]] = [:]
        for (word, count) in korean {
            guard let keys = TwoSetKorean.decompose(word)?.typedText else { continue }
            for slip in Slip.allCases {
                guard let typed = slipped(keys, slip), typed.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
                let outcome = Simulation.run("이건 " + typed, policy: .allKorean, decider: decider, terminal: false, goBack: false)
                let last = outcome.typed.split(separator: " ").last.map(String.init) ?? ""
                var t = ended[slip, default: (0, 0)]
                t.total += count
                if last.contains(where: { $0.isASCII && $0.isLetter }) {
                    t.worse += count
                    endedExamples[slip, default: []].append(("\(word)→\(last)", count))
                }
                ended[slip] = t
            }
        }
        for slip in Slip.allCases {
            guard let t = ended[slip] else { continue }
            let top = (endedExamples[slip] ?? []).sorted { $0.1 > $1.1 }.prefix(8).map { $0.0 }.joined(separator: ", ")
            print("\(slip.rawValue)\t\(String(format: "%.2f%%", t.worse / max(t.total, 1) * 100))\t\(top)")
        }

        // The other side: words in the wrong mode, switched before they end.
        let english = try readCounts(raw.appendingPathComponent("en/words.tsv"))
            .filter { $0.0.count >= 3 && $0.0.allSatisfy { $0.isASCII && $0.isLowercase } }
            .sorted { $0.1 > $1.1 }.prefix(limit)
        var hitEnglish = (0.0, 0.0), hitKorean = (0.0, 0.0)
        for (word, count) in english {
            hitEnglish.1 += count
            if switchesWhileTyping(word, mode: .korean, decider: decider) { hitEnglish.0 += count }
        }
        for (word, count) in korean {
            guard let keys = TwoSetKorean.decompose(word)?.typedText, keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
            hitKorean.1 += count
            if switchesWhileTyping(keys, mode: .english, decider: decider) { hitKorean.0 += count }
        }
        print("영어를 한글 상태로 침 → 치는 중 바꿈 \(String(format: "%.1f%%", hitEnglish.0 / max(hitEnglish.1, 1) * 100))")
        print("한국어를 영문 상태로 침 → 치는 중 바꿈 \(String(format: "%.1f%%", hitKorean.0 / max(hitKorean.1, 1) * 100))")
    }
}
