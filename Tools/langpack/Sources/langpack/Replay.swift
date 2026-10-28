import Foundation
import KeyboardItdaEngine

/// `langpack replay <pack> <typing-dev.jsonl> [--programs names.txt] [--from HH:MM] [--skip HH:MM-HH:MM]…`
///
/// The person's own words from the development typing log, judged again by the engine as
/// it is now: every word whose outcome changed, then every word the engine converts now,
/// so a change can be checked against real typing (spec 13: the log is a development aid).
enum Replay {
    static func main(arguments: [String]) throws {
        var decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        if let index = arguments.firstIndex(of: "--programs") {
            let names = try String(contentsOfFile: arguments[index + 1], encoding: .utf8).split(separator: "\n").map(String.init)
            decider.fix(names)
        }
        // Time ranges (UTC, HH:MM-HH:MM) to leave out: the probe typing, not the person.
        var skips: [(String, String)] = []
        for (index, argument) in arguments.enumerated() where argument == "--skip" {
            let range = arguments[index + 1].split(separator: "-").map(String.init)
            skips.append((range[0], range[1]))
        }
        let text = try String(contentsOfFile: arguments[3], encoding: .utf8)
        var changed: [String] = [], convertedNow: [String] = [], switchedWhileTyping: [String] = []
        var earlyAgreed = 0, earlyDisagreed: [String] = []
        var total = 0
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  event["event"] as? String == "단어",
                  let keys = event["keys"] as? String, let trailing = event["trailing"] as? String,
                  let screenText = event["screen"] as? String, let time = event["t"] as? String
            else { continue }
            let clock = String(time.dropFirst(11).prefix(5))
            if skips.contains(where: { clock >= $0.0 && clock <= $0.1 }) { continue }
            // Words decided by what the switch taught then are the person's, not the engine's.
            if (event["reason"] as? String)?.contains("학습") == true || (event["reason"] as? String)?.contains("고치") == true {
                continue
            }
            total += 1
            let screen: InputMode = screenText == "한" ? .korean : .english
            let previous: Bool? = switch event["previous"] as? String {
            case "한": true
            case "영": false
            default: nil
            }
            let terminal = event["terminal"] as? Bool ?? false
            let verdict = decider.verdict(word: keys, trailing: trailing, screen: screen, previousWasKorean: previous,
                                          inTerminal: terminal)
            let shown = TypingSession.reading(keys, screen)
            let result = verdict.plan.map { String((shown + trailing).dropLast($0.deleteCount)) + $0.insert } ?? shown + trailing
            let then = event["result"] as? String ?? ""
            let row = "\(clock) \(screenText) \(keys)\(trailing == " " ? "" : trailing)  →  \(result.trimmingCharacters(in: .whitespaces))"
                + "  [\(verdict.reason.rawValue) \(String(format: "%.2f", verdict.margin)), 이전 \(event["previous"] as? String ?? "?")]"
            if result != then { changed.append(row + "  (그때 \(then.trimmingCharacters(in: .whitespaces)))") }
            if verdict.plan != nil { convertedNow.append(row) }
            // Switched from its first keys by the odds: agrees with the space then, or not.
            if let at = (decider.thresholds.earlyFrom...decider.thresholds.earlyUntil).first(where: { length in
                length <= keys.count && decider.earlyOtherLanguage(word: String(keys.prefix(length)), screen: screen)
            }) {
                let other = TypingSession.reading(keys, screen == .korean ? .english : .korean)
                let thenText = then.trimmingCharacters(in: .whitespaces)
                let row = "\(clock) \(screenText) \(TypingSession.reading(String(keys.prefix(at)), screen))(\(keys.prefix(at))) → \(other)  (그때 \(thenText))"
                if thenText.lowercased().hasPrefix(other.lowercased()) {
                    earlyAgreed += 1
                } else {
                    earlyDisagreed.append(row)
                }
            }
            // Switched while typed, now: at which key, and what the word became then.
            var run = 0
            for length in stride(from: 1, through: keys.count, by: 1) {
                let prefix = String(keys.prefix(length))
                guard prefix.allSatisfy({ $0.isASCII && $0.isLetter }) else { break }
                run = decider.surelyOtherLanguage(word: prefix, screen: screen, previousWasKorean: previous,
                                                  inTerminal: terminal) ? run + 1 : 0
                if run >= decider.thresholds.switchRun {
                    switchedWhileTyping.append("\(clock) \(screenText) \(TypingSession.reading(prefix, screen))(\(prefix)) 에서 바꿈  ← \(shown)  (그때 \(then.trimmingCharacters(in: .whitespaces)))")
                    break
                }
            }
        }
        print("단어 \(total)개 (학습·고치는 중 제외)")
        print("-- 그때와 달라진 것 \(changed.count)")
        changed.forEach { print("   " + $0) }
        print("-- 처음 2~4키로 바꾸는 것: 그때 띄어쓰기 결과와 같음 \(earlyAgreed), 다름 \(earlyDisagreed.count)")
        earlyDisagreed.forEach { print("   " + $0) }
        print("-- 치는 중에 바꾸는 것 \(switchedWhileTyping.count)")
        switchedWhileTyping.forEach { print("   " + $0) }
        print("-- 지금 바꾸는 것 \(convertedNow.count)")
        convertedNow.forEach { print("   " + $0) }
    }
}
