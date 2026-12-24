import Foundation
import KeyboardItdaEngine

/// `langpack review <pack> <typing-dev.jsonl> [--from yyyy-MM-dd] [--mine file]`
///
/// The person's own fixes from the development typing log, reviewed day by day as the app
/// will (`DailyReview`), next to what was learned press by press at the time. The output
/// holds typed words: it stays on this Mac, out of the repository.
enum Review {
    /// All presses of the switch on one word, with nothing typed between them.
    struct Run {
        let app: String, place: String, keys: String, shown: String
        var form: DailyReview.Form
        var length: Int
        var returned = false
        var backspaces = 0
        let at: Date
    }

    static func main(arguments: [String]) throws {
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let list = try String(contentsOfFile: arguments[2] + "/collisions.tsv", encoding: .utf8)
        let collisions = Set(list.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { $0.split(separator: "\t").first.map(String.init) })
        let review = DailyReview(decider: decider, collisions: collisions)
        let tried = 14  // days a word on no list is tried for

        let iso = ISO8601DateFormatter()
        let dayName = DateFormatter()
        dayName.dateFormat = "yyyy-MM-dd"
        // A day runs from four in the morning.
        func day(_ date: Date) -> String { dayName.string(from: date.addingTimeInterval(-4 * 3600)) }

        var fixes: [String: [DailyReview.Fix]] = [:]
        var used: [String: [String: Set<String>]] = [:]
        var taughtThen: [String: [(keys: String, meant: String)]] = [:]
        var place: [String: String] = [:]
        var converted: [String: [String: DailyReview.Form]] = [:]
        var run: Run?
        var choices: [(String, String)] = []
        var before = "", partial = 0, unread = 0

        func close(_ outcome: DailyReview.Outcome) {
            guard let done = run else { return }
            run = nil
            fixes[day(done.at), default: []].append(.init(keys: done.keys, form: done.form, place: done.place,
                                                          outcome: done.returned ? .takenBack : outcome))
        }

        let wanted = ["\"스위치\"", "\"변환\"", "\"단어\"", "\"학습\"", "\"입력칸\"", "\"⌫\"", "\"⏎ 등\""]
        let log = try Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe)
        let marks = wanted.map { Data($0.utf8) }
        for line in log.split(separator: 0x0A) {
            guard marks.contains(where: { line.range(of: $0) != nil }),
                  let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let app = event["app"] as? String, let name = event["event"] as? String,
                  let at = (event["t"] as? String).flatMap(iso.date(from:)) else { continue }
            // Left standing for a while, or the person went elsewhere: it was what they wanted.
            if let now = run, now.app != app || at.timeIntervalSince(now.at) > 120 { close(.kept) }
            switch name {
            case "입력칸":
                place[app] = event["field"] as? String
            case "편집":
                if event["key"] as? String == "⌫" {
                    run?.backspaces += 1
                    if let now = run, now.backspaces >= now.length { close(.erased) }
                } else { close(.kept) }
            case "스위치":
                choices = (event["choices"] as? [String] ?? []).compactMap {
                    let sides = $0.components(separatedBy: " → ")
                    return sides.count == 2 ? (sides[0], sides[1]) : nil
                }
                before = event["line"] as? String ?? ""
            case "변환":
                guard let kind = event["kind"] as? String, kind == "스위치" || kind == "되돌리기",
                      event["result"] as? String == "완료", let inserted = event["inserted"] as? String,
                      let choice = choices.first(where: { $0.1 == inserted }) else { continue }
                choices = []
                let shown = choice.0.trimmingCharacters(in: .whitespaces), into = inserted.trimmingCharacters(in: .whitespaces)
                if let now = run, now.backspaces == 0, let keys = keys(of: shown), keys == now.keys, let form = form(of: into) {
                    run?.form = form
                    run?.length = into.count
                    if into == now.shown { run?.returned = true }
                    continue
                }
                close(.kept)
                guard let keys = keys(of: shown), keys.count >= 2, let form = form(of: into) else { unread += 1; continue }
                // Part of a word: what stands right before it is a letter.
                let head = before.hasSuffix(choice.0) ? String(before.dropLast(choice.0.count)) : before
                if head.last.map({ $0.isLetter || $0.isNumber }) == true { partial += 1; continue }
                run = Run(app: app, place: place[app] ?? "\(app)|?", keys: keys, shown: shown, form: form, length: into.count, at: at)
            case "단어":
                guard let keys = event["keys"] as? String, let result = event["result"] as? String else { continue }
                let typed = keys.lowercased()
                if let now = run {
                    if typed == now.keys { continue }
                    // Switched partway, then typed on: the lesson was not about these keys.
                    if typed.hasPrefix(now.keys), event["reason"] as? String == "스위치로 정함" { run = nil; partial += 1; continue }
                    close(.kept)
                }
                if event["converted"] as? Bool == true, let form = form(of: result.trimmingCharacters(in: .whitespaces)) {
                    converted[day(at), default: [:]][typed] = form
                } else if event["converted"] as? Bool == false, let form = form(of: result.trimmingCharacters(in: .whitespaces)) {
                    let where_ = place[app] ?? "\(app)|?"
                    let mark = form == .language(.korean) ? "korean" : "english"
                    used[day(at), default: [:]][typed + "\t" + mark, default: []].insert(where_)
                }
            case "학습":
                if let keys = event["keys"] as? String, let meant = event["meant"] as? String {
                    taughtThen[day(at), default: []].append((keys, meant))
                }
            default: break
            }
        }
        close(.kept)

        var lessons = DailyReview.Lessons()
        var waiting: [String: DailyReview.Form] = [:]
        var trials: [String: (form: DailyReview.Form, since: Date)] = [:], expired: [String] = []
        let from = value("--from") ?? ""
        var out = "day\tkeys\treading\tdecision\treason\tfixes\tlearned_then\n"
        var reasons: [DailyReview.Reason: Int] = [:], days = 0, pressed = 0, thenWords = 0, thenDropped = 0
        var allDays = Set(fixes.keys)
        allDays.formUnion(taughtThen.keys)
        allDays.formUnion(converted.keys)
        for day in allDays.sorted() {
            let date = dayName.date(from: day)!
            for (keys, trial) in trials where date.timeIntervalSince(trial.since) > Double(tried) * 86400 {
                trials[keys] = nil
                expired.append(text(keys, trial.form))
            }
            let reused = Set(trials.filter { converted[day]?[$0.key] == $0.value.form }.keys)
            let today = fixes[day] ?? []
            var otherwise: [String: Set<String>] = [:]
            for fix in today {
                guard case .language(let meant) = fix.form else { continue }
                let other: InputMode = meant == .korean ? .english : .korean
                otherwise[fix.keys] = used[day]?[fix.keys + "\t" + other.name] ?? []
            }
            let verdicts = review.decide(today, lessons: lessons, waiting: waiting, trials: trials.mapValues(\.form),
                                         used: reused, usedOtherwise: otherwise)
            let then = Set((taughtThen[day] ?? []).map(\.keys))
            if day >= from { days += 1; pressed += today.count; thenWords += then.count }
            for verdict in verdicts {
                if verdict.decision != .leave || verdict.reason == .bothWays || verdict.reason == .takenBack {
                    waiting[verdict.keys] = nil
                    trials[verdict.keys] = nil
                }
                switch verdict.decision {
                case .everywhere(let form): lessons.everywhere[verdict.keys] = form
                case .onlyIn(let forms):
                    for (place, form) in forms { lessons.here[place, default: [:]][verdict.keys] = form }
                case .wait(let form): waiting[verdict.keys] = form
                case .trial(let form): trials[verdict.keys] = (form, date)
                case .leave: break
                }
                guard day >= from else { continue }
                reasons[verdict.reason, default: 0] += 1
                let leaves = verdict.decision == .leave && verdict.reason != .known
                if leaves, then.contains(verdict.keys) { thenDropped += 1 }
                let said: [String] = today.filter { $0.keys == verdict.keys }.map { fix in
                    let place = fix.place.split(separator: ".").last.map(String.init) ?? ""
                    return text(verdict.keys, fix.form) + "·" + fix.outcome.rawValue + "@" + place
                }
                let reading = TwoSetKorean.compose(KeyStroke.keys(typed: verdict.keys) ?? [])
                let row: [String] = [day, verdict.keys, reading, text(verdict.keys, verdict.decision), verdict.reason.rawValue,
                                     said.joined(separator: " "), then.contains(verdict.keys) ? "예" : ""]
                out += row.joined(separator: "\t") + "\n"
            }
        }
        if let file = value("--mine") { try out.write(toFile: file, atomically: true, encoding: .utf8) }
        print("날 \(days), 고침 \(pressed)번(이어 친 조각 등 뺀 것 전체 기간 \(partial), 못 읽음 \(unread))")
        for (reason, count) in reasons.sorted(by: { $0.value > $1.value }) { print("  \(count)\t\(reason.rawValue)") }
        print("그때 바로 배운 단어(날마다) \(thenWords), 그중 정리에서 버림 \(thenDropped)")
        print("정리로 남은 것: 어디서나 \(lessons.everywhere.count), 자리별 \(lessons.here.values.map(\.count).reduce(0, +)), 기다림 \(waiting.count), 임시 \(trials.count)")
        print("임시로 쓰다 \(tried)일 안에 다시 안 써서 버림 \(expired.count): \(expired.sorted().joined(separator: " "))")
        print("저장(어디서나): " + lessons.everywhere.map { text($0.key, $0.value) }.sorted().joined(separator: " "))
    }

    private static func text(_ keys: String, _ form: DailyReview.Form) -> String {
        let korean = { (keys: Substring) in TwoSetKorean.compose(KeyStroke.keys(typed: keys) ?? []) }
        return switch form {
        case .language(.korean): korean(keys[...])
        case .language(.english): keys
        case .mixed(let head): keys.prefix(head) + korean(keys.dropFirst(head))
        }
    }

    private static func text(_ keys: String, _ decision: DailyReview.Decision) -> String {
        switch decision {
        case .everywhere(let form): "저장 " + text(keys, form)
        case .onlyIn(let forms): "자리 " + forms.map { "\(text(keys, $0.value))@\($0.key.split(separator: ".").last ?? "")" }.sorted().joined(separator: " ")
        case .wait(let form): "기다림 " + text(keys, form)
        case .trial(let form): "임시 " + text(keys, form)
        case .leave: "그대로"
        }
    }

    /// The keys that typed what stood on screen; nil with anything but letters in it.
    private static func keys(of text: String) -> String? {
        var keys = ""
        for character in text {
            if character.isASCII, character.isLetter { keys.append(character) }
            else if let strokes = TwoSetKorean.decompose(String(character)) { keys += strokes.map(\.typed) }
            else { return nil }
        }
        return keys.isEmpty ? nil : keys.lowercased()
    }

    private static func form(of text: String) -> DailyReview.Form? {
        let head = text.prefix { $0.isASCII && $0.isLetter }
        let rest = text.dropFirst(head.count)
        if rest.isEmpty { return head.isEmpty ? nil : .language(.english) }
        guard TwoSetKorean.decompose(rest) != nil else { return nil }
        return head.isEmpty ? .language(.korean) : .mixed(headKeys: head.count)
    }
}
