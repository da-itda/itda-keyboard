import Foundation
import KeyboardItdaEngine

/// `langpack early <pack> <raw> [--oov]`: how soon a word typed in the wrong mode can be
/// told from its first keys, and how often a word typed right would be switched by
/// mistake. For every held-out word, each prefix of 2–4 keys gets the key models' log odds
/// (other language over this one) and whether a dictionary word of either language starts
/// with it; thresholds are then swept.
enum Early {
    struct Sample {
        let length: Int
        let count: Double
        /// Per prefix length 1...4 (index 0 unused): log odds, starts this, starts other.
        var odds: [Double] = []
        var startsThis: [Bool] = []
        var startsOther: [Bool] = []
        /// What the engine decides, its guards included.
        var engine: [Bool] = [false]
    }

    static func main(arguments: [String]) throws {
        oov = arguments.contains("--oov")
        let pack = URL(fileURLWithPath: arguments[2]), raw = URL(fileURLWithPath: arguments[3])
        let decider = try loadDecider(pack)
        let maxKeys = 4
        let bias = arguments.firstIndex(of: "--bias").flatMap { Double(arguments[$0 + 1]) } ?? 0

        func sample(_ typed: String, typedIn screen: InputMode, count: Double) -> Sample {
            var s = Sample(length: typed.count, count: count, odds: [0], startsThis: [true], startsOther: [false])
            for n in 1...maxKeys {
                let prefix = String(typed.prefix(n))
                let korean = decider.korean.logPrefixProbability(KeyModel.koreanKeys(prefix))
                let english = decider.english.logPrefixProbability(KeyModel.englishKeys(prefix))
                let koreanStarts = decider.koreanStarts.anyWord(startingWith: Self.koreanStartKeys(prefix))
                let englishStarts = decider.englishStarts.anyWord(startingWith: prefix.lowercased())
                // --bias b: a field where English is e^b times likelier (an address bar).
                s.odds.append(screen == .korean ? english - korean + bias : korean - english - bias)
                s.startsThis.append(screen == .korean ? koreanStarts : englishStarts)
                s.startsOther.append(screen == .korean ? englishStarts : koreanStarts)
                s.engine.append(decider.earlyOtherLanguage(word: prefix, screen: screen))
            }
            return s
        }

        var koreanRight: [Sample] = [], koreanWrong: [Sample] = [], koreanWordsSeen: [String] = [], englishWordsSeen: [String] = []
        for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
            guard let typed = TwoSetKorean.decompose(word)?.typedText, typed.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
            koreanRight.append(sample(typed, typedIn: .korean, count: count))
            koreanWordsSeen.append(word)
            koreanWrong.append(sample(typed, typedIn: .english, count: count))
        }
        var englishRight: [Sample] = [], englishWrong: [Sample] = []
        for (word, count) in try readCounts(raw.appendingPathComponent("en/words.tsv"))
            where (!oov || isHeldOut(word)) && word.allSatisfy({ $0.isASCII && $0.isLetter }) {
            let weight = oov ? 1 : count
            englishRight.append(sample(word, typedIn: .english, count: weight))
            englishWordsSeen.append(word)
            englishWrong.append(sample(word, typedIn: .korean, count: weight))
        }

        /// The first prefix length the rule fires at, from `from` keys.
        func firesAt(_ s: Sample, from: Int, _ rule: (Sample, Int) -> Bool) -> Int? {
            for n in from...maxKeys where n <= s.length {
                if rule(s, n) { return n }
            }
            return nil
        }
        func rate(_ samples: [Sample], _ hit: (Sample) -> Bool) -> Double {
            var yes = 0.0, all = 0.0
            for s in samples { all += s.count; if hit(s) { yes += s.count } }
            return yes / max(all, 1) * 100
        }

        if arguments.contains("--session") {
            // Each held-out word typed through a fresh session, as the app would carry it
            // out: how often it is switched on the way, and what is on screen at the end.
            func typeWord(_ keys: String, from start: InputMode, early: Bool) -> (shown: String, switched: Bool) {
                var session = TypingSession(decider: decider)
                session.switchWhileTyping = true
                session.earlySwitch = early
                var mode = start, committed = "", composing = "", switched = false
                func commit() { committed += TypingSession.reading(composing, .korean); composing = "" }
                for (index, character) in (keys + " ").enumerated() {
                    if character == " " { commit(); committed.append(" ") }
                    else if mode == .korean { composing.append(character) }
                    else { committed.append(character) }
                    let effects = session.key(character == " " ? .boundary(" ") : .letter(character), screen: mode,
                                              inTerminal: false, at: Double(index))
                    guard let conversion = effects.conversion, let choice = conversion.choices.first else { continue }
                    if conversion.kind == .whileTyping { switched = true }
                    commit()
                    committed = String(committed.dropLast(choice.plan.deleteCount)) + choice.plan.insert
                    mode = choice.plan.target
                    composing = conversion.composeKeys
                    if conversion.kind == .automatic { session.dropWord() }
                    _ = session.finished(conversion, carried: choice)
                }
                commit()
                return (committed.trimmingCharacters(in: .whitespaces), switched)
            }
            for early in [false, true] {
                var stats = [Double](repeating: 0, count: 8)  // weights: right switched, right wrong, wrong fixed, total ko / same en
                var examples: [String] = []
                for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
                    guard let keys = TwoSetKorean.decompose(word)?.typedText, keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
                    let right = typeWord(keys, from: .korean, early: early)
                    let wrong = typeWord(keys, from: .english, early: early)
                    stats[0] += count
                    if right.switched { stats[1] += count }
                    if right.shown != word { stats[2] += count; if early && right.switched { examples.append("\(word) → \(right.shown) ×\(Int(count))") } }
                    if wrong.shown == word { stats[3] += count }
                }
                for (word, count) in try readCounts(raw.appendingPathComponent("en/words.tsv"))
                    where (!oov || isHeldOut(word)) && word.allSatisfy({ $0.isASCII && $0.isLetter }) {
                    let weight = oov ? 1 : count
                    let right = typeWord(word, from: .english, early: early)
                    let wrong = typeWord(word, from: .korean, early: early)
                    stats[4] += weight
                    if right.switched { stats[5] += weight }
                    if right.shown.lowercased() != word.lowercased() { stats[6] += weight }
                    if wrong.shown.lowercased() == word.lowercased() { stats[7] += weight }
                }
                func p(_ a: Double, _ b: Double) -> String { pct(a / max(b, 1) * 100) }
                print("\(early ? "처음 키 판단 켬" : "끔")\t한국어 바르게: 중간에 바뀜 \(p(stats[1], stats[0])), 끝이 틀림 \(p(stats[2], stats[0])) | 영문 상태로 침: 끝이 맞음 \(p(stats[3], stats[0]))")
                print("\t영어 바르게: 중간에 바뀜 \(p(stats[5], stats[4])), 끝이 틀림 \(p(stats[6], stats[4])) | 한글 상태로 침: 끝이 맞음 \(p(stats[7], stats[4]))")
                if early { examples.sorted { Int($0.split(separator: "×").last!)! > Int($1.split(separator: "×").last!)! }.prefix(30).forEach { print("   " + $0) } }
            }
            return
        }
        if arguments.contains("--engine-gap") {
            // English typed in Korean mode that the odds alone catch by 4 keys and the engine does not.
            var gaps: [(String, Double)] = []
            for (index, s) in englishWrong.enumerated() {
                let plain = firesAt(s, from: 2) { $0.odds[$1] >= 5 }
                let engine = firesAt(s, from: 2) { $0.engine[$1] }
                if plain != nil, engine == nil { gaps.append((englishWordsSeen[index], s.count)) }
            }
            for gap in gaps.sorted(by: { $0.1 > $1.1 }).prefix(25) { print("   \(gap.0) ×\(Int(gap.1))") }
            return
        }
        if let at = arguments.firstIndex(of: "--misses"), let threshold = Double(arguments[at + 1]) {
            // Words typed right that the plain rule switches, with the keys it fired at.
            for (title, list, words) in [("한국어", koreanRight, koreanWordsSeen), ("영어", englishRight, englishWordsSeen)] {
                print("-- \(title)")
                var misses: [(String, Double)] = []
                for (index, s) in list.enumerated() {
                    if let n = firesAt(s, from: 2, { $0.odds[$1] >= threshold }) {
                        misses.append(("\(words[index]) @\(n) \(String(format: "%.1f", s.odds[n]))", s.count))
                    }
                }
                for miss in misses.sorted(by: { $0.1 > $1.1 }).prefix(40) { print("   \(miss.0) ×\(Int(miss.1))") }
            }
            return
        }
        if arguments.contains("--per-length") {
            // Per prefix length: a threshold for 2 keys, 3 keys and 4 keys.
            print("2키\t3키\t4키\t오전환 한\t오전환 영\t2키 안 한\t3키 안 한\t4키 안 한\t2키 안 영\t3키 안 영\t4키 안 영")
            for t2 in [4.0, 5.0, 6.0, 7.0] {
                for t3 in [3.0, 4.0, 5.0, 6.0] {
                    for t4 in [3.0, 4.0, 5.0] {
                        let limits = [0, 0, t2, t3, t4]
                        let r: (Sample, Int) -> Bool = { $0.odds[$1] >= limits[$1] }
                        let falseKo = rate(koreanRight) { firesAt($0, from: 2, r) != nil }
                        let falseEn = rate(englishRight) { firesAt($0, from: 2, r) != nil }
                        let hits = [2, 3, 4].map { by in rate(koreanWrong) { s in firesAt(s, from: 2, r).map { $0 <= by } ?? false } }
                        let hitsEn = [2, 3, 4].map { by in rate(englishWrong) { s in firesAt(s, from: 2, r).map { $0 <= by } ?? false } }
                        print("\(t2)\t\(t3)\t\(t4)\t\(pct(falseKo))\t\(pct(falseEn))\t" + (hits + hitsEn).map(pct).joined(separator: "\t"))
                    }
                }
            }
            return
        }
        print("규칙\t문턱\t오전환 한\t오전환 영\t2키 안 한\t3키 안 한\t4키 안 한\t2키 안 영\t3키 안 영\t4키 안 영")
        let rules: [(String, (Sample, Int, Double) -> Bool)] = [
            ("엔진(문턱 \(decider.thresholds.earlyOdds))", { s, n, t in t == 5 && s.engine[n] }),
            ("확률만", { s, n, t in s.odds[n] >= t }),
            ("확률+상대 사전", { s, n, t in s.startsOther[n] && s.odds[n] >= t }),
            ("확률+상대 사전, 이 언어 없음은 바로", { s, n, t in s.startsOther[n] && (s.odds[n] >= t || !s.startsThis[n]) }),
        ]
        for (name, rule) in rules {
            for threshold in [2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0] {
                let r: (Sample, Int) -> Bool = { rule($0, $1, threshold) }
                let falseKo = rate(koreanRight) { firesAt($0, from: 2, r) != nil }
                let falseEn = rate(englishRight) { firesAt($0, from: 2, r) != nil }
                let hits = [2, 3, 4].map { by in rate(koreanWrong) { s in firesAt(s, from: 2, r).map { $0 <= by } ?? false } }
                let hitsEn = [2, 3, 4].map { by in rate(englishWrong) { s in firesAt(s, from: 2, r).map { $0 <= by } ?? false } }
                print("\(name)\t\(threshold)\t\(pct(falseKo))\t\(pct(falseEn))\t" + (hits + hitsEn).map(pct).joined(separator: "\t"))
            }
        }
    }

    /// Korean words are listed by their keys with Shift only where it changes the jamo.
    static func koreanStartKeys(_ keys: String) -> String {
        String(keys.map { $0.isUppercase && !"QWERTOP".contains($0) ? Character($0.lowercased()) : $0 })
    }
}
