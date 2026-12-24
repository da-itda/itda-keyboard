public enum InputMode: Sendable, Equatable {
    case korean
    case english

    /// The language's name in every file the app keeps (learned.json, neighbors.jsonl).
    /// Records name the language, not one side of a pair, so they still read right with more
    /// languages than two (docs/lessons.md §4).
    public var name: String {
        switch self {
        case .korean: "korean"
        case .english: "english"
        }
    }

    /// nil for a language this version does not know: such a record is left out, never read
    /// as English.
    public init?(name: String) {
        switch name {
        case "korean": self = .korean
        case "english": self = .english
        default: return nil
        }
    }
}

/// What to do on screen: delete `deleteCount` characters before the caret (they should
/// read `expectedOnScreen`), type `insert`, and leave the input source on `target`.
public struct ReplacementPlan: Equatable, Sendable {
    public let deleteCount: Int
    public let expectedOnScreen: String
    public let insert: String
    public let target: InputMode

    public init(deleteCount: Int, expectedOnScreen: String, insert: String, target: InputMode) {
        self.deleteCount = deleteCount
        self.expectedOnScreen = expectedOnScreen
        self.insert = insert
        self.target = target
    }
}

/// The manual conversion hotkey: flip the word just typed to the other language.
///
/// Only the letters after the last `-`, `_` or `.` change (`keyboard-` stays). When the
/// flipped reading would leave lone jamo and the end reads as a particle, only the
/// particle becomes Korean (`itdark` → `itda가`, `몌ㅑ를` → `API를`, spec 5.2.1).
public enum ManualConversion {
    private static let separators: Set<Character> = ["-", "_", "."]

    /// - Parameters:
    ///   - word: the key buffer as US-typed text.
    ///   - trailing: what was typed after the word (a space), kept as it is.
    ///   - screen: the input mode the word was typed in, so what the screen shows.
    ///   - splitParticle: split off a particle even though the whole reads as Korean
    ///     (slackeh, 님차도); the decision engine knows when the head is English.
    ///   - tailKeys: on an English screen, turn only this many keys at the end to Korean
    ///     (claudezhemrk → claude코드가); the decision engine found where.
    ///   - headKeys: when split, where: the decision engine chose the head (video+로, not vid+대로)
    public static func plan(word: String, trailing: String, screen: InputMode,
                            splitParticle: Bool = false, tailKeys: Int? = nil, headKeys: Int? = nil) -> ReplacementPlan? {
        guard let (piece, trailing) = convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return nil }

        let korean = TwoSetKorean.compose(keys)
        // A capital off the seven double-jamo keys was typed for English (DNAdml → DNA의).
        let englishCapital = piece.contains { $0.isUppercase && !"QWERTOP".contains($0) }
        let split = splitParticle || korean.contains(where: isLoneJamo) || englishCapital
            // Where the engine chose, or before the longest particle (the other tails are the
            // engine's call: 했어요 also ends Korean typed with a slip).
            ? JosaSplitter.candidates(typed: String(piece), particlesOnly: headKeys == nil).first { headKeys == nil || $0.head.count == headKeys }
            : nil

        if screen == .english, let tailKeys, tailKeys < piece.count,
           let tail = KeyStroke.keys(typed: piece.suffix(tailKeys)) {
            return ReplacementPlan(
                deleteCount: tailKeys + trailing.count,
                expectedOnScreen: String(piece.suffix(tailKeys)) + trailing,
                insert: TwoSetKorean.compose(tail) + trailing,
                target: .korean
            )
        }
        switch (screen, split) {
        case (.english, let split?):
            let particleKeys = piece.count - split.head.count
            return ReplacementPlan(
                deleteCount: particleKeys + trailing.count,
                expectedOnScreen: String(piece.suffix(particleKeys)) + trailing,
                insert: split.josa + trailing,
                target: .korean
            )
        case (.english, nil):
            return ReplacementPlan(
                deleteCount: piece.count + trailing.count,
                expectedOnScreen: String(piece) + trailing,
                insert: korean + trailing,
                target: .korean
            )
        case (.korean, let split):
            // A syllable can straddle the particle boundary on screen (`ㅁ가를`), so the
            // whole piece is retyped either way.
            return ReplacementPlan(
                deleteCount: korean.count + trailing.count,
                expectedOnScreen: korean + trailing,
                insert: (split.map { $0.head + $0.josa } ?? String(piece)) + trailing,
                target: split == nil ? .english : .korean
            )
        }
    }

    /// The word as English up to `headKeys` keys and Korean after them (cpsrk or 첸가 is
    /// cps가), the whole piece retyped from either screen. Nil when there is no Korean part
    /// or no English one.
    public static func mixedPlan(word: String, trailing: String, screen: InputMode, headKeys: Int) -> ReplacementPlan? {
        guard let (piece, trailing) = convertiblePiece(of: word, trailing: trailing),
              headKeys > 0, headKeys < piece.count,
              let keys = KeyStroke.keys(typed: piece), let tail = KeyStroke.keys(typed: piece.suffix(piece.count - headKeys))
        else { return nil }
        let shown = screen == .english ? String(piece) : TwoSetKorean.compose(keys)
        return ReplacementPlan(deleteCount: shown.count + trailing.count, expectedOnScreen: shown + trailing,
                               insert: String(piece.prefix(headKeys)) + TwoSetKorean.compose(tail) + trailing,
                               target: .korean)
    }

    /// The letters a conversion may change, and the trailing text with any separators the
    /// word ended in (`dkssud.` is the word `dkssud` before a full stop). Digits part
    /// pieces too: in `17qnxj` only `qnxj` (부터) can change. Nil when the word holds
    /// anything but letters, digits and `-`, `_`, `.`, or ends in a digit.
    public static func convertiblePiece(of word: String, trailing: String) -> (piece: Substring, trailing: String)? {
        var word = Substring(word)
        var trailing = trailing
        while let last = word.last, separators.contains(last) {
            trailing = String(last) + trailing
            word = word.dropLast()
        }
        guard word.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || separators.contains($0) || "#+".contains($0) }),
              let piece = word.split(omittingEmptySubsequences: false, whereSeparator: isPieceBreak).last,
              !piece.isEmpty
        else { return nil }
        return (piece, trailing)
    }

    /// Whether the piece of `word` that converts comes straight after a digit (`5rjs`).
    public static func pieceFollowsDigit(word: String, trailing: String) -> Bool {
        guard let (piece, moved) = convertiblePiece(of: word, trailing: trailing) else { return false }
        let core = word.dropLast(moved.count - trailing.count)
        return core.dropLast(piece.count).last?.isNumber ?? false
    }

    static func isPieceBreak(_ character: Character) -> Bool {
        separators.contains(character) || (character.isASCII && character.isNumber) || "#+".contains(character)
    }

    /// What a fix by hand teaches (spec 1.2, "fixed once, never again"): the word's keys and
    /// the language the person meant. After a particle split it is the English part, so
    /// `ghostty에서` teaches `ghostty` and every later particle after it splits too.
    public static func lesson(word: String, trailing: String, plan: ReplacementPlan) -> (keys: String, meant: InputMode)? {
        guard let (piece, trailing) = convertiblePiece(of: word, trailing: trailing) else { return nil }
        let inserted = String(plan.insert.dropLast(trailing.count))
        if let split = JosaSplitter.candidates(typed: String(piece)).first(where: {
            inserted == $0.josa || inserted == $0.head + $0.josa
        }) {
            return (split.head.lowercased(), .english)
        }
        return (piece.lowercased(), plan.target)
    }

    static func isLoneJamo(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3131...0x318E).contains(value)
    }
}
