import Foundation
import KeyboardItdaEngine

// langpack build <raw> <out> [--holdout]   raw word counts → LangPacks files
// langpack eval  <pack> <raw>              decision accuracy on held-out words (spec 9.3)
// langpack mixed <pack>                    English + Korean tail (cps가, commit했어요) by structure
// langpack typos <pack> <raw>              the switch while typing against Korean slips
//
// --holdout leaves every tenth English word out of the pack, so eval can measure English
// words the engine has never seen. The shipped pack is built without it.
// --hide leaves out another tenth of each language's words past the 20,000 most used
// (`isHidden`; an unknown word is a rare one, never 있는): the pack that `langpack gen`
// makes training examples with, so the engine practises unknown words.

/// Wikipedia layout words that survive the markup stripping.
let markupWords: Set<String> = ["분류", "섬네일", "파일", "그림"]

func readCounts(_ url: URL) throws -> [(String, Double)] {
    try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
        guard let tab = line.firstIndex(of: "\t"), let count = Double(line[line.index(after: tab)...]) else { return nil }
        return (String(line[..<tab]), count)
    }
}

func write(_ rows: [(String, Double)], to url: URL) throws {
    let text = rows.map { "\($0.0)\t\(Int($0.1.rounded()))" }.joined(separator: "\n") + "\n"
    try text.write(to: url, atomically: true, encoding: .utf8)
}

func writeNgrams(_ counts: [String: Double], to url: URL) throws {
    // Two decimals keep the damped weights; grams seen once in passing are dropped.
    let text = counts.filter { $0.value >= 1 }.sorted { $0.key < $1.key }
        .map { "\($0.key)\t\(String(format: "%.2f", $0.value))" }.joined(separator: "\n") + "\n"
    try text.write(to: url, atomically: true, encoding: .utf8)
}

/// Frequent words would drown the key patterns of everything else; damp by log.
func weight(_ count: Double) -> Double { 1 + log(count) }

func isHeldOut(_ word: String) -> Bool {
    word.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 10 == 0
}

/// A tenth of both languages' words, apart from the held-out tenth: hidden from the pack
/// training examples are made with.
let hiddenFromRank = 20000
let chatWeight = 1.0

func isHidden(_ word: String) -> Bool {
    word.unicodeScalars.reduce(UInt32(13)) { ($0 &* 37) &+ $1.value } % 10 == 3
}

func build(raw: URL, out: URL, holdout: Bool, hide: Bool = false) throws {
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    func common(_ rows: [(String, Double)]) -> Set<String> {
        Set(rows.sorted { $0.1 > $1.1 }.prefix(hiddenFromRank).map(\.0))
    }
    // Chat words (굳, 걍, 노잼) from the training half of the chat sources, weighted so
    // chat is about a quarter of the Korean: people type chat more than encyclopedias.
    var merged: [String: Double] = [:]
    for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_train.tsv")) { merged[word, default: 0] += count }
    let chat = raw.appendingPathComponent("ko/chat_eojeol_train.tsv")
    if FileManager.default.fileExists(atPath: chat.path) {
        for (word, count) in try readCounts(chat) { merged[word, default: 0] += count * chatWeight }
    }
    let allKorean = merged.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    let commonKorean = hide ? common(allKorean) : []
    let korean = allKorean
        .filter { !markupWords.contains($0.0) && $0.1 >= 2 && !(hide && isHidden($0.0) && !commonKorean.contains($0.0)) }
    var koreanCounts: [String: Double] = [:]
    var koreanGrams: [String: Double] = [:]
    for (word, count) in korean {
        guard let keys = TwoSetKorean.decompose(word) else { continue }
        KeyModel.count(KeyModel.koreanKeys(keys.typedText), weight: weight(count), into: &koreanGrams)
        koreanCounts[word] = count
    }

    // wordfreq's English list carries Korean typed in English mode (gk = 하, dms = 은).
    // A word whose keys spell a common Korean word is dropped unless the system's English
    // dictionary has it (aha spells 몸, tor 색, and both are English), or the English model
    // would learn Korean key patterns. The dictionary is only read here, never shipped.
    let dictionary = Set((try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8))?
        .split(separator: "\n").map { $0.lowercased() } ?? [])
    var dropped: [String] = []
    var englishRows: [(String, Double)] = []
    var englishGrams: [String: Double] = [:]
    let allEnglish = try readCounts(raw.appendingPathComponent("en/words.tsv"))
    let commonEnglish = hide ? common(allEnglish) : []
    for (word, count) in allEnglish {
        guard let keys = KeyStroke.keys(typed: word) else { continue }
        let reading = TwoSetKorean.compose(keys)
        if !dictionary.contains(word), (koreanCounts[reading] ?? 0) >= 50 {
            dropped.append(word)
            continue
        }
        if holdout && isHeldOut(word) || hide && isHidden(word) && !commonEnglish.contains(word) { continue }
        englishRows.append((word, count))
        KeyModel.count(KeyModel.englishKeys(word), weight: weight(count), into: &englishGrams)
    }

    try writeNgrams(koreanGrams, to: out.appendingPathComponent("ko.ngram"))
    try writeNgrams(englishGrams, to: out.appendingPathComponent("en.ngram"))
    try write(korean.filter { $0.1 >= 3 }, to: out.appendingPathComponent("ko.words"))
    try write(englishRows, to: out.appendingPathComponent("en.words"))
    print("ko: \(korean.count) words, \(koreanGrams.count) grams; en: \(englishRows.count) words, \(englishGrams.count) grams")
    print("dropped \(dropped.count) English entries that spell Korean, e.g. \(dropped.prefix(15).joined(separator: " "))")
}

func loadDecider(_ pack: URL) throws -> Decider {
    func text(_ name: String) throws -> String {
        try String(contentsOf: pack.appendingPathComponent(name), encoding: .utf8)
    }
    var decider = Decider(korean: KeyModel(parsing: try text("ko.ngram")), english: KeyModel(parsing: try text("en.ngram")),
                          koreanWords: Lexicon(parsing: try text("ko.words")), englishWords: Lexicon(parsing: try text("en.words")))
    if let dictionary = try? text("en.dict") { decider.dictionaryParticleLike = Set(dictionary.split(separator: "\n").map(String.init)) }
    if let tails = try? text("tails.tsv") { JosaSplitter.useTails(parsing: tails) }
    // WORD_SCORE=0 measures the rules alone.
    if ProcessInfo.processInfo.environment["WORD_SCORE"] != "0", let score = try? text("score.tsv") {
        decider.wordScore = WordScore(parsing: score)
    }
    return decider
}

struct Tally {
    var hit = 0.0, total = 0.0
    var misses: [(String, Double, String)] = []
    mutating func add(_ good: Bool, _ weight: Double, _ label: @autoclosure () -> String) {
        total += weight
        if good { hit += weight } else if misses.count < 4000 { misses.append((label(), weight, "")) }
    }
    var rate: Double { total == 0 ? 0 : hit / total * 100 }
}

func pct(_ value: Double) -> String { String(format: "%.2f%%", value) }

/// With `oov` the pack was built with --holdout: English is judged on the held-out words
/// only, each counted once (a held-out `of` would say nothing about real typing). Without
/// it, every English word counts by how often it is used.
nonisolated(unsafe) var oov = false

func evaluate(pack: URL, raw: URL, decider: Decider, verbose: Bool) throws -> (restoreKo: Double, falseKo: Double, restoreEn: Double, falseEn: Double, mixed: Double, mixedWrong: Double) {
    // Korean: held-out articles, every word weighted by how often it occurs.
    var restoreKo = Tally(), keepKo = Tally()
    for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
        guard let typed = TwoSetKorean.decompose(word)?.typedText else { continue }
        // Typed in English mode by mistake: should come back as the word.
        let wrong = decider.verdict(word: typed, trailing: " ", screen: .english, previousWasKorean: true)
        restoreKo.add(wrong.plan?.insert == word + " ", count, "\(word)/\(typed) \(wrong.reason.rawValue) \(String(format: "%.2f", wrong.margin))")
        // Typed in Korean mode: must be left alone.
        let right = decider.verdict(word: typed, trailing: " ", screen: .korean, previousWasKorean: true)
        keepKo.add(right.plan == nil, count, "\(word) → \(right.plan?.insert ?? "") \(right.reason.rawValue) \(String(format: "%.2f", right.margin))")
    }

    // English: held-out words when the pack was built with --holdout, else all of them.
    var restoreEn = Tally(), keepEn = Tally()
    let englishWordsToTest = try readCounts(raw.appendingPathComponent("en/words.tsv"))
        .filter { !oov || isHeldOut($0.0) }.map { ($0.0, oov ? 1 : $0.1) }
    for (word, count) in englishWordsToTest {
        guard let keys = KeyStroke.keys(typed: word) else { continue }
        let wrong = decider.verdict(word: word, trailing: " ", screen: .korean, previousWasKorean: false)
        restoreEn.add(wrong.plan?.insert == word + " ", count, "\(word)/\(TwoSetKorean.compose(keys)) \(wrong.reason.rawValue) \(String(format: "%.2f", wrong.margin))")
        let right = decider.verdict(word: word, trailing: " ", screen: .english, previousWasKorean: false)
        keepEn.add(right.plan == nil, count, "\(word) → \(right.plan?.insert ?? "") \(right.reason.rawValue) \(String(format: "%.2f", right.margin))")
    }

    // English words inside Korean sentences: the particle rule is live there.
    var keepEnInKorean = Tally(), keepEnFirst = Tally()
    for (word, count) in englishWordsToTest {
        let right = decider.verdict(word: word, trailing: " ", screen: .english, previousWasKorean: true)
        keepEnInKorean.add(right.plan == nil, count, "\(word) → \(right.plan?.insert ?? "") \(right.reason.rawValue)")
        // First word of a message, or after a click: nothing known before it.
        let first = decider.verdict(word: word, trailing: " ", screen: .english, previousWasKorean: nil)
        keepEnFirst.add(first.plan == nil, count, "\(word) → \(first.plan?.insert ?? "") \(first.reason.rawValue)")
    }

    // English name + particle typed all in English mode (Python은 as Pythondms).
    var mixed = Tally(), mixedWrong = 0.0, mixedFirst = Tally()
    for (token, count) in try readCounts(raw.appendingPathComponent("ko/mixed_eval.tsv")) {
        guard let start = token.firstIndex(where: { !$0.isASCII }) else { continue }
        let particle = String(token[start...])
        guard JosaSplitter.particles.contains(particle), let keys = TwoSetKorean.decompose(particle) else { continue }
        let typed = String(token[..<start]) + keys.typedText
        let verdict = decider.verdict(word: typed, trailing: " ", screen: .english, previousWasKorean: true)
        let insert = verdict.plan.map { String(typed.dropLast($0.deleteCount - 1)) + $0.insert }
        mixed.add(insert == token + " ", count, "\(token)/\(typed) → \(insert ?? "그대로") \(verdict.reason.rawValue) \(String(format: "%.2f", verdict.margin))")
        if verdict.plan != nil && insert != token + " " { mixedWrong += count }
        let first = decider.verdict(word: typed, trailing: " ", screen: .english, previousWasKorean: nil)
        let firstInsert = first.plan.map { String(typed.dropLast($0.deleteCount - 1)) + $0.insert }
        mixedFirst.add(firstInsert == token + " ", count, "\(token)/\(typed) → \(firstInsert ?? "그대로") \(first.reason.rawValue)")
    }

    // The preview runs the verdict on every prefix while a word is typed: a word typed
    // in the right mode must not show one on the way.
    var previewKo = Tally(), previewEn = Tally(), earlyKo = Tally(), earlyEn = Tally()
    let previewMinimum = Int(ProcessInfo.processInfo.environment["PREVIEW_MIN"] ?? "") ?? 3
    let previewKnownAtOnce = ProcessInfo.processInfo.environment["PREVIEW_KNOWN"] != "0"
    let previewRun = Int(ProcessInfo.processInfo.environment["PREVIEW_RUN"] ?? "") ?? 3
    /// The first prefix length at which the preview shows: `previewRun` prefixes in a row
    /// with a plan, the shortest at least `previewMinimum` keys.
    func previewAt(_ typed: String, _ screen: InputMode, _ previous: Bool?) -> Int? {
        var run = 0
        for length in stride(from: previewMinimum, through: typed.count, by: 1) {
            let verdict = decider.verdict(word: String(typed.prefix(length)), trailing: " ", screen: screen, previousWasKorean: previous)
            run = verdict.plan == nil ? 0 : run + 1
            if run >= previewRun { return length }
            // A listed word in the other reading shows at once.
            if verdict.plan != nil, previewKnownAtOnce, verdict.reason == .knownWord, length >= 5 { return length }
        }
        return nil
    }
    for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
        guard let typed = TwoSetKorean.decompose(word)?.typedText else { continue }
        let shown = previewAt(typed, .korean, true)
        previewKo.add(shown == nil, count, "\(word) → \(shown.map { String(typed.prefix($0)) } ?? "")")
        // Typed in English mode by mistake: shown before the last key, the useful case.
        if typed.count > 3, let at = previewAt(typed, .english, true) { earlyKo.add(at < typed.count, count, word) }
    }
    for (word, count) in englishWordsToTest {
        let shown = previewAt(word, .english, false)
        previewEn.add(shown == nil, count, "\(word) → \(shown.map { String(word.prefix($0)) } ?? "")")
        if word.count > 3, let at = previewAt(word, .korean, false) { earlyEn.add(at < word.count, count, word) }
    }

    // The looser label: shown while a word looks typed in the wrong mode, two prefixes in
    // a row from three keys.
    var looseKo = Tally(), looseEn = Tally(), looseHitKo = Tally(), looseHitEn = Tally()
    var firstKeysKo = Tally(), firstKeysEn = Tally()
    let early = ProcessInfo.processInfo.environment["LABEL_EARLY"] != "0"
    func looseAt(_ typed: String, _ screen: InputMode) -> Int? {
        var run = 0
        for length in stride(from: 1, through: typed.count, by: 1) {
            let prefix = String(typed.prefix(length))
            if early, decider.cannotBeThisLanguage(word: prefix, screen: screen) { return length }
            guard length >= 3 else { continue }
            run = decider.looksMistyped(word: prefix, screen: screen) ? run + 1 : 0
            if run >= 2 { return length }
        }
        return nil
    }
    for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
        guard let typed = TwoSetKorean.decompose(word)?.typedText else { continue }
        let shown = looseAt(typed, .korean)
        looseKo.add(shown == nil, count, "\(word) → \(shown.map { String(typed.prefix($0)) } ?? "")")
        if typed.count > 3 { looseHitKo.add(looseAt(typed, .english).map { $0 < typed.count } ?? false, count, word) }
        if let at = looseAt(typed, .english) { firstKeysKo.add(at <= 2, count, word) }
    }
    for (word, count) in englishWordsToTest {
        let shown = looseAt(word, .english)
        looseEn.add(shown == nil, count, "\(word) → \(shown.map { String(word.prefix($0)) } ?? "")")
        if word.count > 3 { looseHitEn.add(looseAt(word, .korean).map { $0 < word.count } ?? false, count, word) }
        if let at = looseAt(word, .korean) { firstKeysEn.add(at <= 2, count, word) }
    }

    // Switching while typing, before the boundary: the first prefix at which the input
    // source would change. A wrong one is worse than a wrong label, so it must stay near 0.
    var switchKo = Tally(), switchEn = Tally(), switchHitKo = Tally(), switchHitEn = Tally(), switchSaved = Tally()
    let switchMinimum = Int(ProcessInfo.processInfo.environment["SWITCH_MIN"] ?? "") ?? 3
    let switchRun = Int(ProcessInfo.processInfo.environment["SWITCH_RUN"] ?? "") ?? 2
    func switchAt(_ typed: String, _ screen: InputMode, _ previous: Bool?) -> Int? {
        var run = 0
        for length in 1...typed.count {
            let prefix = String(typed.prefix(length))
            guard prefix.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
            let sure = length >= switchMinimum && decider.surelyOtherLanguage(word: prefix, screen: screen, previousWasKorean: previous, inTerminal: false)
            run = sure ? run + 1 : 0
            if run >= switchRun { return length }
        }
        return nil
    }
    for (word, count) in try readCounts(raw.appendingPathComponent("ko/eojeol_eval.tsv")) where !markupWords.contains(word) {
        guard let typed = TwoSetKorean.decompose(word)?.typedText else { continue }
        let wrongly = switchAt(typed, .korean, true)
        switchKo.add(wrongly == nil, count, "\(word) → \(wrongly.map { String(typed.prefix($0)) } ?? "")")
        let at = switchAt(typed, .english, true)
        switchHitKo.add(at.map { $0 < typed.count } ?? false, count, word)
        if let at, at < typed.count { switchSaved.add(true, Double(typed.count - at) / Double(typed.count) * count, word) }
    }
    for (word, count) in englishWordsToTest {
        let wrongly = switchAt(word, .english, false)
        switchEn.add(wrongly == nil, count, "\(word) → \(wrongly.map { String(word.prefix($0)) } ?? "")")
        switchHitEn.add(switchAt(word, .korean, false).map { $0 < word.count } ?? false, count, word)
    }

    if verbose {
        print("치는 중 전환: 바르게 칠 때 잘못 바꿈 한 \(pct(100 - switchKo.rate)) 영 \(pct(100 - switchEn.rate)) | 잘못 칠 때 마지막 키 전에 바꿈 한 \(pct(switchHitKo.rate)) 영 \(pct(switchHitEn.rate))")
        for (title, tally) in [("치는 중 잘못 바꾼 한국어", switchKo), ("치는 중 잘못 바꾼 영어", switchEn)] {
            print("-- \(title)")
            for miss in tally.misses.sorted(by: { $0.1 > $1.1 }).prefix(12) { print("   \(miss.0)  ×\(Int(miss.1))") }
        }
        print("느슨한 말풍선: 바르게 칠 때 잘못 뜸 한 \(pct(100 - looseKo.rate)) 영 \(pct(100 - looseEn.rate)) | 잘못 칠 때 마지막 키 전에 뜸 한 \(pct(looseHitKo.rate)) 영 \(pct(looseHitEn.rate))")
        print("   뜬 것 중 두 키 안에 뜸: 한 \(pct(firstKeysKo.rate)) 영 \(pct(firstKeysEn.rate))")
        for (title, tally) in [("느슨한 말풍선 잘못 뜬 한국어", looseKo), ("느슨한 말풍선 잘못 뜬 영어", looseEn)] {
            print("-- \(title)")
            for miss in tally.misses.sorted(by: { $0.1 > $1.1 }).prefix(12) { print("   \(miss.0)  ×\(Int(miss.1))") }
        }
        print("한글 상태로 바르게 치는 중 미리보기가 잘못 뜸 \(pct(100 - previewKo.rate))")
        print("영문 상태로 바르게 치는 중 미리보기가 잘못 뜸 \(pct(100 - previewEn.rate))")
        print("잘못 친 단어에서 마지막 키 전에 미리보기 뜸 한 \(pct(earlyKo.rate)) 영 \(pct(earlyEn.rate))")
        for (title, tally) in [("미리보기 잘못 뜬 한국어", previewKo), ("미리보기 잘못 뜬 영어", previewEn)] {
            print("-- \(title)")
            for miss in tally.misses.sorted(by: { $0.1 > $1.1 }).prefix(15) { print("   \(miss.0)  ×\(Int(miss.1))") }
        }
        print("한국어를 영문 상태로 침 → 복원     \(pct(restoreKo.rate))  (어절 \(Int(restoreKo.total)))")
        print("한국어를 한글 상태로 침 → 잘못 바꿈 \(pct(100 - keepKo.rate))")
        print("영어를 한글 상태로 침 → 복원       \(pct(restoreEn.rate))  (\(oov ? "처음 보는 영어 단어 \(Int(restoreEn.total))개, 단어당 1" : "영어 단어 빈도 가중"))")
        print("영어를 영문 상태로 침 → 잘못 바꿈   \(pct(100 - keepEn.rate))")
        print("영어를 한국어 문장 속에서 영문 상태로 침 → 잘못 바꿈 \(pct(100 - keepEnInKorean.rate))")
        print("영어를 문장 맨 앞에서 영문 상태로 침 → 잘못 바꿈 \(pct(100 - keepEnFirst.rate))")
        print("영문+조사 → 복원 \(pct(mixed.rate)), 엉뚱하게 바꿈 \(pct(mixedWrong / max(mixed.total, 1) * 100))  (\(Int(mixed.total)))")
        print("영문+조사가 문장 맨 앞 → 복원 \(pct(mixedFirst.rate))")
        for (title, tally) in [("잘못 바꾼 영어 (상위)", keepEn), ("한국어 문장 속 잘못 바꾼 영어", keepEnInKorean),
                               ("문장 맨 앞 잘못 바꾼 영어", keepEnFirst), ("문장 맨 앞 영문+조사 실패", mixedFirst), ("잘못 바꾼 한국어 (상위)", keepKo),
                               ("못 고친 한국어 (상위)", restoreKo), ("못 고친 영어 (상위)", restoreEn),
                               ("영문+조사 실패", mixed)] {
            print("-- \(title)")
            for miss in tally.misses.sorted(by: { $0.1 > $1.1 }).prefix(12) { print("   \(miss.0)  ×\(Int(miss.1))") }
        }
    }
    return (restoreKo.rate, 100 - keepKo.rate, restoreEn.rate, max(100 - keepEn.rate, 100 - keepEnInKorean.rate), mixed.rate,
            mixedWrong / max(mixed.total, 1) * 100)
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "build":
    try build(raw: URL(fileURLWithPath: arguments[2]), out: URL(fileURLWithPath: arguments[3]),
              holdout: arguments.contains("--holdout"), hide: arguments.contains("--hide"))
case "eval":
    oov = arguments.contains("--oov")
    let pack = URL(fileURLWithPath: arguments[2]), raw = URL(fileURLWithPath: arguments[3])
    var decider = try loadDecider(pack)
    if arguments.contains("--grid") {
        print("withWord\twithoutWord\t한복원\t한오변환\t영복원\t영오변환\t조사복원")
        for withWord in [0.0, 0.2, 0.4, 0.8] {
            for withoutWord in [0.8, 1.2, 1.6, 2.0, 2.5] {
                decider.thresholds.withWord = withWord
                decider.thresholds.withoutWord = withoutWord
                let r = try evaluate(pack: pack, raw: raw, decider: decider, verbose: false)
                print("\(withWord)\t\(withoutWord)\t\(pct(r.restoreKo))\t\(pct(r.falseKo))\t\(pct(r.restoreEn))\t\(pct(r.falseEn))\t\(pct(r.mixed))")
            }
        }
    } else {
        _ = try evaluate(pack: pack, raw: raw, decider: decider, verbose: true)
    }
case "dictwords":
    // langpack dictwords <out>: dictionary words whose end reads as a particle (en.dict)
    // The pack's tails first: a dictionary word ending in any of them is never split.
    let packFolder = URL(fileURLWithPath: arguments[2]).deletingLastPathComponent()
    if let tails = try? String(contentsOf: packFolder.appendingPathComponent("tails.tsv"), encoding: .utf8) {
        JosaSplitter.useTails(parsing: tails)
    }
    let words = try String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)
        .split(separator: "\n").map { $0.lowercased() }
    let kept = Set(words.filter { word in
        word.count >= 2 && word.allSatisfy { $0.isASCII && $0.isLetter } && !JosaSplitter.candidates(typed: word).isEmpty
    }).sorted()
    try (kept.joined(separator: "\n") + "\n").write(toFile: arguments[2], atomically: true, encoding: .utf8)
    print("\(kept.count) words → \(arguments[2])")
case "early":
    try Early.main(arguments: arguments)
case "parity":
    try Parity.main(arguments: arguments)
case "score":
    try Score.main(arguments: arguments)
case "gen":
    try Generate.main(arguments: arguments)
case "trace":
    try Simulation.trace(arguments: arguments)
case "simulate":
    try Simulation.main(arguments: arguments)
case "typos":
    try Typos.main(arguments: arguments)
case "mixed":
    try Mixed.main(arguments: arguments)
case "replay":
    try Replay.main(arguments: arguments)
case "collisions":
    try Collisions.main(arguments: arguments)
case "review":
    try Review.main(arguments: arguments)
case "judge":
    try Judge.main(arguments: arguments)
case "layouts":
    try Layouts.main(arguments: arguments)
case "slip":
    // langpack slip <pack> words…  — the Korean word each is one slip from, if any.
    let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
    for word in arguments.dropFirst(3) { print("  \(word) → \(decider.koreanSlip(of: word) ?? "-")") }
case "count":
    // langpack count <pack> words…  — how common each is in each list, as the rules see it.
    let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
    for word in arguments.dropFirst(3) {
        print("  \(word)  en \(decider.englishWords.count(word.lowercased()))  ko \(decider.koreanCount(word))")
    }
case "trace":
    // langpack trace <pack> korean|english keys…  — the session's notes and conversions, key by key ("_" is a space).
    let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
    var session = TypingSession(decider: decider)
    session.switchWhileTyping = true
    var mode: InputMode = arguments[3] == "korean" ? .korean : .english
    var now = 0.0
    for character in arguments.dropFirst(4).joined(separator: "_") {
        now += 0.12
        let key: TypingSession.Key = character == "_" ? .boundary(" ") : .letter(character)
        let effects = session.key(key, screen: mode, inTerminal: true, at: now)
        if let note = effects.note { print("  단어 \(note.word) [\(note.reason)] → \(note.result)") }
        if let conversion = effects.conversion, let choice = conversion.choices.first {
            print("  변환 \(conversion.kind) \(choice.plan.expectedOnScreen) → \(choice.plan.insert)")
            if conversion.kind == .automatic { session.dropWord() }
            mode = choice.plan.target
            _ = session.finished(conversion, carried: choice)
        }
    }
    print("  줄: \(session.line.text)")
case "try":
    // langpack try <pack> english|korean [--after-korean] words…  — verdicts for a typed
    // sentence, word by word; --after-korean starts it as if a Korean word came before.
    let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
    let screen: InputMode = arguments[3] == "korean" ? .korean : .english
    let afterKorean = arguments.count > 4 && arguments[4] == "--after-korean"
    var previousKorean: Bool? = afterKorean ? true : nil
    var output: [String] = []
    for raw in arguments.dropFirst(afterKorean ? 5 : 4) {
        var word = raw
        var trailing = " "
        if let last = word.last, ",!?".contains(last) { trailing = String(last) + " "; word.removeLast() }
        let verdict = decider.verdict(word: word, trailing: trailing, screen: screen, previousWasKorean: previousKorean)
        let shown = verdict.plan.map { plan -> String in
            let onScreen = screen == .english ? word : TwoSetKorean.compose(KeyStroke.keys(typed: word) ?? [])
            let kept = String((onScreen + trailing).dropLast(plan.deleteCount))
            return kept + plan.insert
        } ?? (screen == .english ? word + trailing : TwoSetKorean.compose(KeyStroke.keys(typed: word) ?? []) + trailing)
        output.append(shown)
        print("  \(word) → \(shown.trimmingCharacters(in: .whitespaces))  [\(verdict.reason.rawValue) \(String(format: "%.2f", verdict.margin))]")
        previousKorean = verdict.plan.map { $0.target == .korean } ?? (screen == .korean)
    }
    print(output.joined())
default:
    print("usage: langpack build <raw> <out> [--holdout] | langpack eval <pack> <raw> [--grid]")
}
