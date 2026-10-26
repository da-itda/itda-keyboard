/// One physical letter key, named by what it prints on a US QWERTY layout, plus Shift.
///
/// The app maps macOS virtual key codes to these letters, so the word buffer can be kept
/// as "US-typed text" whatever input source was active: `dkssud` is the same buffer
/// whether the screen shows `dkssud` or `안녕`. Shift is kept per key because it changes
/// the Korean jamo (`q` is ㅂ, `Q` is ㅃ).
public struct KeyStroke: Hashable, Sendable {
    /// Lowercase a–z.
    public let letter: Character
    public let shift: Bool

    public init?(letter: Character, shift: Bool) {
        guard letter.isASCII, letter.isLowercase else { return nil }
        self.letter = letter
        self.shift = shift
    }

    /// Reads a typed ASCII letter; uppercase means Shift was held.
    public init?(typed: Character) {
        guard typed.isASCII, typed.isLetter else { return nil }
        self.init(letter: Character(typed.lowercased()), shift: typed.isUppercase)
    }

    /// What the key prints on a US layout.
    public var typed: Character {
        shift ? Character(letter.uppercased()) : letter
    }

    /// Parses text made only of ASCII letters; nil if anything else is present.
    public static func keys(typed text: some StringProtocol) -> [KeyStroke]? {
        var keys: [KeyStroke] = []
        keys.reserveCapacity(text.count)
        for character in text {
            guard let key = KeyStroke(typed: character) else { return nil }
            keys.append(key)
        }
        return keys
    }
}

extension Sequence where Element == KeyStroke {
    /// The text these keys print on a US layout.
    public var typedText: String { String(map(\.typed)) }
}
