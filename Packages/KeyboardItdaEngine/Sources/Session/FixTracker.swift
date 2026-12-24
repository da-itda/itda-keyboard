/// What became of each fix by hand: typed on from, taken back, or erased (`DailyReview`).
/// Fed the switch and the keys after it; hands back each fix once that is known.
public struct FixTracker: Sendable {
    /// One press of the switch, or a word typed again as it was: what the word was on
    /// screen and what it became.
    public struct Press: Equatable, Sendable {
        public let keys: String
        public let from: DailyReview.Form
        public let form: DailyReview.Form
        /// Characters it left on screen.
        public let length: Int
        /// Known to be meant already: the word was finished as the person made it.
        public var settled = false

        public init(keys: String, from: DailyReview.Form, form: DailyReview.Form, length: Int, settled: Bool = false) {
            self.keys = keys
            self.from = from
            self.form = form
            self.length = length
            self.settled = settled
        }
    }

    public struct Settled: Equatable, Sendable {
        public let fix: DailyReview.Fix
        public let at: Double
    }

    private struct Run {
        let app: String, place: String, keys: String, from: DailyReview.Form
        var form: DailyReview.Form
        var length: Int
        var returned = false
        var backspaces = 0
        let at: Double
    }

    private var run: Run?
    /// A word left alone this long was meant as it stands, in seconds.
    static let patience = 120.0

    public init() {}

    public mutating func pressed(_ press: Press, app: String, place: String, at: Double) -> [Settled] {
        var done = passed(app: app, at: at)
        if run?.keys == press.keys, run?.backspaces == 0 {
            run!.form = press.form
            run!.length = press.length
            // Back to what it was, even on the way to another form: trying the key out.
            if press.form == run!.from { run!.returned = true }
        } else {
            done += close(.kept)
            run = Run(app: app, place: place, keys: press.keys, from: press.from, form: press.form, length: press.length, at: at)
        }
        if press.settled { done += close(.kept) }
        return done
    }

    public mutating func backspace(app: String, at: Double) -> [Settled] {
        let done = passed(app: app, at: at)
        guard run != nil else { return done }
        run!.backspaces += 1
        return run!.backspaces >= run!.length ? done + close(.erased) : done
    }

    /// Return and the like: the line was sent with the word in it.
    public mutating func lineEnded(app: String, at: Double) -> [Settled] {
        passed(app: app, at: at) + close(.kept)
    }

    /// A word ended. - Parameter setByPerson: it was switched partway and typed on.
    public mutating func word(_ keys: String, setByPerson: Bool, app: String, at: Double) -> [Settled] {
        let done = passed(app: app, at: at)
        guard let now = run, keys != now.keys else { return done }
        if setByPerson, keys.hasPrefix(now.keys) {
            // The fix was of part of this word, not of a word of those keys.
            run = nil
            return done
        }
        return done + close(.kept)
    }

    /// The person went to another app, or left the word standing.
    public mutating func passed(app: String, at: Double) -> [Settled] {
        guard let now = run, now.app != app || at - now.at > Self.patience else { return [] }
        return close(.kept)
    }

    public mutating func finish() -> [Settled] { close(.kept) }

    private mutating func close(_ outcome: DailyReview.Outcome) -> [Settled] {
        guard let done = run else { return [] }
        run = nil
        return [Settled(fix: .init(keys: done.keys, form: done.form, place: done.place,
                                   outcome: done.returned ? .takenBack : outcome), at: done.at)]
    }
}
