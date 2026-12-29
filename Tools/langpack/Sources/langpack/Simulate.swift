import Foundation
import KeyboardItdaEngine

/// `langpack simulate <pack> <scenarios.tsv> [--verbose] [--policy name] [--app ax|terminal]`
///
/// Types each sentence of the scenario file the way a person would under several habits,
/// into a simulated text field, through the same TypingSession the app runs, and counts
/// what comes out right. A conversion is carried out as the app would: the screen check
/// picks the plan the field shows (an app that reports its text) or the input mode does
/// (a terminal), then the replacement and the switch happen.
///
/// What is left wrong is then gone back over: the caret is taken back to just after each
/// wrong word, the label is read, and the switch is pressed, as a person checking their
/// sentence would.
enum Simulation {
    /// How the person handles the input source.
    enum Policy: String, CaseIterable {
        /// Switches whenever the next key is meant in the other language.
        case correct = "바르게 전환"
        /// Never switches; started in English mode.
        case allEnglish = "전부 영문 상태"
        /// Never switches; started in Korean mode.
        case allKorean = "전부 한글 상태"
        /// Switches at the start of a word only, so `Slack에서` is typed all in English.
        case wordStart = "단어 첫머리에서만 전환"
        /// Switches to English for an English word but never back, trusting the app.
        case forgetBack = "영어로 바꾼 뒤 돌아오기 잊음"
    }

    /// The text field: committed text, the caret in it, and the keys of the syllables
    /// being composed in Korean mode, shown at the caret.
    struct Field {
        var text: [Character] = []
        var caret = 0
        var composing = ""
        var mode: InputMode

        var shown: String {
            String(text[..<caret]) + TypingSession.reading(composing, .korean) + String(text[caret...])
        }
        var beforeCaret: String { String(text[..<caret]) + TypingSession.reading(composing, .korean) }
        var afterCaret: String { String(text[caret...]) }

        mutating func commit() {
            guard !composing.isEmpty else { return }
            let reading = Array(TypingSession.reading(composing, .korean))
            text.insert(contentsOf: reading, at: caret)
            caret += reading.count
            composing = ""
        }

        mutating func type(_ character: Character) {
            if mode == .korean, character.isASCII, character.isLetter {
                composing.append(character)
            } else {
                commit()
                text.insert(character, at: caret)
                caret += 1
            }
        }

        mutating func left() {
            commit()
            if caret > 0 { caret -= 1 }
        }

        mutating func right() {
            commit()
            if caret < text.count { caret += 1 }
        }

        /// What a conversion does: commit, delete before the caret, type, switch.
        mutating func replace(_ plan: ReplacementPlan) {
            commit()
            let count = min(plan.deleteCount, caret)
            text.removeSubrange((caret - count)..<caret)
            caret -= count
            text.insert(contentsOf: Array(plan.insert), at: caret)
            caret += plan.insert.count
            mode = plan.target
        }
    }

    struct Scenario {
        let category: String
        let sentence: String
    }

    /// One sentence typed under one habit.
    struct Outcome {
        var typed: String
        var conversions = 0
        /// After going back over the wrong words with the label and the switch.
        var fixed: String
        /// Wrong words gone back to, and how many the label showed the meant word for.
        var checked = 0
        var labelRight = 0
        var labels: [String] = []
    }

    static func keys(of sentence: String) -> [(key: Character, meant: InputMode?)] {
        var result: [(Character, InputMode?)] = []
        for character in sentence {
            if let strokes = TwoSetKorean.decompose(String(character)), character.unicodeScalars.allSatisfy({ $0.value >= 0x1100 }) {
                for stroke in strokes { result.append((stroke.typed, .korean)) }
            } else if character.isASCII, character.isLetter {
                result.append((character, .english))
            } else {
                result.append((character, nil))
            }
        }
        return result
    }

    static func sessionKey(_ character: Character) -> TypingSession.Key {
        if character == " " || ",;:!?'\")]}".contains(character) { return .boundary(character) }
        if "([{".contains(character) { return .opener(character) }
        return .letter(character)
    }

    /// Types `sentence` and a closing space, then goes back over what is wrong.
    static func run(_ sentence: String, policy: Policy, decider: Decider, terminal: Bool, goBack: Bool = true,
                    trace: ((_ key: Character, _ field: Field, _ label: String?, _ converted: Bool) -> Void)? = nil) -> Outcome {
        var session = TypingSession(decider: decider)
        session.switchWhileTyping = ProcessInfo.processInfo.environment["SWITCH_WHILE_TYPING"] != "0"
        session.earlySwitch = ProcessInfo.processInfo.environment["EARLY_SWITCH"] != "0"
        let holdBoundary = ProcessInfo.processInfo.environment["HOLD_BOUNDARY"] != "0"
        var field = Field(mode: policy == .allEnglish ? .english : .korean)
        var now = 0.0
        var conversions = 0

        func perform(_ effects: TypingSession.Effects) {
            guard let conversion = effects.conversion else { return }
            // The screen check: an app shows which plan applies; a terminal does not.
            let before = field.beforeCaret
            let choice: TypingSession.Choice?
            if terminal {
                choice = conversion.knownScreen && conversion.choices.count == 1
                    ? conversion.choices.first
                    : conversion.choices.first { $0.screen == field.mode }
            } else {
                choice = conversion.choices.first { choice in
                    before.hasSuffix(choice.plan.expectedOnScreen)
                        || (choice.screen == .english && before.lowercased().hasSuffix(choice.plan.expectedOnScreen.lowercased()))
                }
            }
            if let choice {
                field.replace(choice.plan)
                // The input method composes these as the person's own keys would be.
                field.composing = conversion.composeKeys
                conversions += 1
                if conversion.kind == .automatic { session.dropWord() }
            }
            _ = session.finished(conversion, carried: choice)
        }

        func press(_ key: TypingSession.Key, _ character: Character?) {
            now += 0.12
            let conversionsBefore = conversions
            defer {
                if let character {
                    let label = session.preview(screen: field.mode, inTerminal: terminal)?.text
                    trace?(character, field, label, conversions > conversionsBefore)
                }
            }
            if let boundary = key.endsWord, holdBoundary {
                // The app holds the key that ended the word while the word is replaced.
                var effects = session.key(key, screen: field.mode, inTerminal: terminal, at: now)
                if let held = effects.conversion?.before(boundary: boundary) {
                    effects.conversion = held
                    perform(effects)
                    field.type(boundary)
                    return
                }
                field.type(boundary)
                return perform(effects)
            }
            if let character { field.type(character) }
            switch key {
            case .left: field.left()
            case .right: field.right()
            default: break
            }
            perform(session.key(key, screen: field.mode, inTerminal: terminal, at: now))
        }

        func switchTo(_ mode: InputMode) {
            guard field.mode != mode else { return }
            let previous = field.mode
            field.commit()
            field.mode = mode
            perform(session.sourceSwitched(from: previous))
        }

        let keys = keys(of: sentence + " ")
        var wordStart = true
        for (character, meant) in keys {
            if let meant {
                switch policy {
                case .correct: switchTo(meant)
                case .wordStart: if wordStart { switchTo(meant) }
                case .forgetBack: if meant == .english { switchTo(.english) }
                case .allEnglish, .allKorean: break
                }
                wordStart = false
            }
            if character == " " { wordStart = true }
            press(sessionKey(character), character)
        }
        field.commit()
        var outcome = Outcome(typed: field.shown.trimmingCharacters(in: .whitespaces), conversions: conversions, fixed: "")
        guard goBack else { return outcome }

        // Going back over each wrong word, from the last: caret to just after it, read
        // the label, press the switch. A word here is a run of letters, Hangul or English,
        // as a person sees one: `홴ㅅ쇼(claude` is two.
        func segments(_ text: String) -> [(text: String, end: Int)] {
            var result: [(String, Int)] = []
            var current = ""
            for (offset, character) in text.enumerated() {
                if character.isLetter {
                    current.append(character)
                } else {
                    if !current.isEmpty { result.append((current, offset)) }
                    current = ""
                }
            }
            if !current.isEmpty { result.append((current, text.count)) }
            return result
        }
        let meantSegments = segments(sentence)
        var index = meantSegments.count - 1
        while index >= 0 {
            let shownSegments = segments(field.shown)
            guard shownSegments.count == meantSegments.count else { break }
            if shownSegments[index].text != meantSegments[index].text {
                field.commit()
                let target = shownSegments[index].end
                while field.caret > target { press(.left, nil) }
                while field.caret < target { press(.right, nil) }
                outcome.checked += 1
                let label = session.check(screenText: terminal ? nil : (field.beforeCaret, field.afterCaret),
                                          inTerminal: terminal)
                outcome.labels.append("\(shownSegments[index].text) → \(label?.text ?? "(없음)")")
                if label?.text == meantSegments[index].text {
                    now += 1
                    perform(session.switchPressed(at: now, inTerminal: terminal) { (field.beforeCaret, field.afterCaret) })
                    let after = segments(field.shown)
                    if after.count == meantSegments.count, after[index].text == meantSegments[index].text {
                        outcome.labelRight += 1
                    }
                }
            }
            index -= 1
        }
        outcome.fixed = field.shown.trimmingCharacters(in: .whitespaces)
        return outcome
    }

    /// `langpack trace <pack> <sentence> [--from ko|en]`: what the field, the input source and
    /// the label show after each key when the person never switches, as JSON lines. The
    /// README's demo is drawn from it (docs/readme-demo).
    static func trace(arguments: [String]) throws {
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        let korean = arguments.contains("--from") && arguments.last == "ko"
        var untouched = Field(mode: korean ? .korean : .english)  // the same keys without the app
        _ = run(arguments[3], policy: korean ? .allKorean : .allEnglish, decider: decider, terminal: false, goBack: false) { key, field, label, converted in
            untouched.type(key)
            let step: [String: Any] = ["key": String(key), "without": untouched.shown, "shown": field.shown, "mode": field.mode == .korean ? "ko" : "en",
                                       "label": label ?? "", "converted": converted]
            if let data = try? JSONSerialization.data(withJSONObject: step, options: [.sortedKeys]) {
                print(String(decoding: data, as: UTF8.self))
            }
        }
    }

    static func main(arguments: [String]) throws {
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        let scenarios = try String(contentsOfFile: arguments[3], encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && $0.contains("\t") }
            .map { line -> Scenario in
                let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
                return Scenario(category: parts[0], sentence: parts[1])
            }
        let verbose = arguments.contains("--verbose")
        let onlyPolicy = arguments.firstIndex(of: "--policy").map { arguments[$0 + 1] }
        let apps = arguments.firstIndex(of: "--app").map { [arguments[$0 + 1] == "terminal"] } ?? [false, true]
        print("문장 \(scenarios.count)개")
        for terminal in apps {
            print("\n== \(terminal ? "터미널 (화면 확인 없음, 줄을 키로 따라감)" : "일반 앱 (화면 확인)")")
            for policy in Policy.allCases where onlyPolicy == nil || policy.rawValue.contains(onlyPolicy!) {
                var right = 0, fixedRight = 0, words = 0, wordsRight = 0, conversions = 0, checked = 0, labelRight = 0
                var byCategory: [String: (right: Int, total: Int)] = [:]
                var misses: [String] = []
                for scenario in scenarios {
                    let outcome = run(scenario.sentence, policy: policy, decider: decider, terminal: terminal)
                    let ok = outcome.typed == scenario.sentence
                    if ok { right += 1 }
                    if outcome.fixed == scenario.sentence { fixedRight += 1 }
                    conversions += outcome.conversions
                    checked += outcome.checked
                    labelRight += outcome.labelRight
                    byCategory[scenario.category, default: (0, 0)].total += 1
                    if ok { byCategory[scenario.category, default: (0, 0)].right += 1 }
                    let meant = scenario.sentence.split(separator: " ")
                    let got = outcome.typed.split(separator: " ")
                    words += meant.count
                    if meant.count == got.count { wordsRight += zip(meant, got).filter { $0 == $1 }.count }
                    if !ok {
                        misses.append("[\(scenario.category)] \(scenario.sentence)\n      → \(outcome.typed)"
                                      + (outcome.fixed != outcome.typed ? "\n      ⌘ \(outcome.fixed)" : "")
                                      + (verbose && !outcome.labels.isEmpty ? "\n      말풍선: \(outcome.labels.joined(separator: ", "))" : ""))
                    }
                }
                let n = Double(scenarios.count)
                print(String(format: "%@: 문장 %.1f%%, 단어 %.1f%%, 변환 %d번 | 되돌아가 ⌘ 뒤 문장 %.1f%% (말풍선 %d개 중 맞게 고침 %d)",
                             policy.rawValue, Double(right) / n * 100, Double(wordsRight) / Double(max(words, 1)) * 100,
                             conversions, Double(fixedRight) / n * 100, checked, labelRight))
                let categories = byCategory.sorted { $0.key < $1.key }
                    .map { "\($0.key) \($0.value.right)/\($0.value.total)" }.joined(separator: ", ")
                print("   분류별: \(categories)")
                if verbose {
                    for miss in misses.prefix(40) { print("   - \(miss)") }
                }
            }
        }
    }
}
