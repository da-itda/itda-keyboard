import KeyboardItdaEngine
import Testing

@Suite("Daily review")
struct DailyReviewTests {
    typealias Fix = DailyReview.Fix
    let review = DailyReview(quality: { keys, form in
        switch keys {
        case "ship": .contested
        case "comfy": .unknown
        case "wlrma": form == .language(.english) ? .nonsense : .word
        default: .word
        }
    }, onlyHere: { keys, _ in keys.count <= 2 })
    let korean = DailyReview.Form.language(.korean), english = DailyReview.Form.language(.english)

    func fix(_ keys: String, _ form: DailyReview.Form, _ place: String = "a", _ outcome: DailyReview.Outcome = .kept) -> Fix {
        Fix(keys: keys, form: form, place: place, outcome: outcome)
    }
    func one(_ fixes: [Fix], lessons: DailyReview.Lessons = .init(), waiting: [String: DailyReview.Form] = [:],
             trials: [String: DailyReview.Form] = [:], usedOtherwise: [String: Set<String>] = [:]) -> DailyReview.Verdict {
        review.decide(fixes, lessons: lessons, waiting: waiting, trials: trials, usedOtherwise: usedOtherwise)[0]
    }

    @Test func aFixTypedOnFromIsKept() {
        #expect(one([fix("figma", english)]).decision == .everywhere(english))
        #expect(one([fix("cpsrk", .mixed(headKeys: 3))]).decision == .everywhere(.mixed(headKeys: 3)))
    }

    @Test func slipsTeachNothing() {
        #expect(one([fix("figma", english, "a", .takenBack)]).reason == .takenBack)
        #expect(one([fix("figma", english, "a", .erased)]).reason == .erased)
        #expect(one([fix("wlrma", english, "a", .takenBack), fix("wlrma", korean)]).decision == .everywhere(korean))
    }

    @Test func bothWaysInOnePlaceLeavesItAsItWas() {
        let lessons = DailyReview.Lessons(everywhere: ["sms": korean])
        let verdict = one([fix("sms", korean), fix("sms", english)], lessons: lessons)
        #expect(verdict.decision == .leave)
        #expect(verdict.reason == .bothWays)
    }

    @Test func eachPlaceKeepsItsOwn() {
        #expect(one([fix("alt", english, "terminal"), fix("alt", korean, "chat")]).decision
            == .onlyIn(["terminal": english, "chat": korean]))
        #expect(one([fix("alt", english, "terminal")], usedOtherwise: ["alt": ["chat"]]).decision == .onlyIn(["terminal": english]))
        // One place undecided, the other clear.
        #expect(one([fix("alt", english, "b"), fix("alt", english), fix("alt", korean)]).decision == .onlyIn(["b": english]))
    }

    @Test func aLessonIsReplacedOnTheSecondFixAgainstIt() {
        let lessons = DailyReview.Lessons(everywhere: ["alt": korean])
        #expect(one([fix("alt", english)], lessons: lessons).decision == .onlyIn(["a": english]))
        #expect(one([fix("alt", english), fix("alt", english)], lessons: lessons).decision == .everywhere(english))
        #expect(one([fix("alt", korean)], lessons: lessons).reason == .known)
    }

    @Test func shortWordsStayInTheirPlace() {
        #expect(one([fix("db", english), fix("db", english)]).decision == .onlyIn(["a": english]))
    }

    @Test func anUnsureWordWaitsForAnotherFix() {
        #expect(one([fix("ship", english)]).decision == .wait(english))
        #expect(one([fix("ship", english)], waiting: ["ship": english]).decision == .everywhere(english))
        #expect(one([fix("ship", english)], waiting: ["ship": korean]).decision == .wait(english))
        #expect(one([fix("ship", english), fix("ship", english)]).decision == .everywhere(english))
    }

    /// 지금 became wlrma three times by a switch pressed for the next word (2026-12-07, 12-09).
    @Test func aFixIntoNothingNeverCounts() {
        #expect(one([fix("wlrma", english), fix("wlrma", english)]).reason == .nonsense)
        #expect(one([fix("wlrma", english), fix("wlrma", korean)]).decision == .everywhere(korean))
    }

    @Test func aNewNameIsTriedUntilUsedAgain() {
        #expect(one([fix("comfy", english)]).decision == .trial(english))
        #expect(one([fix("comfy", english)], trials: ["comfy": english]).decision == .everywhere(english))
        let proven = review.decide([], lessons: .init(), trials: ["comfy": english, "pnae": english], used: ["comfy"])
        #expect(proven.map(\.keys) == ["comfy"])
        #expect(proven.first?.reason == .provenByUse)
    }

    @Test func theListsTellWordsFromSlips() {
        var korean = "", english = ""
        for (word, count) in [("지금", 1000), ("개", 1000), ("나", 1000), ("눈", 500)] { korean += "\(word)\t\(count)\n" }
        for (word, count) in [("api", 5000), ("figma", 900), ("ro", 9000), ("restart", 900)] { english += "\(word)\t\(count)\n" }
        let decider = Decider(korean: KeyModel(parsing: ""), english: KeyModel(parsing: ""),
                              koreanWords: Lexicon(parsing: korean), englishWords: Lexicon(parsing: english))
        let review = DailyReview(decider: decider, collisions: ["sns"])
        #expect(review.quality("wlrma", .language(.english)) == .nonsense)
        #expect(review.quality("wlrma", .language(.korean)) == .word)
        #expect(review.quality("api", .language(.korean)) == .nonsense)
        #expect(review.quality("figma", .language(.english)) == .word)
        #expect(review.quality("ro", .language(.english)) == .contested)
        #expect(review.quality("sns", .language(.english)) == .contested)
        #expect(review.quality("pnae", .language(.english)) == .unknown)
        #expect(review.quality("ggg", .language(.korean)) == .word)
        #expect(review.quality("restart", .language(.korean)) == .nonsense)
    }

    @Test func languagesAreNamedNotGuessed() {
        #expect(InputMode(name: InputMode.korean.name) == .korean)
        #expect(InputMode(name: InputMode.english.name) == .english)
        #expect(InputMode(name: "japanese") == nil)
    }
}

@Suite("Daily review applied")
struct DailyReviewBookTests {
    let review = DailyReview(quality: { keys, _ in keys == "comfy" ? .unknown : keys == "wlrma" ? .nonsense : .word },
                             onlyHere: { _, _ in false })
    let korean = DailyReview.Form.language(.korean), english = DailyReview.Form.language(.english)

    @Test func onlyWhatWasJudgedIsTakenAway() {
        // old was learned before; wlrma and figma were fixed today, added by hand in Settings.
        var live = DailyReview.Lessons(everywhere: ["old": english, "wlrma": english, "figma": english, "added": english])
        var book = DailyReview.Book(kept: .init(everywhere: ["old": english]))
        _ = review.review([.init(keys: "wlrma", form: english, place: "a", outcome: .kept),
                           .init(keys: "figma", form: english, place: "a", outcome: .kept)], day: 1, live: &live, book: &book)
        #expect(live.everywhere == ["old": english, "figma": english, "added": english])
        #expect(book.kept == live)
    }

    @Test func aSlipPutsBackWhatWasLearnedBefore() {
        var live = DailyReview.Lessons(everywhere: ["alt": korean], here: ["a": ["alt": english]])
        var book = DailyReview.Book(kept: .init(everywhere: ["alt": english]))
        _ = review.review([.init(keys: "alt", form: korean, place: "a", outcome: .takenBack)], day: 1, live: &live, book: &book)
        #expect(live == .init(everywhere: ["alt": english]))
    }

    @Test func aTrialWorksUntilItRunsOut() {
        var live = DailyReview.Lessons(everywhere: ["comfy": english]), book = DailyReview.Book(kept: .init())
        _ = review.review([.init(keys: "comfy", form: english, place: "a", outcome: .kept)], day: 1, live: &live, book: &book)
        #expect(live.everywhere["comfy"] == english)
        #expect(book.kept.everywhere.isEmpty)
        var used = (live, book)
        _ = review.review([], day: 15, live: &live, book: &book)
        #expect(live.everywhere["comfy"] == english)
        _ = review.review([], day: 16, live: &live, book: &book)
        #expect(live.everywhere.isEmpty)
        #expect(book.trials.isEmpty)
        _ = review.review([], seen: [.init(keys: "comfy", form: english, place: "b")], day: 3, live: &used.0, book: &used.1)
        #expect(used.1.kept.everywhere["comfy"] == english)
        #expect(used.1.trials.isEmpty)
    }

    @Test func anotherPlaceOnlyCountsWithAWordInIt() {
        let fix = DailyReview.Fix(keys: "wlrma", form: korean, place: "a", outcome: .kept)
        let review = DailyReview(quality: { _, form in form == .language(.english) ? .nonsense : .word }, onlyHere: { _, _ in false })
        var live = DailyReview.Lessons(everywhere: ["wlrma": korean]), book = DailyReview.Book(kept: .init())
        _ = review.review([fix], seen: [.init(keys: "wlrma", form: english, place: "b")], day: 1, live: &live, book: &book)
        #expect(book.kept.everywhere["wlrma"] == korean)
        // Nor does a slip the same day, with the word typed right somewhere else.
        live = DailyReview.Lessons(everywhere: ["wlrma": korean])
        book = DailyReview.Book(kept: .init())
        _ = review.review([fix, .init(keys: "wlrma", form: english, place: "a", outcome: .kept)],
                          seen: [.init(keys: "wlrma", form: korean, place: "b")], day: 1, live: &live, book: &book)
        #expect(book.kept == .init(everywhere: ["wlrma": korean]))
    }

    @Test func aWordForgottenInSettingsStaysForgotten() {
        var live = DailyReview.Lessons(), book = DailyReview.Book(kept: .init(everywhere: ["old": english]))
        _ = review.review([], day: 1, live: &live, book: &book)
        #expect(book.kept.everywhere.isEmpty)
    }

    @Test func formsKeepTheirNames() {
        for form in [korean, english, .mixed(headKeys: 3)] { #expect(DailyReview.Form(name: form.name) == form) }
        #expect(DailyReview.Form(name: "japanese") == nil)
        #expect(DailyReview.Form(shown: "cps가") == .mixed(headKeys: 3))
        #expect(DailyReview.Form(shown: "첸가") == korean)
        #expect(DailyReview.Form(shown: "a1") == nil)
    }
}

@Suite("Fix tracker")
struct FixTrackerTests {
    let korean = DailyReview.Form.language(.korean), english = DailyReview.Form.language(.english)
    func press(_ keys: String, _ form: DailyReview.Form, from: DailyReview.Form, settled: Bool = false) -> FixTracker.Press {
        .init(keys: keys, from: from, form: form, length: 5, settled: settled)
    }
    func outcomes(_ settled: [FixTracker.Settled]) -> [DailyReview.Outcome] { settled.map(\.fix.outcome) }

    @Test func typedOnFromIsKept() {
        var tracker = FixTracker()
        #expect(tracker.pressed(press("figma", english, from: korean), app: "a", place: "a|text", at: 0).isEmpty)
        // Its own end is not the next word.
        #expect(tracker.word("figma", setByPerson: true, app: "a", at: 1).isEmpty)
        let done = tracker.word("dkssud", setByPerson: false, app: "a", at: 2)
        #expect(outcomes(done) == [.kept])
        #expect(done[0].fix.place == "a|text")
    }

    @Test func pressedBackIsTakenBack() {
        var tracker = FixTracker()
        _ = tracker.pressed(press("figma", english, from: korean), app: "a", place: "", at: 0)
        _ = tracker.pressed(press("figma", korean, from: english), app: "a", place: "", at: 1)
        #expect(outcomes(tracker.finish()) == [.takenBack])
    }

    /// 첸가, cpsrk, cps가: going round to the form meant is one fix, not a change of mind.
    @Test func goingRoundTheFormsKeepsTheLast() {
        var tracker = FixTracker()
        _ = tracker.pressed(press("cpsrk", english, from: korean), app: "a", place: "", at: 0)
        _ = tracker.pressed(press("cpsrk", .mixed(headKeys: 3), from: english), app: "a", place: "", at: 1)
        let done = tracker.lineEnded(app: "a", at: 2)
        #expect(outcomes(done) == [.kept])
        #expect(done[0].fix.form == .mixed(headKeys: 3))
    }

    @Test func deletedIsErased() {
        var tracker = FixTracker()
        _ = tracker.pressed(press("figma", english, from: korean), app: "a", place: "", at: 0)
        for _ in 0..<4 { #expect(tracker.backspace(app: "a", at: 1).isEmpty) }
        #expect(outcomes(tracker.backspace(app: "a", at: 1)) == [.erased])
    }

    @Test func partOfAWordIsNoFix() {
        var tracker = FixTracker()
        _ = tracker.pressed(press("pr", english, from: korean), app: "a", place: "", at: 0)
        #expect(tracker.word("project", setByPerson: true, app: "a", at: 1).isEmpty)
        #expect(tracker.finish().isEmpty)
    }

    @Test func leftStandingIsKept() {
        var tracker = FixTracker()
        _ = tracker.pressed(press("figma", english, from: korean), app: "a", place: "", at: 0)
        #expect(outcomes(tracker.backspace(app: "b", at: 1)) == [.kept])
        #expect(outcomes(tracker.pressed(press("ssh", english, from: korean, settled: true), app: "b", place: "", at: 2)) == [.kept])
    }
}
