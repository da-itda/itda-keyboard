public enum InputMode: Sendable, Equatable {
    case korean
    case english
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
    public static func plan(word: String, trailing: String, screen: InputMode) -> ReplacementPlan? {
        // `안녕.` typed as `dkssud.`: the full stop is not part of the word.
        var word = Substring(word)
        var trailing = trailing
        while let last = word.last, separators.contains(last) {
            trailing = String(last) + trailing
            word = word.dropLast()
        }
        guard word.allSatisfy({ ($0.isASCII && $0.isLetter) || separators.contains($0) }),
              let piece = word.split(omittingEmptySubsequences: false,
                                     whereSeparator: separators.contains).last,
              let keys = KeyStroke.keys(typed: piece), !keys.isEmpty
        else { return nil }

        let korean = TwoSetKorean.compose(keys)
        let split = korean.contains(where: isLoneJamo)
            ? JosaSplitter.candidates(typed: String(piece)).first
            : nil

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

    private static func isLoneJamo(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3131...0x318E).contains(value)
    }
}
