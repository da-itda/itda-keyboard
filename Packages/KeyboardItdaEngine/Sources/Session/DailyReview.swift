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
    public struct Fix: Sendable {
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

    /// What is learned for good already.
    public struct Lessons: Sendable {
        public var everywhere: [String: Form]
        public var here: [String: [String: Form]]

        public init(everywhere: [String: Form] = [:], here: [String: [String: Form]] = [:]) {
            self.everywhere = everywhere
            self.here = here
        }
    }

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
            return Verdict(keys: keys, decision: decision, reason: reason)
        }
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
        if Set(forms.values).count > 1 { return (.onlyIn(forms), .placesDiffer) }

        let form = forms.values.first!
        let count = kept.filter { $0.form == form && forms[$0.place] != nil }.count
        let known = lessons.everywhere[keys]
        let changed = forms.filter { (lessons.here[$0.key]?[keys] ?? known) != form }
        if changed.isEmpty { return (.leave, .known) }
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
