import Foundation
import KeyboardItdaEngine

/// `langpack gen <pack> <sentences.tsv> <out.tsv> [--english n] [--raw dir] [--seed n]`
///
/// Training examples for the decision engine, made without anyone typing (PLAN: 판단 방식
/// 재설계 1단계). Each sentence is typed under the five habits of `langpack simulate`, and
/// every word typed becomes one row: the keys, the input mode they were typed in, what was
/// before it, and the answer — what the word was meant to be, so whether it needs fixing.
/// The engine's current verdict goes alongside as the baseline a new one has to beat.
///
/// `--english n` adds n lines of English words drawn by how often they are used (from
/// `<raw>/en/words.tsv`), for English typed on its own; Wikipedia has English only inside
/// Korean sentences. Words held out for checking (`isHeldOut`) are drawn only with
/// `--all-english`, for examples to check on rather than learn from.
///
/// `--typos r` gives a word typo now and then (a key left out, doubled, swapped with the
/// next, or its neighbour hit), as people make them: the answer is still the language
/// meant, typo and all, so a broken Korean word typed in Korean mode is left as it is.
///
/// Built from a pack made with `build --holdout --hide`, a tenth of each language's words
/// are missing from it (`isHidden`), and their rows say so: the engine practises words it
/// does not know, as it meets them in use.
enum Generate {
    /// One word typed: everything up to the key that ended it.
    struct Row {
        var sentence: Int
        var category: String
        var habit: Simulation.Policy
        var position: Int
        var keys: String
        /// The mode at its first key; `mixedModes` when the source changed inside it.
        var screen: InputMode
        var mixedModes: Bool
        var trailing: Character
        var meant: String
        /// What the screen shows with nothing converted.
        var shown: String
        /// The language of the word before it, as meant (nil: none yet, or no letters).
        var previousWasKorean: Bool?
        var hidden: Bool
        var baseline: String?
        var reason: String
        var margin: Double
        var typo = false
    }

    /// The language of a piece of text by its letters: Hangul, Latin, or none.
    static func language(of text: String) -> Bool? {
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return true }
        if text.contains(where: { $0.isASCII && $0.isLetter }) { return false }
        return nil
    }

    /// Hidden from this pack, built with `--hide`: the Korean word as it is, an English one
    /// in lower case, a word of both (`LED를`) by its English part, the part the pack would
    /// have to know. A pack built without it hides nothing.
    static func isHiddenWord(_ meant: String, from decider: Decider) -> Bool {
        let latin = String(meant.filter { $0.isASCII && $0.isLetter }).lowercased()
        if !latin.isEmpty { return isHidden(latin) && decider.englishWords.count(latin) == 0 }
        return isHidden(meant) && decider.koreanWords.count(meant) == 0
    }

    /// What the field shows for these keys typed in these modes, nothing converted.
    static func shown(_ keys: [(key: Character, mode: InputMode)]) -> String {
        var text = ""
        var composing = ""
        for (key, mode) in keys {
            if mode == .korean, key.isASCII, key.isLetter {
                composing.append(key)
            } else {
                text += TypingSession.reading(composing, .korean)
                composing = ""
                text.append(key)
            }
        }
        return text + TypingSession.reading(composing, .korean)
    }

    /// Types `sentence` and a closing space under `habit`; one row per word.
    /// Keys next to each other on a US keyboard, for a neighbour hit by mistake.
    static let keyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)

    /// The keys with one typo in them, the same for a word whatever the habit.
    static func typo(_ keys: [Character], random: inout SplitMix) -> [Character] {
        var keys = keys
        let at = Int(random.unit() * Double(keys.count))
        switch Int(random.unit() * 4) {
        case 0 where keys.count >= 3: keys.remove(at: at)
        case 1: keys.insert(keys[at], at: at)
        case 2 where at + 1 < keys.count: keys.swapAt(at, at + 1)
        default:
            let lower = Character(keys[at].lowercased())
            guard let row = keyRows.first(where: { $0.contains(lower) }), let column = row.firstIndex(of: lower) else { break }
            let neighbours = [column - 1, column + 1].filter { row.indices.contains($0) }
            keys[at] = row[neighbours[Int(random.unit() * Double(neighbours.count))]]
        }
        return keys
    }

    static func rows(_ sentence: String, index: Int, category: String, habit: Simulation.Policy,
                     decider: Decider, typoRate: Double = 0) -> [Row] {
        var mode: InputMode = habit == .allEnglish ? .english : .korean
        var wordStart = true
        var previousWasKorean: Bool?
        var rows: [Row] = []
        var meant = ""
        var typed: [(key: Character, mode: InputMode)] = []

        func end(with boundary: Character) {
            defer { meant = ""; typed = [] }
            guard !typed.isEmpty else { return }
            // A typo, in a word of letters of one language typed in one mode.
            var typo = false
            if typoRate > 0, typed.count >= 2, !typed.contains(where: { $0.mode != typed[0].mode }),
               let meantKorean = language(of: meant),
               meant.allSatisfy({ meantKorean ? (0xAC00...0xD7A3).contains($0.unicodeScalars.first!.value) : $0.isASCII && $0.isLetter }) {
                var random = SplitMix(seed: UInt64(index) &* 1_000_003 &+ UInt64(rows.count) &* 7919 &+ 17)
                if random.unit() < typoRate {
                    let mode = typed[0].mode
                    let keys = Self.typo(typed.map(\.key), random: &random)
                    if let strokes = KeyStroke.keys(typed: String(keys)) {
                        typed = keys.map { ($0, mode) }
                        meant = meantKorean ? TwoSetKorean.compose(strokes) : String(keys)
                        typo = true
                    }
                }
            }
            let keys = String(typed.map(\.key))
            let screen = typed[0].mode
            let mixedModes = typed.contains { $0.mode != screen }
            let shown = shown(typed)
            var row = Row(sentence: index, category: category, habit: habit, position: rows.count, keys: keys,
                          screen: screen, mixedModes: mixedModes, trailing: boundary, meant: meant, shown: shown,
                          previousWasKorean: previousWasKorean, hidden: isHiddenWord(meant, from: decider), baseline: nil,
                          reason: "", margin: 0, typo: typo)
            // The verdict is for a word typed in one mode; a source switch inside it is
            // the session's to follow.
            if !mixedModes {
                let trailing = String(boundary)
                let verdict = decider.ruleVerdict(word: keys, trailing: trailing, screen: screen,
                                              previousWasKorean: previousWasKorean)
                let before = shown + trailing
                let after = verdict.plan.map { String(before.dropLast(min($0.deleteCount, before.count))) + $0.insert } ?? before
                row.baseline = String(after.dropLast(trailing.count))
                row.reason = verdict.reason.rawValue
                row.margin = verdict.margin
            }
            rows.append(row)
            if let language = language(of: meant) { previousWasKorean = language }
        }

        for character in sentence + " " {
            let key = Simulation.sessionKey(character)
            if let boundary = key.endsWord {
                end(with: boundary)
                if character == " " { wordStart = true }
                continue
            }
            meant.append(character)
            for (stroke, language) in Simulation.keys(of: String(character)) {
                if let language {
                    switch habit {
                    case .correct: mode = language
                    case .wordStart: if wordStart { mode = language }
                    case .forgetBack: if language == .english { mode = .english }
                    case .allEnglish, .allKorean: break
                    }
                    wordStart = false
                }
                typed.append((stroke, mode))
            }
        }
        return rows
    }

    /// Lines of English words drawn by use, a capital and a full stop as typed.
    static func englishLines(_ count: Int, raw: URL, seed: UInt64, heldOutToo: Bool) throws -> [String] {
        let words = try readCounts(raw.appendingPathComponent("en/words.tsv"))
            .filter { word, _ in word.allSatisfy { $0.isASCII && $0.isLetter } && (heldOutToo || !isHeldOut(word)) }
        var cumulative: [Double] = []
        var total = 0.0
        for (_, count) in words {
            total += count
            cumulative.append(total)
        }
        var random = SplitMix(seed: seed)
        func draw() -> String {
            let target = random.unit() * total
            var low = 0, high = cumulative.count - 1
            while low < high {
                let middle = (low + high) / 2
                if cumulative[middle] < target { low = middle + 1 } else { high = middle }
            }
            return words[low].0
        }
        return (0..<count).map { _ in
            let length = 4 + Int(random.unit() * 7)
            var line = (0..<length).map { _ in draw() }
            line[0] = line[0].prefix(1).uppercased() + line[0].dropFirst()
            return line.joined(separator: " ") + "."
        }
    }

    /// A small seeded generator, so the same arguments make the same file.
    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    static func main(arguments: [String]) throws {
        func option(_ name: String) -> String? { arguments.firstIndex(of: name).map { arguments[$0 + 1] } }
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        var scenarios = try String(contentsOfFile: arguments[3], encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && $0.contains("\t") }
            .map { line -> (String, String) in
                let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
                return (parts[0], parts[1])
            }
        let seed = UInt64(option("--seed") ?? "28") ?? 28
        let typoRate = option("--typos").flatMap(Double.init) ?? 0
        if let english = option("--english").flatMap(Int.init), english > 0 {
            let raw = URL(fileURLWithPath: option("--raw") ?? "../../data/raw")
            scenarios += try englishLines(english, raw: raw, seed: seed, heldOutToo: arguments.contains("--all-english")).map { ("영어", $0) }
        }

        var out = "sentence\tcategory\thabit\tposition\tkeys\tscreen\tmixed_modes\ttrailing\tmeant\tshown\tneeds_fix\tprevious\thidden\tbaseline\tbaseline_right\treason\tmargin\ttypo\n"
        // Per habit: words needing a fix and fixed, words right as typed and kept.
        var tally: [String: (fix: Int, fixed: Int, keep: Int, kept: Int)] = [:]
        var hiddenTally = (fix: 0, fixed: 0, keep: 0, kept: 0)
        var count = 0
        for (index, (category, sentence)) in scenarios.enumerated() {
            for habit in Simulation.Policy.allCases {
                for row in rows(sentence, index: index, category: category, habit: habit, decider: decider,
                                typoRate: typoRate) {
                    count += 1
                    let needsFix = row.shown != row.meant
                    let right = row.baseline.map { $0 == row.meant }
                    let previous = row.previousWasKorean.map { $0 ? "ko" : "en" } ?? "-"
                    let fields: [String] = [
                        String(row.sentence), row.category, row.habit.rawValue, String(row.position), row.keys,
                        row.screen == .korean ? "ko" : "en", row.mixedModes ? "1" : "0", row.trailing == " " ? "SP" : String(row.trailing),
                        row.meant, row.shown, needsFix ? "1" : "0", previous, row.hidden ? "1" : "0",
                        row.baseline ?? "", right.map { $0 ? "1" : "0" } ?? "", row.reason, String(format: "%.3f", row.margin), row.typo ? "1" : "0",
                    ]
                    out += fields.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") + "\n"
                    guard let right else { continue }
                    var entry = tally[row.habit.rawValue] ?? (0, 0, 0, 0)
                    if needsFix { entry.fix += 1; if right { entry.fixed += 1 } } else { entry.keep += 1; if right { entry.kept += 1 } }
                    tally[row.habit.rawValue] = entry
                    if row.hidden {
                        if needsFix { hiddenTally.fix += 1; if right { hiddenTally.fixed += 1 } }
                        else { hiddenTally.keep += 1; if right { hiddenTally.kept += 1 } }
                    }
                }
            }
        }
        try out.write(toFile: arguments[4], atomically: true, encoding: .utf8)

        func rate(_ hit: Int, _ total: Int) -> String { String(format: "%.2f%% (%d/%d)", Double(hit) / Double(max(total, 1)) * 100, hit, total) }
        print("문장 \(scenarios.count)개, 단어 \(count)개 → \(arguments[4])")
        print("지금 엔진(기준선), 한 모드로 친 단어만:")
        for habit in Simulation.Policy.allCases {
            guard let entry = tally[habit.rawValue] else { continue }
            print("  \(habit.rawValue): 고칠 단어 고침 \(rate(entry.fixed, entry.fix)), 맞는 단어 그대로 \(rate(entry.kept, entry.keep))")
        }
        guard hiddenTally.fix + hiddenTally.keep > 0 else { return }
        print("  사전에서 숨긴 단어: 고칠 단어 고침 \(rate(hiddenTally.fixed, hiddenTally.fix)), 맞는 단어 그대로 \(rate(hiddenTally.kept, hiddenTally.keep))")
    }
}
