import Foundation
import KeyboardItdaEngine

/// `langpack mixed <pack>`: English (or another Latin word) with a Korean tail straight after
/// it, as Korean is written (cps가, commit했어요, deploy됐습니다, user들이), typed all in one
/// mode: what the engine makes of it at the space, and what the switch offers first, by the
/// structure of the tail (particle, copula, 하다, 되다, noun suffix), the mode and what came
/// before. Korean words ending in the same tails are the control: typed in English mode they
/// must come out Korean, typed right they must stay. See docs/mixed-words.md.
enum Mixed {
    static func main(arguments: [String]) throws {
        let packURL = URL(fileURLWithPath: arguments[2])
        let d = try loadDecider(packURL)
        func text(_ n: String) -> String { (try? String(contentsOf: packURL.appendingPathComponent(n), encoding: .utf8)) ?? "" }

        let dev = """
        api github commit deploy server docker slack notion claude cursor python react figma json css html npm build test merge push pull \
        branch release bug issue code review login token cache query model prompt agent ghostty orca windows mac iphone android chrome \
        safari google youtube terminal shell script backend frontend database table column index update upload download install setup \
        config file folder email password account admin user client browser app web site link page image video audio speaker keyboard \
        mouse monitor laptop cloud linux ubuntu kotlin swift java rust golang node vercel firebase supabase openai gemini codex xcode \
        excel word powerpoint zoom teams discord telegram whatsapp instagram facebook twitter netflix spotify amazon coupang tesla \
        nvidia intel apple samsung microsoft
        """
        let acronyms = ["API", "PR", "CI", "UI", "UX", "URL", "PDF", "AWS", "SQL", "GPU", "CPU", "SSH", "DB", "AI", "MCP", "LLM"]
        var stems = dev.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        // General English words: every so often down the list, 3–9 letters.
        let general = text("en.words").split(separator: "\n").prefix(8000).map { String($0.split(separator: "\t")[0]) }
            .filter { $0.count >= 3 && $0.count <= 9 && $0.allSatisfy { $0.isASCII && $0.isLowercase } }
        stems += stride(from: 150, to: general.count, by: max(1, general.count / 150)).map { general[$0] }
        stems += acronyms
        stems = Array(NSOrderedSet(array: stems)) as! [String]

        let classes: [(String, [String])] = [
            ("조사", ["가", "이", "은", "는", "을", "를", "에", "에서", "의", "도", "로", "으로", "와", "과", "만", "랑", "한테", "까지", "부터", "처럼", "보다", "에는", "에서는", "으로는"]),
            ("이다", ["이다", "입니다", "이에요", "예요", "이야", "인데", "이고", "이면", "이라서", "였어요", "인가요", "이죠", "이라고"]),
            ("하다", ["해", "해요", "했다", "했어", "했어요", "했습니다", "합니다", "하고", "해서", "하면", "하는", "한", "할", "해야", "해줘", "해주세요", "했는데", "할게요"]),
            ("되다", ["돼", "돼요", "됐어요", "됐습니다", "되는", "된", "되면", "돼서"]),
            ("접사", ["들", "님", "적", "적인", "화", "용", "별", "상", "들이", "들을", "님이", "적으로", "용으로"]),
        ]

        func keys(_ korean: String) -> String { TwoSetKorean.decompose(korean)!.typedText }
        func shown(_ word: String, _ screen: InputMode) -> String {
            screen == .korean ? TwoSetKorean.compose(KeyStroke.keys(typed: word)!) : word
        }
        func applied(_ word: String, _ screen: InputMode, _ plan: ReplacementPlan?) -> String {
            let before = shown(word, screen) + " "
            guard let plan else { return before.trimmingCharacters(in: .whitespaces) }
            return (String(before.dropLast(plan.deleteCount)) + plan.insert).trimmingCharacters(in: .whitespaces)
        }

        struct Tally { var right = 0, flip = 0, kept = 0, other = 0; var misses: [String] = [] }
        var tallies: [String: Tally] = [:]
        let detail = CommandLine.arguments.contains("--detail")
        for (name, tails) in classes {
            for stem in stems {
                for tail in tails {
                    let word = stem + keys(tail), expected = stem + tail
                    for screen in [InputMode.english, .korean] {
                        for previous in [Bool?.some(true), nil] {
                            let verdict = d.verdict(word: word, trailing: " ", screen: screen, previousWasKorean: previous)
                            let result = applied(word, screen, verdict.plan)
                            let key = "\(name)\t\(screen == .korean ? "한글 상태" : "영문 상태")\t\(previous == nil ? "줄 처음" : "한국어 뒤")"
                            var t = tallies[key, default: Tally()]
                            if result == expected { t.right += 1 }
                            else if result == shown(word, screen) { t.kept += 1; if t.misses.count < 6 { t.misses.append("\(shown(word, screen))→그대로") } }
                            else if result == shown(word, screen == .korean ? .english : .korean) { t.flip += 1; if t.misses.count < 6 { t.misses.append("\(shown(word, screen))→\(result)") } }
                            else { t.other += 1; if t.misses.count < 6 { t.misses.append("\(shown(word, screen))→\(result)") } }
                            tallies[key] = t
                        }
                    }
                }
            }
        }
        print("구조\t친 상태\t앞\t맞음\t통째 반대로\t그대로\t다르게\t예")
        for key in tallies.keys.sorted() {
            let t = tallies[key]!; let n = Double(t.right + t.flip + t.kept + t.other)
            func p(_ x: Int) -> String { String(format: "%.0f%%", Double(x) / n * 100) }
            print("\(key)\t\(p(t.right))\t\(p(t.flip))\t\(p(t.kept))\t\(p(t.other))\t\(t.misses.prefix(detail ? 6 : 3).joined(separator: ", "))")
        }
        print("어간 \(stems.count)개 × 꼬리 \(classes.map(\.1.count).reduce(0, +))개")

        // The switch, pressed once on a token left as it was.
        var switchRight = [String: (Int, Int)]()
        for (name, tails) in classes {
            for stem in stems.prefix(120) {
                for tail in tails {
                    let word = stem + keys(tail), expected = stem + tail
                    for screen in [InputMode.english, .korean] {
                        var s = TypingSession(decider: d)
                        s.automatic = false; s.switchWhileTyping = false
                        var t = 0.0
                        for c in word { t += 0.1; _ = s.key(.letter(c), screen: screen, inTerminal: true, at: t) }
                        let conversion = s.switchPressed(at: t + 0.3, inTerminal: true) { nil }.conversion
                        let plan = conversion?.choices.first { $0.screen == screen }?.plan
                        let shownNow = shown(word, screen)
                        let result = plan.map { String(shownNow.dropLast($0.deleteCount)) + $0.insert }
                        let k = "\(name)\t\(screen == .korean ? "한글 상태" : "영문 상태")"
                        var (r, n) = switchRight[k, default: (0, 0)]
                        n += 1; if result == expected { r += 1 }
                        switchRight[k] = (r, n)
                    }
                }
            }
        }
        print("\n스위치 한 번에 맞음")
        for k in switchRight.keys.sorted() { let (r, n) = switchRight[k]!; print("\(k)\t\(String(format: "%.0f%%", Double(r) / Double(n) * 100))") }

        // Control: Korean words that end in these tails, typed in English mode (all Korean wanted) and
        // in Korean mode (left as they are).
        let allTails = Set(classes.flatMap(\.1))
        let koreanWords = text("ko.words").split(separator: "\n").prefix(60000).map { String($0.split(separator: "\t")[0]) }
            .filter { w in w.count >= 2 && allTails.contains(where: { w.hasSuffix($0) && w.count > $0.count }) && TwoSetKorean.decompose(w) != nil }
        let sample = stride(from: 0, to: koreanWords.count, by: max(1, koreanWords.count / 4000)).map { koreanWords[$0] }
        var wrongEnglish = 0, wrongKorean = 0, examples: [String] = []
        for w in sample {
            let k = keys(w)
            let inEnglish = applied(k, .english, d.verdict(word: k, trailing: " ", screen: .english, previousWasKorean: true).plan)
            if inEnglish != w { wrongEnglish += 1; if examples.count < 8 { examples.append("\(k)→\(inEnglish)") } }
            let inKorean = applied(k, .korean, d.verdict(word: k, trailing: " ", screen: .korean, previousWasKorean: true).plan)
            if inKorean != w { wrongKorean += 1; if examples.count < 12 { examples.append("\(w)→\(inKorean)") } }
        }
        print("\n대조군: 한국어 \(sample.count)개(꼬리로 끝나는 말)")
        print("영문 상태로 침 → 한국어로 못 고침 \(String(format: "%.1f%%", Double(wrongEnglish) / Double(sample.count) * 100))")
        print("한글 상태로 바르게 침 → 잘못 바꿈 \(String(format: "%.2f%%", Double(wrongKorean) / Double(sample.count) * 100))")
        print("예: \(examples.joined(separator: ", "))")

        // In a sentence, typed through the whole session as the app does (the switch while
        // typing on): 그건 cps가 맞아요 with every key in one mode, and with the modes right.
        print("\n문장 속(치는 중 전환 포함)")
        var inSentence: [String: (Int, Int)] = [:]
        var sentenceMisses: [String] = []
        for (name, tails) in classes {
            for stem in stems.prefix(60) {
                for tail in tails {
                    let sentence = "그건 \(stem)\(tail) 맞아요"
                    for policy in [Simulation.Policy.allKorean, .allEnglish, .correct] {
                        let outcome = Simulation.run(sentence, policy: policy, decider: d, terminal: false)
                        let k = "\(name)\t\(policy.rawValue)"
                        var (r, n) = inSentence[k, default: (0, 0)]
                        n += 1
                        if outcome.typed == sentence { r += 1 }
                        else if sentenceMisses.count < 12 { sentenceMisses.append("[\(policy.rawValue)] \(outcome.typed)") }
                        inSentence[k] = (r, n)
                    }
                }
            }
        }
        for k in inSentence.keys.sorted() { let (r, n) = inSentence[k]!; print("\(k)\t\(String(format: "%.0f%%", Double(r) / Double(n) * 100))") }
        print("예: \(sentenceMisses.joined(separator: " / "))")

        // Real words from text (Tools/langdata/mixed_tails.py --tokens): every English word
        // with a Korean tail seen in Korean GitHub issues and Wikipedia, as often as it was seen,
        // typed all in one mode inside Korean.
        if let index = arguments.firstIndex(of: "--real"),
           let rows = try? String(contentsOfFile: arguments[index + 1], encoding: .utf8) {
            var right: [String: (Double, Double)] = [:]
            var misses: [String: [(String, Double)]] = [:]
            for row in rows.split(separator: "\n").dropFirst() {
                let f = row.split(separator: "\t").map(String.init)
                guard f.count == 4, let count = Double(f[3]), f[0].allSatisfy({ $0.isASCII && $0.isLetter }),
                      let tailKeys = TwoSetKorean.decompose(f[1])?.typedText else { continue }
                let word = f[0] + tailKeys, expected = f[0] + f[1]
                for screen in [InputMode.english, .korean] {
                    let result = applied(word, screen, d.verdict(word: word, trailing: " ", screen: screen, previousWasKorean: true).plan)
                    let k = "\(f[2])\t\(screen == .korean ? "한글 상태" : "영문 상태")"
                    var (r, n) = right[k, default: (0, 0)]
                    n += count
                    if result == expected { r += count } else { misses[k, default: []].append(("\(shown(word, screen))→\(result)", count)) }
                    right[k] = (r, n)
                }
            }
            print("\n실제 글의 덩어리(빈도 가중)")
            for k in right.keys.sorted() {
                let (r, n) = right[k]!
                let top = (misses[k] ?? []).sorted { $0.1 > $1.1 }.prefix(5).map { "\($0.0)×\(Int($0.1))" }.joined(separator: ", ")
                print("\(k)\t\(String(format: "%.1f%%", r / n * 100))\t\(Int(n))\t\(top)")
            }
        }
    }
}
