import Foundation

/// Chat on purpose in Korean: ㅋㅋ, ㅠㅠ, ㅡㅡ, ㅇㅋ and their faces. A role every
/// language has (its own emoticons and shorthand); docs/language-framework.md §2.
extension Decider {
    /// Keys that type a consonant in two-set Korean.
    /// Consonants typed as chat (ㅋㅋㅋ, ㅇㅋ, ㄱㅅ): one consonant again and again, or a
    /// shorthand pair and its last consonant repeated. English a and e are consonant keys
    /// in Korean (was is ㅈㅁㄴ), so consonant keys alone are not chat.
    static let chatPairs: Set<String> = ["ㅇㅋ", "ㄱㅅ", "ㅈㅅ", "ㅊㅋ", "ㅇㅈ", "ㅎㅇ", "ㅂㅇ", "ㅅㄱ", "ㅁㅊ", "ㄹㅇ",
                                         "ㅈㄹ", "ㄱㄷ", "ㄴㄴ", "ㅇㅇ"]

    static func isChatShorthand(_ keys: String) -> Bool {
        let keys = Array(keys)
        guard let first = keys.first, keys.allSatisfy(isConsonantKey) else { return false }
        if keys.allSatisfy({ $0 == first }) { return true }
        guard keys.count >= 2, let strokes = KeyStroke.keys(typed: String(keys.prefix(2))) else { return false }
        return chatPairs.contains(TwoSetKorean.compose(strokes)) && keys.dropFirst(2).allSatisfy { $0 == keys[1] }
    }

    /// Jamo that chat repeats on their own: ㅋㅋ, ㅎㅎ, ㅠㅠ, ㅜㅜ, ㅡㅡ, ㅉㅉ, ㅇㅇ, ㄷㄷ.
    static let chatJamo: Set<Character> = ["ㅋ", "ㅎ", "ㅠ", "ㅜ", "ㅡ", "ㅉ", "ㅇ", "ㄷ"]

    /// Keys typed in Korean mode that read as chat: a run of one chat jamo twice or more,
    /// or a face (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ), alone or beside whole syllables (개꿀잼ㅋㅋ, ㅋㅋㅋ다,
    /// 감동.ㅠㅠ). Lone jamo anywhere else (ㅕㄹ연까지) is no chat.
    public static func isKoreanChat(_ typed: String) -> Bool {
        // The screen, as two-set Korean shows the keys; other characters as they are.
        var shown: [Character] = []
        var run = ""
        func flush() {
            if !run.isEmpty, let keys = KeyStroke.keys(typed: run) { shown += Array(TwoSetKorean.compose(keys)) }
            run = ""
        }
        for character in typed {
            if character.isASCII, character.isLetter { run.append(character) } else { flush(); shown.append(character) }
        }
        flush()
        var found = false
        var index = 0
        var left: [Character] = []
        while index < shown.count {
            let character = shown[index]
            guard chatJamo.contains(character) else {
                left.append(character)
                index += 1
                continue
            }
            var end = index
            while end + 1 < shown.count, shown[end + 1] == character { end += 1 }
            // A face: jamo, a mark or none, jamo (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ).
            let face = end == index && index + 2 < shown.count && ".,_^".contains(shown[index + 1])
                && chatJamo.contains(shown[index + 2])
            let pair = end == index && index + 1 < shown.count && "ㅠㅜ".contains(character)
                && "ㅠㅜ".contains(shown[index + 1])
            if end > index || face || pair {
                found = true
                index = face ? index + 3 : pair ? index + 2 : end + 1
            } else {
                left.append(character)
                index += 1
            }
        }
        return found && !left.contains(where: ManualConversion.isLoneJamo)
    }

    /// One chat jamo key over and over in lower case, as typed in English mode: zz (ㅋㅋ),
    /// ggg (ㅎㅎㅎ), bbb (ㅠㅠㅠ), nnn (ㅜㅜㅜ). Twice only for ㅋ: gg and bb are English
    /// often enough (good game, BB gun).
    static func isChatRun(_ typed: String) -> Bool {
        guard let first = typed.first, "zgbn".contains(first), typed.count >= (first == "z" ? 2 : 3) else { return false }
        return typed.allSatisfy { $0 == first }
    }

    /// Polite and plain sentence endings of speech, rare in the encyclopedia text.
    static let conversationalEndings = ["요", "죠", "니다", "니까"]
}
