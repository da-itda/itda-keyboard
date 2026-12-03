/// The word being typed, kept as US-typed text, plus the word a boundary just ended.
///
/// The app feeds it from the event tap and resets it on anything that could move the
/// caret (spec 6.3). Times are seconds on any monotonic clock the caller picks.
///
/// In Korean mode Backspace is followed as the two-set input method does it (libhangul,
/// Apple's "Delete by Jaso"): it takes the last jamo of the syllable being composed, and
/// once nothing is being composed, a whole syllable. The syllables before the one being
/// composed are committed then, so a key typed next never joins them: 가 + ㄱ shows 가ㄱ,
/// not 각. `breaks` records where composition started over, so the word still reads as the
/// screen shows it.
public struct WordBuffer: Sendable {
    public struct Ended: Equatable, Sendable {
        public let word: String
        /// What the boundary typed after the word (one space, a comma …).
        public let trailing: String
        public let at: Double
        /// Where Korean composition started over inside the word.
        public var breaks: [Int] = []
    }

    public private(set) var current = ""
    public private(set) var ended: Ended?
    /// Offsets in `current` where Korean composition started over.
    public private(set) var breaks: [Int] = []
    /// A Korean syllable is being composed: Backspace takes its last jamo.
    public private(set) var composing = false

    public init() {}

    /// Korean mode is composing a syllable of one jamo (ㅣ, or ㄱ left of 가): the next
    /// Backspace ends the composition. Ghostty leaves that jamo on screen instead of taking
    /// it (2026-12-03; Terminal.app and TextEdit take it).
    public var composingOneJamo: Bool {
        guard composing, let last = current.last, last.isASCII, last.isLetter else { return false }
        return lastSyllableLength() == 1
    }

    /// - Parameter korean: the key went to the Korean input method.
    public mutating func type(_ character: Character, korean: Bool = false) {
        let letter = character.isASCII && character.isLetter
        // Nothing is being composed after the syllable before went or was committed: the
        // key starts a syllable of its own.
        if korean, letter, !composing, current.last.map({ $0.isASCII && $0.isLetter }) == true {
            breaks.append(current.count)
        }
        current.append(character)
        composing = korean && letter
        ended = nil
    }

    /// Backspace inside the word.
    /// - Parameter korean: the screen shows the word in Korean mode.
    public mutating func backspace(korean: Bool = false) {
        guard !current.isEmpty else { return reset() }
        guard korean, let last = current.last, last.isASCII, last.isLetter else {
            current.removeLast()
            composing = false
            trimBreaks()
            return
        }
        let syllable = lastSyllableLength()
        if composing {
            // The jamo typed last goes; the syllables before are committed now.
            let start = current.count - syllable
            current.removeLast()
            if syllable > 1, start > runStart(), !breaks.contains(start) { breaks.append(start) }
            composing = syllable > 1
        } else {
            current.removeLast(syllable)
        }
        trimBreaks()
    }

    /// A space or punctuation ended the word. A second boundary in a row leaves nothing
    /// to convert: the person has moved on.
    public mutating func boundary(_ character: Character, at time: Double) {
        if current.isEmpty {
            ended = nil
        } else {
            ended = Ended(word: current, trailing: String(character), at: time, breaks: breaks)
            current = ""
        }
        breaks = []
        composing = false
    }

    public mutating func reset() {
        current = ""
        ended = nil
        breaks = []
        composing = false
    }

    /// Starts the word over as `keys`, already on screen and committed: what a conversion
    /// of the word being typed left there, which the next keys go on from.
    /// - Parameter composingLast: keys at the end the Korean input method is still
    ///   composing (a switch while typing typed them again as keys); the rest is committed.
    public mutating func restart(with keys: String, composingLast: Int = 0) {
        reset()
        current = keys
        if composingLast > 0 {
            if composingLast < keys.count { breaks = [keys.count - composingLast] }
            composing = true
        }
    }

    /// The word a conversion would act on: the one being typed, else the one a boundary
    /// ended no more than `window` seconds ago.
    public func target(now: Double, window: Double) -> (word: String, trailing: String, breaks: [Int])? {
        if !current.isEmpty { return (current, "", breaks) }
        if let ended, now - ended.at <= window { return (ended.word, ended.trailing, ended.breaks) }
        return nil
    }

    /// The word being typed as a Korean screen shows it.
    public var koreanReading: String { Self.koreanReading(current, breaks: breaks) }

    /// `keys` as a Korean screen shows them when composition started over at `breaks`.
    public static func koreanReading(_ keys: String, breaks: [Int]) -> String {
        var result = "", run = ""
        func flush() {
            if !run.isEmpty, let strokes = KeyStroke.keys(typed: run) { result += TwoSetKorean.compose(strokes) }
            run = ""
        }
        for (offset, character) in keys.enumerated() {
            if breaks.contains(offset) { flush() }
            if character.isASCII, character.isLetter {
                run.append(character)
            } else {
                flush()
                result.append(character)
            }
        }
        flush()
        return result
    }

    /// Keys of the last syllable the letters at the end compose to (3 for 각, 2 for 가 in 가가).
    private func lastSyllableLength() -> Int {
        Self.lastSyllableLength(of: current.dropFirst(runStart()))
    }

    /// Keys of the last syllable `run`, all letters, composes to.
    public static func lastSyllableLength(of run: Substring) -> Int {
        guard let all = KeyStroke.keys(typed: run) else { return 1 }
        let whole = TwoSetKorean.compose(all)
        for length in 1...all.count {
            let head = TwoSetKorean.compose(all.dropLast(length)), tail = TwoSetKorean.compose(all.suffix(length))
            if tail.count == 1, head + tail == whole { return length }
        }
        return 1
    }

    /// Where the letters at the end that compose together start: after the last break or
    /// anything not a letter.
    private func runStart() -> Int {
        var start = current.count
        for character in current.reversed() {
            guard character.isASCII, character.isLetter, !breaks.contains(start) else { break }
            start -= 1
        }
        return start
    }

    private mutating func trimBreaks() {
        breaks.removeAll { $0 >= current.count || $0 == 0 }
    }
}
