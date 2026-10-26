/// Unicode tables for modern Hangul. Jamo are held as compatibility jamo (ㄱ, ㅏ, U+3131…),
/// which is also what an IME shows for a jamo that did not join a syllable.
enum Hangul {
    static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    static let medials = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    /// Index 0 is "no final consonant".
    static let finals: [Character?] = [nil] + Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")

    static let syllableBase: UInt32 = 0xAC00
    static let syllableCount: UInt32 = 19 * 21 * 28

    /// Vowels that two-set Korean builds from two keys (ㅗ + ㅏ = ㅘ).
    static let compoundMedials: [Character: (Character, Character)] = [
        "ㅘ": ("ㅗ", "ㅏ"), "ㅙ": ("ㅗ", "ㅐ"), "ㅚ": ("ㅗ", "ㅣ"),
        "ㅝ": ("ㅜ", "ㅓ"), "ㅞ": ("ㅜ", "ㅔ"), "ㅟ": ("ㅜ", "ㅣ"),
        "ㅢ": ("ㅡ", "ㅣ")
    ]

    /// Final clusters built from two consonant keys (ㄹ + ㄱ = ㄺ). ㄲ and ㅆ are not here:
    /// they come from one shifted key.
    static let compoundFinals: [Character: (Character, Character)] = [
        "ㄳ": ("ㄱ", "ㅅ"), "ㄵ": ("ㄴ", "ㅈ"), "ㄶ": ("ㄴ", "ㅎ"),
        "ㄺ": ("ㄹ", "ㄱ"), "ㄻ": ("ㄹ", "ㅁ"), "ㄼ": ("ㄹ", "ㅂ"), "ㄽ": ("ㄹ", "ㅅ"),
        "ㄾ": ("ㄹ", "ㅌ"), "ㄿ": ("ㄹ", "ㅍ"), "ㅀ": ("ㄹ", "ㅎ"),
        "ㅄ": ("ㅂ", "ㅅ")
    ]

    static let joinMedial = joinTable(compoundMedials)
    static let joinFinal = joinTable(compoundFinals)

    private static func joinTable(
        _ compounds: [Character: (Character, Character)]
    ) -> [Character: [Character: Character]] {
        var table: [Character: [Character: Character]] = [:]
        for (compound, (first, second)) in compounds {
            table[first, default: [:]][second] = compound
        }
        return table
    }

    static func isVowel(_ jamo: Character) -> Bool { medials.contains(jamo) }

    static func canBeFinal(_ jamo: Character) -> Bool { finals.contains(jamo) }

    static func syllable(initial: Character, medial: Character, final: Character?) -> Character {
        let i = UInt32(initials.firstIndex(of: initial)!)
        let m = UInt32(medials.firstIndex(of: medial)!)
        let f = UInt32(finals.firstIndex(of: final)!)
        let scalar = Unicode.Scalar(syllableBase + (i * 21 + m) * 28 + f)!
        return Character(scalar)
    }

    /// Splits a precomposed syllable (가–힣); nil for anything else.
    static func parts(of character: Character) -> (initial: Character, medial: Character, final: Character?)? {
        guard character.unicodeScalars.count == 1,
              let value = character.unicodeScalars.first?.value,
              value >= syllableBase, value < syllableBase + syllableCount
        else { return nil }
        let offset = Int(value - syllableBase)
        return (initials[offset / (21 * 28)], medials[(offset / 28) % 21], finals[offset % 28])
    }
}
