/// The word being typed, kept as US-typed text, plus the word a boundary just ended.
///
/// The app feeds it from the event tap and resets it on anything that could move the
/// caret (spec 6.3). Times are seconds on any monotonic clock the caller picks.
public struct WordBuffer: Sendable {
    public struct Ended: Equatable, Sendable {
        public let word: String
        /// What the boundary typed after the word (one space, a comma …).
        public let trailing: String
        public let at: Double
    }

    public private(set) var current = ""
    public private(set) var ended: Ended?

    public init() {}

    public mutating func type(_ character: Character) {
        current.append(character)
        ended = nil
    }

    /// Backspace inside the word; only meaningful while the screen shows one character
    /// per key (English mode), so the app resets instead in Korean mode.
    public mutating func backspace() {
        if current.isEmpty {
            reset()
        } else {
            current.removeLast()
        }
    }

    /// A space or punctuation ended the word. A second boundary in a row leaves nothing
    /// to convert: the person has moved on.
    public mutating func boundary(_ character: Character, at time: Double) {
        if current.isEmpty {
            ended = nil
        } else {
            ended = Ended(word: current, trailing: String(character), at: time)
            current = ""
        }
    }

    public mutating func reset() {
        current = ""
        ended = nil
    }

    /// The word a conversion would act on: the one being typed, else the one a boundary
    /// ended no more than `window` seconds ago.
    public func target(now: Double, window: Double) -> (word: String, trailing: String)? {
        if !current.isEmpty { return (current, "") }
        if let ended, now - ended.at <= window { return (ended.word, ended.trailing) }
        return nil
    }
}
