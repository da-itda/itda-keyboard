import Foundation
import KeyboardItdaEngine

/// `langpack parity <pack> <examples.tsv> <scenarios.tsv> <out-dir> [--words n] [--sentences n]`
///
/// What this engine answers, written down for the Windows port (C#) to answer the same:
///
/// - `verdicts.tsv`: the verdict on words as typed in `langpack gen` examples (keys, mode,
///   word before), in an app, in a terminal and after a closing mark: reason, plan, margin.
/// - `prefixes.tsv`: the calls made while a word is typed, on its first 2–6 keys: the
///   first-keys odds and switch, "surely the other language", "cannot be this language",
///   "looks mistyped".
/// - `sessions.tsv`: sentences typed under the five habits, in an app and in a terminal,
///   through the whole session (`langpack simulate`): what came out, and after going back
///   with the switch.
///
/// The C# tests (windows/tests/KeyboardItda.Engine.Tests/ParityTests.cs) read these.
enum Parity {
    static func main(arguments: [String]) throws {
        func option(_ name: String) -> Int? { arguments.firstIndex(of: name).flatMap { Int(arguments[$0 + 1]) } }
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        let out = URL(fileURLWithPath: arguments[5])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let wordLimit = option("--words") ?? 12000
        let sentenceLimit = option("--sentences") ?? 200

        // Words as typed, each kind once.
        var seen = Set<String>()
        var words: [(keys: String, trailing: String, screen: InputMode, previous: Bool?)] = []
        for line in try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 12, f[6] == "0" else { continue }
            let trailing = f[7] == "SP" ? " " : f[7]
            let key = f[4] + "|" + trailing + "|" + f[5] + "|" + f[11]
            guard seen.insert(key).inserted else { continue }
            words.append((f[4], trailing, f[5] == "ko" ? .korean : .english, f[11] == "-" ? nil : f[11] == "ko"))
            if words.count >= wordLimit { break }
        }

        func previousText(_ previous: Bool?) -> String { previous.map { $0 ? "ko" : "en" } ?? "-" }
        func screenText(_ mode: InputMode) -> String { mode == .korean ? "ko" : "en" }

        var verdicts = "keys\ttrailing\tscreen\tprevious\tterminal\tafter_closing\treason\tconverts\tdelete\texpected\tinsert\ttarget\tmargin\n"
        var prefixes = "keys\tscreen\tprevious\tearly_odds\tearly\tsurely\tcannot\tmistyped\n"
        for (index, word) in words.enumerated() {
            // Every word in an app; a third also in a terminal and after a closing mark.
            var places: [(terminal: Bool, closing: Bool)] = [(false, false)]
            if index % 3 == 0 { places.append((true, false)) }
            if index % 3 == 1 { places.append((false, true)) }
            for place in places {
                let verdict = decider.verdict(word: word.keys, trailing: word.trailing, screen: word.screen,
                                              previousWasKorean: word.previous, inTerminal: place.terminal,
                                              afterClosing: place.closing)
                let plan = verdict.plan
                verdicts += [word.keys, word.trailing, screenText(word.screen), previousText(word.previous),
                             place.terminal ? "1" : "0", place.closing ? "1" : "0", verdict.reason.rawValue,
                             plan == nil ? "0" : "1", plan.map { String($0.deleteCount) } ?? "", plan?.expectedOnScreen ?? "",
                             plan?.insert ?? "", plan.map { screenText($0.target) } ?? "", String(format: "%.9f", verdict.margin)]
                    .joined(separator: "\t") + "\n"
            }
            guard index % 2 == 0, word.keys.count >= 2, word.keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
            for length in 2...min(6, word.keys.count) {
                let prefix = String(word.keys.prefix(length))
                prefixes += [prefix, screenText(word.screen), previousText(word.previous),
                             String(format: "%.9f", decider.earlyOdds(word: prefix, screen: word.screen)),
                             decider.earlyOtherLanguage(word: prefix, screen: word.screen) ? "1" : "0",
                             decider.surelyOtherLanguage(word: prefix, screen: word.screen, previousWasKorean: word.previous,
                                                         inTerminal: false) ? "1" : "0",
                             decider.cannotBeThisLanguage(word: prefix, screen: word.screen) ? "1" : "0",
                             decider.looksMistyped(word: prefix, screen: word.screen) ? "1" : "0"]
                    .joined(separator: "\t") + "\n"
            }
        }
        try verdicts.write(to: out.appendingPathComponent("verdicts.tsv"), atomically: true, encoding: .utf8)
        try prefixes.write(to: out.appendingPathComponent("prefixes.tsv"), atomically: true, encoding: .utf8)

        // Sentences through the whole session.
        let sentences = try String(contentsOfFile: arguments[4], encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && $0.contains("\t") }
            .map { String($0.split(separator: "\t", maxSplits: 1)[1]) }
            .prefix(sentenceLimit)
        var sessions = "sentence\tpolicy\tterminal\ttyped\tfixed\tconversions\n"
        for sentence in sentences {
            for terminal in [false, true] {
                for (index, policy) in Simulation.Policy.allCases.enumerated() {
                    let outcome = Simulation.run(sentence, policy: policy, decider: decider, terminal: terminal)
                    sessions += [sentence, String(index), terminal ? "1" : "0", outcome.typed, outcome.fixed,
                                 String(outcome.conversions)].joined(separator: "\t") + "\n"
                }
            }
        }
        try sessions.write(to: out.appendingPathComponent("sessions.tsv"), atomically: true, encoding: .utf8)
        print("단어 \(words.count)개(판정 \(verdicts.split(separator: "\n").count - 1)줄), 앞부분 \(prefixes.split(separator: "\n").count - 1)줄, 문장 \(sentences.count)개 × 5 습관 × 2 → \(out.path)")
    }
}
