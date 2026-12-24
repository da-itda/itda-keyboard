import Foundation
import KeyboardItdaEngine

/// Fixes by hand work at once; once a day, after four in the morning and while the Mac is
/// not being typed on, the day's fixes are gone over and only what was meant is kept
/// (`DailyReview`, docs/PLAN.md 2026-12-24). A day the Mac was off is caught up on next time.
///
/// On this Mac only, next to learned.json: `fixes.jsonl` (each fix: its keys, what it became,
/// where, and what came of it; never a sentence), `review.json` (what is learned for good, and
/// words waiting or tried out) and `reviews.jsonl` (counts per day, no words). Reviewed
/// fixes go after seven days.
@MainActor
final class DailyLearning {
    private struct Line: Codable {
        var t: Double
        var keys: String
        var form: String
        var place: String
        /// kept, takenBack or erased for a fix; `seen` for a watched word typed and left so.
        var outcome: String
    }

    private struct Stored: Codable {
        struct Trial: Codable { var form: String, since: Int }
        /// The last day gone over, in days since 1970.
        var reviewed: Int
        var everywhere: [String: String] = [:]
        var here: [String: [String: String]] = [:]
        var waiting: [String: String] = [:]
        var trials: [String: Trial] = [:]
    }

    private let folder: URL
    private var fixesFile: URL { folder.appendingPathComponent("fixes.jsonl") }
    private var stateFile: URL { folder.appendingPathComponent("review.json") }
    private var summaryFile: URL { folder.appendingPathComponent("reviews.jsonl") }
    private let clock: () -> Date

    private(set) var book: DailyReview.Book
    private var reviewed: Int
    private var tracker = FixTracker()
    /// Keys fixed since the last review, whose later use tells about them.
    private var watched: Set<String> = []

    /// - Parameter learned: what works now: at first all of it is taken as learned for good.
    init(learned: DailyReview.Lessons, folder: URL = LearnedWords.file.deletingLastPathComponent(), clock: @escaping () -> Date = Date.init) {
        self.folder = folder
        self.clock = clock
        let stateFile = folder.appendingPathComponent("review.json")
        if let data = try? Data(contentsOf: stateFile), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            func forms(_ names: [String: String]) -> [String: DailyReview.Form] { names.compactMapValues(DailyReview.Form.init(name:)) }
            book = .init(kept: .init(everywhere: forms(stored.everywhere), here: stored.here.mapValues(forms)))
            book.waiting = forms(stored.waiting)
            for (keys, trial) in stored.trials {
                if let form = DailyReview.Form(name: trial.form) { book.trials[keys] = (form, trial.since) }
            }
            reviewed = stored.reviewed
        } else {
            book = .init(kept: learned)
            reviewed = Self.day(clock()) - 1
            save()
        }
        watched = Set(lines().filter { Self.day($0.t) > reviewed && $0.outcome != "seen" }.map(\.keys))
    }

    /// The day a moment belongs to: a day runs from four in the morning, local time.
    static func day(_ date: Date) -> Int {
        let local = date.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: date))
        return Int(((local - 4 * 3600) / 86400).rounded(.down))
    }
    private static func day(_ t: Double) -> Int { day(Date(timeIntervalSince1970: t)) }

    // MARK: What happens to a fix

    private var now: Double { clock().timeIntervalSince1970 }

    func pressed(_ press: FixTracker.Press, app: String, place: String) {
        write(tracker.pressed(press, app: app, place: place, at: now))
    }
    func backspace(app: String) { write(tracker.backspace(app: app, at: now)) }
    func lineEnded(app: String) { write(tracker.lineEnded(app: app, at: now)) }
    func finish() { write(tracker.finish()) }

    func word(_ note: TypingSession.Note, app: String, place: String) {
        let keys = note.word.lowercased()
        write(tracker.word(keys, setByPerson: note.reason == "스위치로 정함", app: app, at: now))
        guard watched.contains(keys) || book.trials[keys] != nil,
              let form = DailyReview.Form(shown: note.result.trimmingCharacters(in: .whitespaces)) else { return }
        append([Line(t: now, keys: keys, form: form.name, place: place, outcome: "seen")])
    }

    private func write(_ settled: [FixTracker.Settled]) {
        guard !settled.isEmpty else { return }
        for one in settled {
            watched.insert(one.fix.keys)
            DevTypingLog.write("고침 결과", ["keys": one.fix.keys, "form": one.fix.form.name, "outcome": one.fix.outcome.rawValue])
        }
        append(settled.map { Line(t: $0.at, keys: $0.fix.keys, form: $0.fix.form.name, place: $0.fix.place, outcome: $0.fix.outcome.rawValue) })
    }

    /// Words fixed once and not learned yet, for the session: another fix learns them.
    var fixedOnce: [String: Int] {
        var once = book.waiting.mapValues { _ in 1 }
        for line in lines() where Self.day(line.t) > reviewed && line.outcome == DailyReview.Outcome.kept.rawValue {
            once[line.keys, default: 0] += 1
        }
        return once
    }

    // MARK: The review

    /// Whether a day's fixes are waiting to be gone over.
    var isDue: Bool { reviewed < Self.day(clock()) - 1 }

    /// Goes over every day not reviewed yet, oldest first; the lessons that work from now on.
    func review(live: DailyReview.Lessons, decider: Decider, collisions: Set<String>) -> DailyReview.Lessons {
        finish()
        var live = live
        let today = Self.day(clock())
        let rules = DailyReview(decider: decider, collisions: collisions)
        let all = lines()
        let days = Dictionary(grouping: all.filter { Self.day($0.t) > reviewed && Self.day($0.t) < today }) { Self.day($0.t) }
        // The last full day even with nothing in it, so trials run out.
        for day in Set(days.keys).union([today - 1]).sorted() {
            let recorded = days[day] ?? []
            var fixes: [DailyReview.Fix] = [], seen: [DailyReview.Seen] = []
            for line in recorded {
                guard let form = DailyReview.Form(name: line.form) else { continue }
                if let outcome = DailyReview.Outcome(rawValue: line.outcome) {
                    fixes.append(.init(keys: line.keys, form: form, place: line.place, outcome: outcome))
                } else {
                    seen.append(.init(keys: line.keys, form: form, place: line.place))
                }
            }
            let verdicts = rules.review(fixes, seen: seen, day: day, live: &live, book: &book)
            summarize(day: day, fixes: fixes.count, verdicts: verdicts)
        }
        reviewed = today - 1
        save()
        watched = Set(all.filter { Self.day($0.t) > reviewed && $0.outcome != "seen" }.map(\.keys))
        rewrite(all.filter { Self.day($0.t) > today - 7 })
        return live
    }

    private func summarize(day: Int, fixes: Int, verdicts: [DailyReview.Verdict]) {
        guard fixes > 0 || !verdicts.isEmpty else { return }
        let counts = Dictionary(grouping: verdicts, by: \.reason.rawValue).mapValues(\.count)
        let date = ISO8601DateFormatter.string(from: Date(timeIntervalSince1970: Double(day) * 86400), timeZone: .gmt, formatOptions: .withFullDate)
        let summary: [String: Any] = ["day": date, "fixes": fixes, "reasons": counts]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: .sortedKeys) {
            add(data + Data("\n".utf8), to: summaryFile)
        }
        DevTypingLog.write("하루 정리", ["day": date, "fixes": fixes, "verdicts": verdicts.map { "\($0.keys): \($0.reason.rawValue)" }])
    }

    // MARK: Forgetting

    func forget(_ keys: String) {
        finish()
        book.forget(keys)
        watched.remove(keys)
        save()
        rewrite(lines().filter { $0.keys != keys })
    }

    func clear() {
        tracker = FixTracker()
        book = .init(kept: .init())
        watched = []
        save()
        try? FileManager.default.removeItem(at: fixesFile)
        try? FileManager.default.removeItem(at: summaryFile)
    }

    // MARK: Files

    private func save() {
        var stored = Stored(reviewed: reviewed)
        stored.everywhere = book.kept.everywhere.mapValues(\.name)
        stored.here = book.kept.here.mapValues { $0.mapValues(\.name) }
        stored.waiting = book.waiting.mapValues(\.name)
        stored.trials = book.trials.mapValues { .init(form: $0.form.name, since: $0.since) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(stored).write(to: stateFile, options: .atomic)
        keepPrivate(stateFile)
    }

    private func lines() -> [Line] {
        guard let data = try? Data(contentsOf: fixesFile) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Line.self, from: $0) }
    }

    private func append(_ lines: [Line]) {
        let data = lines.compactMap { try? JSONEncoder().encode($0) }.reduce(into: Data()) { $0 += $1 + Data("\n".utf8) }
        add(data, to: fixesFile)
    }

    private func rewrite(_ lines: [Line]) {
        guard !lines.isEmpty else { return (try? FileManager.default.removeItem(at: fixesFile)) ?? () }
        let data = lines.compactMap { try? JSONEncoder().encode($0) }.reduce(into: Data()) { $0 += $1 + Data("\n".utf8) }
        try? data.write(to: fixesFile, options: .atomic)
        keepPrivate(fixesFile)
    }

    private func add(_ data: Data, to file: URL) {
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file)
            keepPrivate(file)
        }
    }

    /// Readable by this account only, as the words in it are the person's.
    private func keepPrivate(_ file: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

#if DEBUG
extension DailyLearning {
    /// Days of fixes in a folder of its own, with the app started again between them: what a
    /// test of the engine alone does not see (files, dates, a day missed).
    static func check() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("itda-daily-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let decider = try? LanguagePack.load() else { return print("언어팩 없음") }
        let collisions = LanguagePack.collisionKeys()
        var failed = 0
        func expect(_ right: Bool, _ what: String) {
            print(right ? "✓" : "✗", what)
            if !right { failed += 1 }
        }
        let english = DailyReview.Form.language(.english), korean = DailyReview.Form.language(.korean)
        // Noon, some day; each step moves the clock.
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: now)!
        let start = now
        func later(days: Int, hour: Int) {
            now = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: start.addingTimeInterval(Double(days) * 86400))!
        }
        func launch(_ live: DailyReview.Lessons) -> DailyLearning { DailyLearning(learned: live, folder: folder, clock: { now }) }
        func fix(_ daily: DailyLearning, _ keys: String, _ form: DailyReview.Form, from: DailyReview.Form) {
            daily.pressed(.init(keys: keys, from: from, form: form, length: keys.count), app: "a", place: "a|text")
        }

        var live = DailyReview.Lessons(everywhere: ["old": english])
        var daily = launch(live)
        expect(!daily.isDue, "처음 켠 날은 정리할 것이 없음")
        fix(daily, "figma", english, from: korean)
        daily.lineEnded(app: "a")
        fix(daily, "wlrma", english, from: korean)
        daily.lineEnded(app: "a")
        fix(daily, "zzqx", english, from: korean)
        daily.lineEnded(app: "a")
        fix(daily, "restart", english, from: korean)
        fix(daily, "restart", korean, from: english)
        daily.finish()
        for keys in ["figma", "wlrma", "zzqx", "added"] { live.everywhere[keys] = english }

        daily = launch(live)
        later(days: 1, hour: 2)
        expect(!daily.isDue, "새벽 2시는 아직 그날")
        later(days: 1, hour: 5)
        expect(daily.isDue, "새벽 4시가 지나면 정리할 차례")
        live = daily.review(live: live, decider: decider, collisions: collisions)
        expect(live.everywhere == ["old": english, "figma": english, "zzqx": english, "added": english],
               "실수(wlrma)만 빠지고 나머지는 남음: \(live.everywhere.keys.sorted())")
        expect(daily.book.trials.keys.sorted() == ["zzqx"], "모르는 말은 임시")
        expect(!daily.isDue, "하루에 한 번만")

        daily = launch(live)
        expect(daily.book.kept.everywhere.keys.sorted() == ["added", "figma", "old"], "다시 켜도 기억함")
        later(days: 9, hour: 12)
        expect(daily.isDue, "며칠 꺼져 있었으면 켤 때 정리")
        live = daily.review(live: live, decider: decider, collisions: collisions)
        expect(live.everywhere["zzqx"] == english, "14일 안에는 임시가 계속 동작")
        expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("fixes.jsonl").path), "7일 지난 고침 기록은 지워짐")
        later(days: 17, hour: 12)
        live = daily.review(live: live, decider: decider, collisions: collisions)
        expect(live.everywhere["zzqx"] == nil, "다시 안 쓴 임시 말은 버림")
        daily.forget("figma")
        live.forget("figma")
        daily = launch(live)
        expect(daily.book.kept.everywhere["figma"] == nil, "설정에서 지운 단어는 돌아오지 않음")
        let summary = (try? String(contentsOf: folder.appendingPathComponent("reviews.jsonl"), encoding: .utf8)) ?? ""
        expect(summary.contains("\"fixes\":4") && !summary.contains("figma"), "요약에는 횟수만, 단어 없음")
        let mode = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("review.json").path)[.posixPermissions]) as? Int
        expect(mode == 0o600, "기록은 본인만 읽음")
        print(failed == 0 ? "모두 통과" : "\(failed)개 실패")
    }
}
#endif
