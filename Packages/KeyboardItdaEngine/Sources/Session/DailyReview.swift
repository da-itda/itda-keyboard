/// Once a day, what the day's fixes by hand are worth keeping for good (user, 2026-12-18:
/// a fix works at once, but is learned for good only once a day, so slips are left out).
///
/// Judged from the whole day, not press by press: a fix the person went on typing after
/// counts; one taken back or erased does not; a word fixed both ways in one place is left
/// as it was. Knows nothing of files or clocks, so the app and `langpack review` decide alike.
public struct DailyReview: Sendable {
    /// What a word was fixed into: a language, or English with Korean after it (cps가).
    public enum Form: Hashable, Sendable {
        case language(InputMode)
        case mixed(headKeys: Int)

        /// As the app's files name it: a language, or `mixed:3`.
        public var name: String {
            switch self {
            case .language(let language): language.name
            case .mixed(let head): "mixed:\(head)"
            }
        }

        /// nil for a language this version does not know.
        public init?(name: String) {
            if name.hasPrefix("mixed:") {
                guard let head = Int(name.dropFirst(6)) else { return nil }
                self = .mixed(headKeys: head)
            } else if let language = InputMode(name: name) {
                self = .language(language)
            } else { return nil }
        }

        /// What a word on screen is; nil for one with more than letters in it.
        public init?(shown text: some StringProtocol) {
            let head = text.prefix { $0.isASCII && $0.isLetter }
            let rest = text.dropFirst(head.count)
            if rest.isEmpty {
                guard !head.isEmpty else { return nil }
                self = .language(.english)
            } else {
                guard TwoSetKorean.decompose(rest) != nil else { return nil }
                self = head.isEmpty ? .language(.korean) : .mixed(headKeys: head.count)
            }
        }
    }

    public enum Outcome: String, Sendable {
        /// Typing went on after it, or the line was sent.
        case kept
        /// Back to what it was, or pressed round past it: a slip, or trying the key out.
        case takenBack
        /// The word was deleted.
        case erased
    }

    /// One fix: all presses of the switch on one word with nothing typed between them.
    public struct Fix: Equatable, Sendable {
        public let keys: String
        public let form: Form
        /// The app and kind of field (app|kind), as lessons are kept.
        public let place: String
        public let outcome: Outcome

        public init(keys: String, form: Form, place: String, outcome: Outcome) {
            self.keys = keys
            self.form = form
            self.place = place
            self.outcome = outcome
        }
    }

    /// A word typed and left as it was.
    public struct Seen: Sendable {
        public let keys: String
        public let form: Form
        public let place: String

        public init(keys: String, form: Form, place: String) {
            self.keys = keys
            self.form = form
            self.place = place
        }
    }

    /// What is learned for good already.
    public struct Lessons: Equatable, Sendable {
        public var everywhere: [String: Form]
        /// By place, then keys.
        public var here: [String: [String: Form]]

        public init(everywhere: [String: Form] = [:], here: [String: [String: Form]] = [:]) {
            self.everywhere = everywhere
            self.here = here
        }

        /// Every lesson for `keys` made as it is in `other`.
        mutating func copy(_ keys: String, from other: Lessons) {
            everywhere[keys] = other.everywhere[keys]
            for place in Set(here.keys).union(other.here.keys) { here[place, default: [:]][keys] = other.here[place]?[keys] }
            here = here.filter { !$0.value.isEmpty }
        }

        public mutating func forget(_ keys: String) { copy(keys, from: Lessons()) }

        var keys: Set<String> { here.values.reduce(into: Set(everywhere.keys)) { $0.formUnion($1.keys) } }
    }

    /// What outlasts a day beside the words that work now.
    public struct Book: Equatable, Sendable {
        /// Learned for good.
        public var kept: Lessons
        public var waiting: [String: Form] = [:]
        /// Words tried out, and the day each began, counted in days.
        public var trials: [String: (form: Form, since: Int)] = [:]

        public init(kept: Lessons) { self.kept = kept }

        public static func == (a: Book, b: Book) -> Bool {
            a.kept == b.kept && a.waiting == b.waiting
                && a.trials.mapValues { "\($0.form.name) \($0.since)" } == b.trials.mapValues { "\($0.form.name) \($0.since)" }
        }

        public mutating func forget(_ keys: String) {
            kept.forget(keys)
            waiting[keys] = nil
            trials[keys] = nil
        }
    }

    /// Days a word on no list is tried for before it goes.
    public static let trialDays = 14

    public enum Reason: String, Sendable {
        case fixed = "고치고 이어서 씀"
        case known = "이미 배운 것과 같음"
        case replaces = "배운 것과 반대로 두 번 이상 고침"
        case againstLesson = "배운 것과 반대로 한 번 고침"
        case placesDiffer = "자리마다 다르게 씀"
        case shortWord = "짧고 반대쪽에서도 흔한 말"
        case bothWays = "같은 자리에서 이쪽저쪽으로 고침"
        case needsAnother = "양쪽 다 흔한 말이라 한 번 더 기다림"
        case newWord = "모르는 말이라 임시로 써 봄"
        case provenByUse = "임시로 쓰던 말을 다시 씀"
        case nonsense = "말이 안 되는 고침"
        case takenBack = "바로 되돌림"
        case erased = "고친 뒤 지움"
    }

    public enum Decision: Equatable, Sendable {
        case everywhere(Form)
        case onlyIn([String: Form])
        /// Nothing changes; `wait` remembers the fix for another day.
        case leave
        case wait(Form)
        /// Goes on working, but is learned for good only once it is used or fixed again: a
        /// name no list knows (comfy) looks the same as a typo (pnae) until then.
        case trial(Form)
    }

    public struct Verdict: Sendable {
        public let keys: String
        public let decision: Decision
        public let reason: Reason
        /// Where the fixes that counted were made.
        public var places: Set<String> = []
    }

    /// What a fix makes, by the word lists.
    public enum Quality: Sendable {
        /// A listed word whose keys are nothing common in the other language.
        case word
        /// A word both ways (ro is 개): one fix may be a slip.
        case contested
        /// On no list: a name, or a typo.
        case unknown
        /// The other language's word, turned into nothing (지금 to wlrma, api to 메ㅑ): the
        /// switch was pressed for something else.
        case nonsense
    }

    public var quality: @Sendable (String, Form) -> Quality
    /// Whether a word is two keys or fewer and common in the other language.
    public var onlyHere: @Sendable (String, Form) -> Bool

    public init(quality: @escaping @Sendable (String, Form) -> Quality, onlyHere: @escaping @Sendable (String, Form) -> Bool) {
        self.quality = quality
        self.onlyHere = onlyHere
    }

    /// - Parameter collisions: keys that are a word in both languages (the pack's
    ///   collisions.tsv); the English of those is missing from the English list (sms, db).
    public init(decider: Decider, collisions: Set<String>) {
        self.init(quality: { keys, form in
            guard case .language(let meant) = form, let strokes = KeyStroke.keys(typed: keys) else { return .word }
            let reading = TwoSetKorean.compose(strokes)
            let whole = !reading.contains(where: ManualConversion.isLoneJamo)
            let korean = whole ? decider.koreanWords.count(reading) : 0
            let english = decider.englishWords.count(keys)
            let isKorean = korean >= decider.thresholds.commonKorean || Decider.isKoreanChat(keys)
            let isEnglish = english >= decider.thresholds.knownEnglish || collisions.contains(keys)
            switch meant {
            case .korean:
                if !whole, !isKorean { return .nonsense }
                if !isKorean { return isEnglish ? .nonsense : .unknown }
                return english >= decider.thresholds.commonEnglish ? .contested : .word
            case .english:
                if !isEnglish { return isKorean && keys.count > 2 ? .nonsense : .unknown }
                return korean >= decider.thresholds.commonKorean * 10 ? .contested : .word
            }
        }, onlyHere: { keys, form in
            guard keys.count <= 2, case .language(let meant) = form, let strokes = KeyStroke.keys(typed: keys) else { return false }
            return meant == .english
                ? decider.koreanWords.count(TwoSetKorean.compose(strokes)) >= decider.thresholds.commonKorean * 10
                : decider.englishWords.count(keys) >= decider.thresholds.commonEnglish || collisions.contains(keys)
        })
    }

    /// - Parameters:
    ///   - waiting: fixes of earlier days still waiting for another, from `Decision.wait`.
    ///   - trials: words of `Decision.trial` still being tried.
    ///   - used: words the app turned into what was learned, and the person left so.
    ///   - usedOtherwise: places where the word was typed and left in another language that day.
    public func decide(_ fixes: [Fix], lessons: Lessons, waiting: [String: Form] = [:],
                       trials: [String: Form] = [:], used: Set<String> = [],
                       usedOtherwise: [String: Set<String>] = [:]) -> [Verdict] {
        let fixed = Set(fixes.map(\.keys))
        let proven = trials.filter { used.contains($0.key) && !fixed.contains($0.key) }.sorted { $0.key < $1.key }
            .map { Verdict(keys: $0.key, decision: .everywhere($0.value), reason: .provenByUse) }
        return proven + Dictionary(grouping: fixes, by: \.keys).sorted { $0.key < $1.key }.map { keys, all in
            let (decision, reason) = decide(keys, all, lessons: lessons, waiting: waiting[keys] ?? trials[keys],
                                            usedOtherwise: usedOtherwise[keys] ?? [])
            return Verdict(keys: keys, decision: decision, reason: reason,
                           places: Set(all.filter { $0.outcome == .kept }.map(\.place)))
        }
    }

    /// The review of one day: `live` is what works now, with the day's fixes in it as they
    /// were made; afterwards it holds what is kept for good and what is still tried.
    ///
    /// A word changed that day with no fix on record (one the person added or erased in
    /// Settings, a file from an older version) is taken as it stands: only what was judged
    /// is ever taken away.
    ///
    /// - Parameter seen: words typed that day and left as they were.
    public func review(_ fixes: [Fix], seen: [Seen] = [], day: Int, live: inout Lessons, book: inout Book) -> [Verdict] {
        let used = Set(seen.filter { book.trials[$0.keys]?.form == $0.form }.map(\.keys))
        let seenAs = Dictionary(grouping: seen, by: \.keys)
        var usedOtherwise: [String: Set<String>] = [:]
        // Neither a slip (지금 made wlrma) nor 지금 left as wlrma somewhere says a word differs by place.
        for fix in fixes where fix.outcome == .kept && quality(fix.keys, fix.form) != .nonsense {
            let others = (seenAs[fix.keys] ?? []).filter { $0.form != fix.form && quality($0.keys, $0.form) != .nonsense }
            usedOtherwise[fix.keys, default: []].formUnion(others.map(\.place))
        }
        let verdicts = decide(fixes, lessons: book.kept, waiting: book.waiting, trials: book.trials.mapValues(\.form),
                              used: used, usedOtherwise: usedOtherwise)
        var judged = Set(verdicts.map(\.keys))
        for verdict in verdicts {
            let keys = verdict.keys
            if verdict.decision != .leave || [.bothWays, .takenBack, .nonsense].contains(verdict.reason) {
                book.waiting[keys] = nil
                book.trials[keys] = nil
            }
            switch verdict.decision {
            case .everywhere(let form):
                book.kept.everywhere[keys] = form
                for place in verdict.places { book.kept.here[place]?[keys] = nil }
                book.kept.here = book.kept.here.filter { !$0.value.isEmpty }
            case .onlyIn(let forms):
                for (place, form) in forms { book.kept.here[place, default: [:]][keys] = form }
            case .wait(let form): book.waiting[keys] = form
            case .trial(let form): book.trials[keys] = (form, day)
            case .leave: break
            }
        }
        for (keys, trial) in book.trials where day - trial.since > Self.trialDays {
            book.trials[keys] = nil
            judged.insert(keys)
        }
        for keys in live.keys.union(book.kept.keys) where !judged.contains(keys) && book.trials[keys] == nil {
            book.kept.copy(keys, from: live)
        }
        for keys in judged {
            live.copy(keys, from: book.kept)
            if let trial = book.trials[keys] { live.everywhere[keys] = trial.form }
        }
        return verdicts
    }

    private func decide(_ keys: String, _ all: [Fix], lessons: Lessons, waiting: Form?,
                        usedOtherwise: Set<String>) -> (Decision, Reason) {
        let left = all.filter { $0.outcome == .kept }
        // Left standing or not, a fix into nothing says nothing: 지금 stays 지금.
        let kept = left.filter { quality(keys, $0.form) != .nonsense }
        guard !kept.isEmpty else {
            if !left.isEmpty { return (.leave, .nonsense) }
            return (.leave, all.contains { $0.outcome == .takenBack } ? .takenBack : .erased)
        }
        // Places where it went both ways say nothing; the rest each say one thing.
        var forms: [String: Form] = [:]
        for (place, fixes) in Dictionary(grouping: kept, by: \.place) {
            let said = Set(fixes.map(\.form))
            if said.count == 1 { forms[place] = said.first! }
        }
        guard !forms.isEmpty else { return (.leave, .bothWays) }
        if Set(forms.values).count > 1 {
            // cps가 has no place of its own: which language a place means is all that differs.
            let languages = forms.filter { if case .language = $0.value { true } else { false } }
            return (languages.isEmpty ? .leave : .onlyIn(languages), .placesDiffer)
        }

        let form = forms.values.first!
        let count = kept.filter { $0.form == form && forms[$0.place] != nil }.count
        let known = lessons.everywhere[keys]
        let changed = forms.filter { (lessons.here[$0.key]?[keys] ?? known) != form }
        if changed.isEmpty { return (.leave, .known) }
        if case .mixed = form { return (.everywhere(form), known == nil ? .fixed : .replaces) }
        // Short words mean one thing in a terminal and another in a chat.
        if onlyHere(keys, form) { return (.onlyIn(changed), .shortWord) }
        if let known, known != form {
            return count >= 2 ? (.everywhere(form), .replaces) : (.onlyIn(changed), .againstLesson)
        }
        if count < 2, waiting != form {
            switch quality(keys, form) {
            case .contested: return (.wait(form), .needsAnother)
            case .unknown: return (.trial(form), .newWord)
            case .word, .nonsense: break
            }
        }
        // Another place kept using it the other way, or it went both ways there.
        let split = forms.count < Set(kept.map(\.place)).count || !usedOtherwise.subtracting(forms.keys).isEmpty
        return split ? (.onlyIn(changed), .placesDiffer) : (.everywhere(form), .fixed)
    }
}
