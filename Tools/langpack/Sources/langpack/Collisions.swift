import Foundation
import KeyboardItdaEngine

/// `langpack collisions <pack> [--log typing-dev.jsonl] [--out <dir>] [--mine <file>]`
///
/// Key sequences that are a real word in both languages of the pack (sms: 는 and sms, to: 새
/// and to): no single answer for the keys is right, so the language must come from around
/// the word (user, 2026-12-23). Two parts, the same for any pair of languages:
///
/// 1. From the pack's word lists: every such key sequence, how common each reading is, what
///    kind of word each side is, and what the engine does with it now in either mode.
///    → `<out>/collisions.tsv` (counts only, no text).
/// 2. From the person's typing log, where given: for those keys, which side they meant, and
///    what stood before and after when they meant each. → `--mine` (stays on this Mac; it
///    holds words the person typed).
///
/// What is language-specific is only how keys read in each language (here two-set Hangul
/// against QWERTY) and what a particle is; a pair without syllable composition (ЙЦУКЕН and
/// QWERTY) reads letter for letter, which is simpler.
enum Collisions {
    struct Item {
        let keys: String
        let korean: String
        let english: String
        let koreanPerMillion: Double
        let englishPerMillion: Double
        /// What the Korean side is: a particle (는), one syllable (새), or a word (지금).
        let koreanKind: String
        /// log10 of Korean over English use: above 1 Korean is ten times as common.
        var balance: Double { log10(max(koreanPerMillion, 0.001) / max(englishPerMillion, 0.001)) }
        var side: String { balance >= 1 ? "한국어 쪽" : balance <= -1 ? "영어 쪽" : "비슷" }
        let typedInEnglish: String
        let typedInKorean: String
        /// The pack's English list has the word (the build drops most that spell Korean).
        let inPack: Bool
    }

    static func main(arguments: [String]) throws {
        let pack = URL(fileURLWithPath: arguments[2])
        let decider = try loadDecider(pack)
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
        let minimum = Double(value("--min") ?? "") ?? 0.5

        // Per million words on each side, so the two lists compare.
        let englishTotal = 1_000.0   // en.words counts are per billion
        let koreanTotal = try total(of: pack.appendingPathComponent("ko.words")) / 1_000_000
        let particles = Set(JosaSplitter.particles)

        var items: [Item] = []
        // The pack's English list leaves out words whose keys spell common Korean (sms, dl, rk),
        // so the collisions are best read from the list it was built from (`--english
        // data/raw/en/words.tsv`); each item then says whether the pack kept the word.
        let englishList = value("--english").map { URL(fileURLWithPath: $0) } ?? pack.appendingPathComponent("en.words")
        for line in try String(contentsOf: englishList, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let count = Double(parts[1]) else { continue }
            let word = String(parts[0])
            guard word.count >= 2, word.allSatisfy({ $0.isASCII && $0.isLowercase }) else { continue }
            let englishPerMillion = count / englishTotal
            guard englishPerMillion >= minimum, let keys = KeyStroke.keys(typed: word) else { continue }
            let korean = TwoSetKorean.compose(keys)
            // Whole syllables only: ㅅㄷㄴㅅ is no word.
            guard korean.unicodeScalars.allSatisfy({ (0xAC00...0xD7A3).contains($0.value) }) else { continue }
            // A particle stands alone after an English word with a space (pc 는, ai 가), which
            // written Korean (the word list) almost never shows: it counts as common.
            let isParticle = particles.contains(korean)
            let koreanPerMillion = isParticle ? max(decider.koreanCount(korean) / koreanTotal, 100)
                                              : decider.koreanCount(korean) / koreanTotal
            guard koreanPerMillion >= minimum else { continue }
            let kind = isParticle ? "조사" : korean.count == 1 ? "한 글자" : "낱말"
            func outcome(_ screen: InputMode) -> String {
                let verdict = decider.verdict(word: word, trailing: " ", screen: screen)
                guard let plan = verdict.plan else { return screen == .korean ? "한" : "영" }
                return plan.target == .korean ? "한" : "영"
            }
            items.append(Item(keys: word, korean: korean, english: word, koreanPerMillion: koreanPerMillion,
                              englishPerMillion: englishPerMillion, koreanKind: kind,
                              typedInEnglish: outcome(.english), typedInKorean: outcome(.korean),
                              inPack: decider.englishWords.count(word) > 0))
        }
        // The ones that matter first: both sides in common use.
        items.sort { min($0.koreanPerMillion, $0.englishPerMillion) > min($1.koreanPerMillion, $1.englishPerMillion) }

        var tsv = "# Keys that are a word in both languages; per million words; made by langpack collisions.\n"
        tsv += "keys\tko\ten\tko_per_million\ten_per_million\tko_kind\tbalance\tside\ttyped_en_gives\ttyped_ko_gives\ten_in_pack\n"
        for item in items {
            tsv += [item.keys, item.korean, item.english, String(format: "%.2f", item.koreanPerMillion),
                    String(format: "%.2f", item.englishPerMillion), item.koreanKind, String(format: "%.2f", item.balance),
                    item.side, item.typedInEnglish, item.typedInKorean, item.inPack ? "yes" : "no"].joined(separator: "\t") + "\n"
        }
        // The keys alone, for the app (LangPacks/<pair>/collisions.tsv): where a fix keeps
        // the words around it.
        if let list = value("--pack-list") {
            var text = "# Keys that are a word in both languages (langpack collisions); a fix of one keeps its neighbours.\nkeys\tko\ten\n"
            for item in items.sorted(by: { $0.keys < $1.keys }) { text += "\(item.keys)\t\(item.korean)\t\(item.english)\n" }
            try text.write(toFile: list, atomically: true, encoding: .utf8)
        }
        if let out = value("--out") {
            try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try tsv.write(toFile: (out as NSString).appendingPathComponent("collisions.tsv"), atomically: true, encoding: .utf8)
        }

        // Summary.
        print("양쪽 다 단어인 키: \(items.count)개 (양쪽 모두 백만 단어당 \(minimum) 이상)")
        for side in ["비슷", "한국어 쪽", "영어 쪽"] {
            let group = items.filter { $0.side == side }
            let kinds = Dictionary(grouping: group, by: \.koreanKind).mapValues(\.count)
            print("  \(side): \(group.count)  (조사 \(kinds["조사"] ?? 0), 한 글자 \(kinds["한 글자"] ?? 0), 낱말 \(kinds["낱말"] ?? 0))")
        }
        let leaveEnglish = items.filter { $0.typedInEnglish == "영" }.count
        let leaveKorean = items.filter { $0.typedInKorean == "한" }.count
        print("  지금 엔진: 영문 상태로 치면 그대로 \(leaveEnglish), 한글 상태로 치면 그대로 \(leaveKorean), 영어 목록에서 빠진 단어 \(items.filter { !$0.inPack }.count)")
        print("-- 양쪽 다 많이 쓰는 것 (앞 30)")
        for item in items.prefix(30) {
            print("   \(item.keys)\t\(item.korean) / \(item.english)\t한 \(String(format: "%.1f", item.koreanPerMillion))  영 \(String(format: "%.1f", item.englishPerMillion))\t\(item.koreanKind)\t영문→\(item.typedInEnglish) 한글→\(item.typedInKorean)\(item.inPack ? "" : "  (영어 목록에 없음)")")
        }

        if let log = value("--log") {
            try mine(log: log, items: items, out: value("--mine"))
        }
    }

    private static func total(of file: URL) throws -> Double {
        var sum = 0.0
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if let tab = line.lastIndex(of: "\t"), let count = Double(line[line.index(after: tab)...]) { sum += count }
        }
        return sum
    }

    /// One use of colliding keys in the person's log: what they meant in the end, and what
    /// was before and after.
    private struct Use {
        let keys: String
        var meant: String
        let before: String
        let beforeKind: String
        var after = ""
        var afterKind = "?"
        var fixed = false
        let app: String
        let time: Date
    }

    private static func kind(of word: String) -> String {
        if word.isEmpty { return "줄 처음" }
        let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
        if letters.isEmpty { return "기호" }
        if letters.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) { return "한" }
        if letters.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) { return "숫자" }
        return "영"
    }

    private static func side(of result: String) -> String {
        kind(of: result.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func mine(log: String, items: [Item], out: String?) throws {
        let wanted = Set(items.map(\.keys))
        let iso = ISO8601DateFormatter()
        var uses: [Use] = []
        var open: [String: Int] = [:]   // app → index of its last word in `uses`, waiting for the next word
        let text = try String(contentsOfFile: log, encoding: .utf8)
        for line in text.split(separator: "\n") {
            guard line.contains("\"event\":\"단어\"") || line.contains("\"event\":\"학습\""),
                  let data = line.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = event["event"] as? String, let app = event["app"] as? String,
                  let stamp = event["t"] as? String, let time = iso.date(from: stamp)
            else { continue }
            if name == "학습" {
                // A fix right after: what the person meant.
                if let index = open[app], let keys = event["keys"] as? String, keys.lowercased() == uses[index].keys,
                   time.timeIntervalSince(uses[index].time) < 8, let meant = event["meant"] as? String {
                    uses[index].meant = meant == "한" ? "한" : "영"
                    uses[index].fixed = true
                }
                continue
            }
            guard let rawKeys = event["keys"] as? String, let result = event["result"] as? String else { continue }
            let resultSide = side(of: result)
            // The word before this one closes: this one is its next word.
            if let index = open[app], time.timeIntervalSince(uses[index].time) < 20, uses[index].after.isEmpty {
                uses[index].after = result.trimmingCharacters(in: .whitespacesAndNewlines)
                uses[index].afterKind = resultSide
            }
            open[app] = nil
            let keys = rawKeys.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?\"'()"))
            guard wanted.contains(keys), resultSide == "한" || resultSide == "영" else { continue }
            let words = ((event["line"] as? String) ?? "").split(separator: " ").map(String.init)
            let before = words.count >= 2 ? words[words.count - 2] : ""
            uses.append(Use(keys: keys, meant: resultSide, before: before, beforeKind: kind(of: before), app: app, time: time))
            open[app] = uses.count - 1
        }

        let byKeys = Dictionary(grouping: uses, by: \.keys)
        let both = byKeys.filter { _, list in Set(list.map(\.meant)).count == 2 }
        print("")
        print("-- 내 기록: 겹치는 키 \(byKeys.count)개를 \(uses.count)번 씀, 그중 양쪽으로 다 쓴 키 \(both.count)개")
        var report = "keys\tmeant\tcount\tfixed\tbefore_kind\tafter_kind\tbefore_words\tafter_words\n"
        for (keys, list) in both.sorted(by: { $0.value.count > $1.value.count }) {
            let reading = items.first { $0.keys == keys }?.korean ?? ""
            var line = "   \(keys) (\(reading)/\(keys)) \(list.count)번:"
            for meant in ["한", "영"] {
                let group = list.filter { $0.meant == meant }
                guard !group.isEmpty else { continue }
                func tally(_ values: [String]) -> String {
                    Dictionary(grouping: values, by: { $0 }).mapValues(\.count)
                        .sorted { $0.value > $1.value }.prefix(4).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                }
                let fixed = group.filter(\.fixed).count
                line += "  [\(meant) \(group.count), 고침 \(fixed); 앞: \(tally(group.map(\.beforeKind))); 뒤: \(tally(group.map(\.afterKind)))]"
                report += [keys, meant, "\(group.count)", "\(fixed)", tally(group.map(\.beforeKind)), tally(group.map(\.afterKind)),
                           tally(group.map(\.before).filter { !$0.isEmpty }), tally(group.map(\.after).filter { !$0.isEmpty })]
                    .joined(separator: "\t") + "\n"
            }
            print(line)
        }
        if let out { try report.write(toFile: out, atomically: true, encoding: .utf8) }

        // How well each way of deciding would have done on these uses, each use judged by the
        // others only (leave one out), so a rule is not graded on what it learned from.
        func accuracy(_ signature: (Use) -> String, among list: [Use]) -> Double {
            var counts: [String: [String: Int]] = [:]
            for use in list { counts[use.keys + "|" + signature(use), default: [:]][use.meant, default: 0] += 1 }
            var keyCounts: [String: [String: Int]] = [:]
            for use in list { keyCounts[use.keys, default: [:]][use.meant, default: 0] += 1 }
            var right = 0
            for use in list {
                var here = counts[use.keys + "|" + signature(use)] ?? [:]
                here[use.meant, default: 0] -= 1
                var fallback = keyCounts[use.keys] ?? [:]
                fallback[use.meant, default: 0] -= 1
                let pool = here.values.reduce(0, +) > 0 ? here : fallback
                let guess = (pool["한"] ?? 0) >= (pool["영"] ?? 0) ? "한" : "영"
                if guess == use.meant { right += 1 }
            }
            return Double(right) / Double(max(list.count, 1)) * 100
        }
        let twoSided = uses.filter { both[$0.keys] != nil }
        print("-- 양쪽으로 다 쓴 키 \(twoSided.count)번을 무엇으로 판단하면 맞히나 (나머지로 배워 하나씩 맞힘)")
        print("   단어 하나에 답 하나 (지금 학습 방식)  \(String(format: "%.1f", accuracy({ _ in "" }, among: twoSided)))%")
        print("   + 앞 단어의 언어                     \(String(format: "%.1f", accuracy({ $0.beforeKind }, among: twoSided)))%")
        print("   + 뒤 단어의 언어                     \(String(format: "%.1f", accuracy({ $0.afterKind }, among: twoSided)))%")
        print("   + 앞과 뒤 단어의 언어                \(String(format: "%.1f", accuracy({ $0.beforeKind + ">" + $0.afterKind }, among: twoSided)))%")
        // The words themselves, where the same neighbour was seen before (넷플릭스 새 시리즈,
        // need to fix), else their languages, else the keys alone.
        func backoff(_ list: [Use]) -> Double {
            var exact: [String: [String: Int]] = [:], kinds: [String: [String: Int]] = [:], keys: [String: [String: Int]] = [:]
            func sig(_ u: Use) -> (String, String, String) {
                (u.keys + "|" + u.before + ">" + u.after, u.keys + "|" + u.beforeKind + ">" + u.afterKind, u.keys)
            }
            for use in list {
                let (a, b, c) = sig(use)
                exact[a, default: [:]][use.meant, default: 0] += 1
                kinds[b, default: [:]][use.meant, default: 0] += 1
                keys[c, default: [:]][use.meant, default: 0] += 1
            }
            var right = 0
            for use in list {
                let (a, b, c) = sig(use)
                var pool: [String: Int] = [:]
                for table in [exact[a] ?? [:], kinds[b] ?? [:], keys[c] ?? [:]] {
                    var here = table
                    here[use.meant, default: 0] -= 1
                    if here.values.reduce(0, +) > 0 { pool = here; break }
                }
                if ((pool["한"] ?? 0) >= (pool["영"] ?? 0) ? "한" : "영") == use.meant { right += 1 }
            }
            return Double(right) / Double(max(list.count, 1)) * 100
        }
        print("   + 앞뒤 단어 자체 (처음 보면 언어로)  \(String(format: "%.1f", backoff(twoSided)))%")
        // The uses the person fixed by hand: the ones the engine got wrong, the real test.
        let fixedUses = twoSided.filter(\.fixed)
        print("   손으로 고친 \(fixedUses.count)번만: 답 하나 \(String(format: "%.1f", accuracy({ _ in "" }, among: fixedUses)))% · 앞뒤 단어 \(String(format: "%.1f", backoff(fixedUses)))%")
    }
}
