import Foundation

/// How two-set Korean reads keys: consonant and vowel keys, Shift, and the shape a
/// slip in Korean leaves (ㅁ사합니다). The script role of docs/language-framework.md §2.
extension Decider {
    /// The keys as Korean words are listed by: Shift only where it changes the jamo.
    static func koreanKeys(_ keys: some StringProtocol) -> String {
        String(keys.map { $0.isUppercase && !"QWERTOP".contains($0) ? Character($0.lowercased()) : $0 })
    }

    static func isConsonantKey(_ key: Character) -> Bool {
        !"yuiophjklbnm".contains(Character(key.lowercased()))
    }

    static func isVowelJamo(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x314F...0x3163).contains(value)
    }

    static func readsAsSlippedKorean(_ head: String) -> Bool {
        guard let keys = KeyStroke.keys(typed: head) else { return false }
        let reading = Array(TwoSetKorean.compose(keys))
        guard reading.count >= 2, let first = reading.first, ManualConversion.isLoneJamo(first), !isVowelJamo(first)
        else { return false }
        return !reading.dropFirst().contains(where: ManualConversion.isLoneJamo)
    }
}
