/// Korean two-set (두벌식) layout: keys → Hangul as an IME composes them, and back.
///
/// The OS cannot do this for us: the Korean input source has no key layout data for
/// `UCKeyTranslate`, so the composition rules live here.
public enum TwoSetKorean {
    private static let plain: [Character: Character] = [
        "q": "ㅂ", "w": "ㅈ", "e": "ㄷ", "r": "ㄱ", "t": "ㅅ",
        "y": "ㅛ", "u": "ㅕ", "i": "ㅑ", "o": "ㅐ", "p": "ㅔ",
        "a": "ㅁ", "s": "ㄴ", "d": "ㅇ", "f": "ㄹ", "g": "ㅎ",
        "h": "ㅗ", "j": "ㅓ", "k": "ㅏ", "l": "ㅣ",
        "z": "ㅋ", "x": "ㅌ", "c": "ㅊ", "v": "ㅍ", "b": "ㅠ", "n": "ㅜ", "m": "ㅡ"
    ]
    /// Shift changes only these seven keys; on the rest it types the plain jamo.
    private static let shifted: [Character: Character] = [
        "q": "ㅃ", "w": "ㅉ", "e": "ㄸ", "r": "ㄲ", "t": "ㅆ", "o": "ㅒ", "p": "ㅖ"
    ]
    private static let keyForJamo: [Character: KeyStroke] = {
        var table: [Character: KeyStroke] = [:]
        for (letter, jamo) in plain { table[jamo] = KeyStroke(letter: letter, shift: false) }
        for (letter, jamo) in shifted { table[jamo] = KeyStroke(letter: letter, shift: true) }
        return table
    }()

    public static func jamo(for key: KeyStroke) -> Character {
        if key.shift, let jamo = shifted[key.letter] { return jamo }
        return plain[key.letter]!
    }

    /// The text a two-set IME leaves on screen for these keys.
    public static func compose(_ keys: some Sequence<KeyStroke>) -> String {
        var composer = Composer()
        for key in keys { composer.feed(jamo(for: key)) }
        return composer.finish()
    }

    /// The keys that type `text` in two-set Korean; nil if it holds anything but Hangul.
    /// `compose(decompose(s)!) == s` for any run of complete syllables.
    public static func decompose(_ text: some StringProtocol) -> [KeyStroke]? {
        var keys: [KeyStroke] = []
        for character in text {
            if let (initial, medial, final) = Hangul.parts(of: character) {
                keys += Self.keys(for: initial)!
                keys += Self.keys(for: medial)!
                if let final { keys += Self.keys(for: final)! }
            } else if let jamoKeys = Self.keys(for: character) {
                keys += jamoKeys
            } else {
                return nil
            }
        }
        return keys
    }

    private static func keys(for jamo: Character) -> [KeyStroke]? {
        if let key = keyForJamo[jamo] { return [key] }
        if let (first, second) = Hangul.compoundMedials[jamo] ?? Hangul.compoundFinals[jamo] {
            return [keyForJamo[first]!, keyForJamo[second]!]
        }
        return nil
    }
}

/// The syllable being built, one jamo at a time, the way a two-set IME does it.
struct Composer {
    private var output = ""
    private var initial: Character?
    private var medial: Character?
    private var final: Character?

    mutating func feed(_ jamo: Character) {
        if Hangul.isVowel(jamo) { feedVowel(jamo) } else { feedConsonant(jamo) }
    }

    mutating func finish() -> String {
        flush()
        return output
    }

    private mutating func feedConsonant(_ consonant: Character) {
        if let current = final {
            // ㄹ then ㄱ makes ㄺ; anything else starts the next syllable.
            if let cluster = Hangul.joinFinal[current]?[consonant] {
                final = cluster
                return
            }
        } else if initial != nil, medial != nil, Hangul.canBeFinal(consonant) {
            final = consonant
            return
        }
        flush()
        initial = consonant
    }

    private mutating func feedVowel(_ vowel: Character) {
        if let current = final {
            // A vowel takes the last consonant of the final as its own initial:
            // 갈 + ㄱ + ㅏ is 갈가, and 가 + ㄴ + ㅏ is 가나.
            let moved: Character
            if let (kept, second) = Hangul.compoundFinals[current] {
                final = kept
                moved = second
            } else {
                final = nil
                moved = current
            }
            flush()
            initial = moved
            medial = vowel
        } else if let current = medial {
            if let compound = Hangul.joinMedial[current]?[vowel] {
                medial = compound
            } else {
                flush()
                medial = vowel
            }
        } else {
            medial = vowel
        }
    }

    private mutating func flush() {
        if let initial, let medial {
            output.append(Hangul.syllable(initial: initial, medial: medial, final: final))
        } else if let initial {
            output.append(initial)
        } else if let medial {
            output.append(medial)
        }
        initial = nil
        medial = nil
        final = nil
    }
}
