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
