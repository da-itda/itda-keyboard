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

    /// Shift held a moment long while typing Korean: every capital on a key Shift does
    /// nothing to in two-set Korean starts a syllable (a consonant key with a vowel key
    /// after it), so the screen shows what it would without Shift (느김을 typed Smrladmf,
    /// 드릴꼐요 emflfRPDy). An abbreviation has a consonant or nothing after it (DNA의 is
    /// DNAdml, PC로 PCfh).
    static func onlyStrayShift(_ word: String) -> Bool {
        let keys = Array(word)
        var any = false
        for index in keys.indices where keys[index].isUppercase && !"QWERTOP".contains(keys[index]) {
            guard isConsonantKey(keys[index]), index + 1 < keys.count, keys[index + 1].isLowercase,
                  !isConsonantKey(keys[index + 1])
            else { return false }
            any = true
        }
        return any
    }

    /// Keys on a Korean screen that start no Korean word, but would start a common one with
    /// a key the person missed put back: gon (해ㅜ) for gown… (해주세요). A slip, not
    /// English; the word's end judges it whole. Never a missed first key: 해 for ㅐ would
    /// make every English word that reads as a lone vowel (you, pro) a Korean slip.
    public func missedKeyOfKorean(_ word: String) -> Bool {
        let keys = Array(Self.koreanKeys(word))
        guard keys.count >= 2, keys.allSatisfy({ $0.isASCII && $0.isLetter }),
              !koreanStarts.anyWord(startingWith: String(keys))
        else { return false }
        for index in 1..<keys.count {
            for key in "qwertyuiopasdfghjklzxcvbnmQWERTOP" {
                var variant = keys
                variant.insert(key, at: index)
                if commonKoreanStarts.anyWord(startingWith: String(variant)) { return true }
            }
        }
        return false
    }

    /// US keyboard keys next to each key, for a slip onto a neighbour.
    static let neighbourKeys: [Character: String] = [
        "q": "wa", "w": "qes", "e": "wrds", "r": "etfd", "t": "rygf", "y": "tuhg", "u": "yijh", "i": "uokj", "o": "iplk",
        "p": "ol", "a": "qswz", "s": "awedxz", "d": "serfcx", "f": "drtgvc", "g": "ftyhbv", "h": "gyujnb", "j": "huikmn",
        "k": "jiolm", "l": "kop", "z": "asx", "x": "zsdc", "c": "xdfv", "v": "cfgb", "b": "vghn", "n": "bhjm", "m": "njk",
    ]

    /// The common Korean word one slip away from `piece`, if there is one: a key left out,
    /// one more pressed, two the wrong way round, a neighbour pressed instead, Shift on a
    /// double-consonant key or off it. A slip typing Korean in Korean mode leaves broken
    /// jamo (ㄷ해ㅏㄴ for 대한, 명ㅇ이라고 for 명이라고) that may read as English keys
    /// (egoks); left as typed, it is the person's own typo to fix, not English to undo.
    public func koreanSlip(of piece: String) -> String? {
        let keys = Array(Self.koreanKeys(piece))
        guard keys.count >= 2, keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        func word(_ candidate: [Character]) -> String? {
            guard let strokes = KeyStroke.keys(typed: String(candidate)) else { return nil }
            let reading = TwoSetKorean.compose(strokes)
            guard !reading.contains(where: ManualConversion.isLoneJamo), isKoreanWord(reading) else { return nil }
            return reading
        }
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for index in keys.indices {
            var dropped = keys
            dropped.remove(at: index)
            if let found = word(dropped) { return found }
            if index + 1 < keys.count, keys[index] != keys[index + 1] {
                var swapped = keys
                swapped.swapAt(index, index + 1)
                if let found = word(swapped) { return found }
            }
            let lower = Character(keys[index].lowercased())
            var replacements = Array(Self.neighbourKeys[lower] ?? "")
            if "qwertop".contains(lower) { replacements.append(keys[index].isUppercase ? lower : Character(lower.uppercased())) }
            for other in replacements {
                var replaced = keys
                replaced[index] = other
                if let found = word(replaced) { return found }
            }
        }
        for index in 0...keys.count {
            for letter in letters {
                var inserted = keys
                inserted.insert(letter, at: index)
                if let found = word(inserted) { return found }
            }
        }
        return nil
    }

    /// A Korean word common enough for `koreanSlip`, or one with a particle or ending after
    /// it (명이라고: 명 and 이라고), as Korean writes most words.
    func isKoreanWord(_ reading: String) -> Bool {
        if koreanCount(reading) >= thresholds.slipKorean { return true }
        for length in 1...min(4, max(reading.count - 1, 1)) where reading.count > length {
            let tail = String(reading.suffix(length))
            // One syllable and one more is too little to go on (체에 is no word for cpp).
            guard length >= 2 || reading.count - length >= 2 else { continue }
            if JosaSplitter.isTail(tail), koreanCount(String(reading.dropLast(length))) >= thresholds.slipKorean { return true }
        }
        return false
    }

    static func readsAsSlippedKorean(_ head: String) -> Bool {
        guard let keys = KeyStroke.keys(typed: head) else { return false }
        let reading = Array(TwoSetKorean.compose(keys))
        guard reading.count >= 2, let first = reading.first, ManualConversion.isLoneJamo(first), !isVowelJamo(first)
        else { return false }
        return !reading.dropFirst().contains(where: ManualConversion.isLoneJamo)
    }
}
