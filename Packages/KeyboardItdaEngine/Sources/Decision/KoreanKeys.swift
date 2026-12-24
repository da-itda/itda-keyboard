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

    /// Korean with Shift held a key early or long inside it: 않을까요 as dksgdmFrkdy (Shift
    /// for ㄲ came on the key before), 말씀은 as akFTmadms, 조장님께서 as whwkdslARptj. With the
    /// capitals Shift does nothing to taken off, and Shift moved on to the next key where it
    /// makes a double consonant, the keys are a Korean word. Only inside a word that starts
    /// in lower case: DNA의 is an abbreviation.
    func shiftSlip(of word: String) -> String? {
        let keys = Array(word)
        guard keys.count >= 4, keys[0].isLowercase, keys.allSatisfy({ $0.isASCII && $0.isLetter }),
              keys.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }),
              // A unit and a particle (dB이고, kV로) is none.
              !JosaSplitter.candidates(typed: word).contains(where: { $0.head.count == 2 && $0.head.last?.isUppercase == true })
        else { return nil }
        let plain = Array(Self.koreanKeys(word))
        var moved = plain
        for index in keys.indices.dropLast() where keys[index].isUppercase && !"QWERTOP".contains(keys[index]) {
            if "qwert".contains(plain[index + 1]) { moved[index + 1] = Character(plain[index + 1].uppercased()) }
        }
        for candidate in [plain, moved] {
            guard let strokes = KeyStroke.keys(typed: String(candidate)) else { continue }
            let reading = TwoSetKorean.compose(strokes)
            if !reading.contains(where: ManualConversion.isLoneJamo),
               isKoreanWord(reading, atLeast: thresholds.commonKorean) { return reading }
        }
        return nil
    }

    /// Whether keys no English list has are more likely Korean with two or three slips than
    /// English: they still make whole syllables (표녛ㄴ for 표현, 엇ㅂ나됴 for 없나요), where
    /// English typed in Korean mode falls apart into jamo (치ㅕㅁㅇㄷ for cluade).
    static func holdsTogether(_ koreanForm: String) -> Bool {
        let lone = koreanForm.filter(ManualConversion.isLoneJamo).count
        return lone * 3 <= koreanForm.count * 2
    }

    /// The space pressed one key early: the word before ends in the consonant this one is
    /// missing (못한ㄱ ㅓㅅ for 못한 것, 변경해야 핡 ㅓㅅ for 할 것). `before` is the line.
    func spaceCameEarly(before: String, word: String) -> Bool {
        guard word.count <= 5, word.allSatisfy(\.isLowercase), before.last == " ", let last = before.dropLast().last,
              let first = KeyStroke.keys(typed: String(word.prefix(1))).map(TwoSetKorean.compose)?.first, Self.isVowelJamo(first)
        else { return false }
        var missing: Character?
        if ManualConversion.isLoneJamo(last), !Self.isVowelJamo(last) {
            // Alone after a syllable: chat (ㅋㅋ, ㅎㅎ) ends in jamo too.
            guard let previous = before.dropLast(2).last?.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(previous)
            else { return false }
            missing = last
        } else if let value = last.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(value),
                  [3, 9].contains((value - 0xAC00) % 28) {
            missing = (value - 0xAC00) % 28 == 9 ? "ㄱ" : "ㅅ"
        }
        guard let missing, let key = "rRseEfaqQtTdwWczxvg".first(where: {
            KeyStroke.keys(typed: String($0)).map(TwoSetKorean.compose) == String(missing)
        }), let strokes = KeyStroke.keys(typed: String(key) + word) else { return false }
        let reading = TwoSetKorean.compose(strokes)
        return !reading.contains(where: ManualConversion.isLoneJamo)
            && (koreanCount(reading) >= thresholds.commonKorean || isKoreanWord(reading))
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
    func isKoreanWord(_ reading: String, atLeast: Double? = nil) -> Bool {
        let enough = atLeast ?? thresholds.slipKorean
        if koreanCount(reading) >= enough { return true }
        for length in 1...min(4, max(reading.count - 1, 1)) where reading.count > length {
            let tail = String(reading.suffix(length))
            // One syllable and one more is too little to go on (체에 is no word for cpp).
            guard length >= 2 || reading.count - length >= 2 else { continue }
            guard JosaSplitter.isTail(tail) else { continue }
            let stem = String(reading.dropLast(length))
            // 조장님께서: a person's title, 님, and the particle.
            if koreanCount(stem) >= enough || stem.count > 2 && stem.hasSuffix("님") && koreanCount(String(stem.dropLast())) >= enough {
                return true
            }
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
