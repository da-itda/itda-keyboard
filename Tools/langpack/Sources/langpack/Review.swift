import Foundation
import KeyboardItdaEngine

/// `langpack review <pack> <typing-dev.jsonl> [--from yyyy-MM-dd] [--mine file]`
///
/// The person's own fixes from the development typing log, reviewed day by day as the app
/// will (`DailyReview`), next to what was learned press by press at the time. The output
/// holds typed words: it stays on this Mac, out of the repository.
enum Review {
    static func main(arguments: [String]) throws {
        let decider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let list = try String(contentsOfFile: arguments[2] + "/collisions.tsv", encoding: .utf8)
        let collisions = Set(list.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { $0.split(separator: "\t").first.map(String.init) })
        let review = DailyReview(decider: decider, collisions: collisions)

        let iso = ISO8601DateFormatter()
        let dayName = DateFormatter()
        dayName.dateFormat = "yyyy-MM-dd"
        // A day runs from four in the morning.
        func day(_ date: Date) -> String { dayName.string(from: date.addingTimeInterval(-4 * 3600)) }

        var fixes: [String: [DailyReview.Fix]] = [:]
        var seen: [String: [DailyReview.Seen]] = [:]
        var taughtThen: [String: [(keys: String, meant: String)]] = [:]
        var place: [String: String] = [:]
        var tracker = FixTracker()
        var choices: [(String, String)] = []
        var before = "", partial = 0, unread = 0

        func settle(_ settled: [FixTracker.Settled]) {
            for one in settled { fixes[day(Date(timeIntervalSince1970: one.at)), default: []].append(one.fix) }
        }

        let wanted = ["\"스위치\"", "\"변환\"", "\"단어\"", "\"학습\"", "\"입력칸\"", "\"⌫\"", "\"⏎ 등\""]
        let log = try Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe)
        let marks = wanted.map { Data($0.utf8) }
        for line in log.split(separator: 0x0A) {
            guard marks.contains(where: { line.range(of: $0) != nil }),
                  let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let app = event["app"] as? String, let name = event["event"] as? String,
                  let at = (event["t"] as? String).flatMap(iso.date(from:)) else { continue }
            let time = at.timeIntervalSince1970
            settle(tracker.passed(app: app, at: time))
            switch name {
            case "입력칸":
                place[app] = event["field"] as? String
            case "편집":
                settle(event["key"] as? String == "⌫" ? tracker.backspace(app: app, at: time) : tracker.lineEnded(app: app, at: time))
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
                guard let keys = keys(of: shown), keys.count >= 2, let from = DailyReview.Form(shown: shown),
                      let form = DailyReview.Form(shown: into) else { unread += 1; continue }
                // Part of a word: what stands right before it is a letter.
                let head = before.hasSuffix(choice.0) ? String(before.dropLast(choice.0.count)) : before
                if head.last.map({ $0.isLetter || $0.isNumber }) == true { partial += 1; continue }
                settle(tracker.pressed(.init(keys: keys, from: from, form: form, length: into.count), app: app, place: place[app] ?? "\(app)|?", at: time))
            case "단어":
                guard let keys = event["keys"] as? String, let result = event["result"] as? String else { continue }
                let typed = keys.lowercased()
                settle(tracker.word(typed, setByPerson: event["reason"] as? String == "스위치로 정함", app: app, at: time))
                if let form = DailyReview.Form(shown: result.trimmingCharacters(in: .whitespaces)) {
                    seen[day(at), default: []].append(.init(keys: typed, form: form, place: place[app] ?? "\(app)|?"))
                }
            case "학습":
                if let keys = event["keys"] as? String, let meant = event["meant"] as? String {
                    taughtThen[day(at), default: []].append((keys, meant))
                }
            default: break
            }
        }
        settle(tracker.finish())

        var live = DailyReview.Lessons(), book = DailyReview.Book(kept: .init()), expired: [String] = []
        let from = value("--from") ?? ""
        var out = "day\tkeys\treading\tdecision\treason\tfixes\tlearned_then\n"
        var reasons: [DailyReview.Reason: Int] = [:], days = 0, pressed = 0, thenWords = 0, thenDropped = 0
        var allDays = Set(fixes.keys)
        allDays.formUnion(taughtThen.keys)
        allDays.formUnion(seen.keys)
        for day in allDays.sorted() {
            let number = Int((dayName.date(from: day)!.timeIntervalSince1970 / 86400).rounded())
            let today = fixes[day] ?? [], words = seen[day] ?? []
            let tried = book.trials
            let verdicts = review.review(today, seen: words, day: number, live: &live, book: &book)
            for (keys, trial) in tried where book.trials[keys] == nil && !verdicts.contains(where: { $0.keys == keys }) {
                expired.append(text(keys, trial.form))
            }
            let then = Set((taughtThen[day] ?? []).map(\.keys))
            if day >= from { days += 1; pressed += today.count; thenWords += then.count }
            for verdict in verdicts {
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
        print("정리로 남은 것: 어디서나 \(book.kept.everywhere.count), 자리별 \(book.kept.here.values.map(\.count).reduce(0, +)), 기다림 \(book.waiting.count), 임시 \(book.trials.count)")
        print("임시로 쓰다 \(DailyReview.trialDays)일 안에 다시 안 써서 버림 \(expired.count): \(expired.sorted().joined(separator: " "))")
        print("저장(어디서나): " + book.kept.everywhere.map { text($0.key, $0.value) }.sorted().joined(separator: " "))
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
}
