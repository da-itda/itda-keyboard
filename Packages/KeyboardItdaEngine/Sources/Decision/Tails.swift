import Foundation

/// English with Korean after it (cps가, commit했어요): where to split, and what the
/// switch offers. The word-structure role of docs/language-framework.md §2; the tails
/// themselves are language data (JosaSplit.swift, LangPacks/ko-en/tails.tsv).
extension Decider {
    /// Whether the word is English for sure (`englishEvidence`), alone or before a particle,
    /// and reads as syllables too: ㅋㅋ, ㅠㅜ or mm alone stay faces.
    func readsAsEnglish(_ word: String, trailing: String) -> Bool {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece),
              TwoSetKorean.compose(keys).contains(where: { !ManualConversion.isLoneJamo($0) })
        else { return false }
        return (piece.count >= 4 && englishEvidence(String(piece)) == .known)
            || JosaSplitter.candidates(typed: String(piece)).contains { $0.head.count >= 3 && englishEvidence($0.head) == .known }
    }

    /// Where to split an English word from the Korean after it: before the tail whose head is
    /// English for sure, the commonest such head first (video로, not vid대로); else before the
    /// longest tail.
    /// The other tails (했어요, 들) take a head English for sure, of three keys or more, and a
    /// whole that is no Korean word (clago is 침해, not cla해) nor a listed English one.
    /// Nor a head that reads, in Korean, as one consonant left over and whole syllables after
    /// it: the start of a Korean word slipped (ㅁ사합니다 for 감사합니다); English typed in
    /// Korean mode leaves vowels or more jamo over (메ㅑ, 채ㅡㅡㅑㅅ) or makes syllables only (첸).
    /// After a number only the particles: 4년제, 3개월 are Korean counters.
    func preferredSplit(_ piece: String, afterDigit: Bool = false) -> JosaSplit? {
        let wholeIsKorean = KeyStroke.keys(typed: piece).map { koreanCount(TwoSetKorean.compose($0)) >= thresholds.commonKorean } ?? false
            || englishWords.count(piece.lowercased()) >= thresholds.knownEnglish  // or English (domingo is no domin해)
        // A name before 님 (채ㅗ쇼ㅛ님이: a user name and 님이) need only look English, where the
        // keys read as no Korean at all.
        let broken = KeyStroke.keys(typed: piece).map { TwoSetKorean.compose($0).contains(where: ManualConversion.isLoneJamo) } ?? false
        let candidates = JosaSplitter.candidates(typed: piece).filter { split in
            guard JosaSplitter.isMoreTail(split.josa) else { return true }
            guard !afterDigit else { return false }
            let evidence = englishEvidence(split.head)
            // An abbreviation in capitals is English however short (PC용, II형, CEO인).
            let capitals = split.head.contains { $0.isUppercase && !"QWERTOP".contains($0) }
            return !wholeIsKorean && split.head.count >= (capitals ? 2 : 3)
                && (capitals || !Self.readsAsSlippedKorean(split.head))
                && (evidence == .known || (broken && evidence == .pattern && split.josa.hasPrefix("님")))
        }
        // A common word before a shorter acronym-like piece, then the longer head (gdp는, not
        // g에는; video로, not vid대로); a tie keeps the longer tail, as the candidates come
        // (Schreibmax라는, not Schreibmaxfk는).
        func rank(_ split: JosaSplit) -> (Bool, Int) {
            let form = split.head.lowercased()
            // Common, not merely listed: ndm (65) is no reason to take n으로 for ndm로.
            let listed = englishWords.count(form) >= thresholds.commonEnglish || learned[form] == .english || fixedEnglish.contains(form)
            return (listed, listed ? split.head.count : 0)
        }
        var best: JosaSplit?
        for split in candidates where englishEvidence(split.head) == .known {
            if let current = best {
                let (l, n) = rank(split), (lc, nc) = rank(current)
                if (l && !lc) || (l == lc && n > nc) { best = split }
            } else {
                best = split
            }
        }
        return best ?? candidates.first
    }

    /// The keys of a word the person taught as English, when the rest is a particle after it
    /// (cps taught, cpsrk is cps가).
    func taughtEnglishHead(_ piece: String) -> Int? {
        JosaSplitter.candidates(typed: piece)
            .first { $0.head.count >= 2 && learned[$0.head.lowercased()] == .english }
            .map(\.head.count)
    }

    /// Where the switch splits `piece` into English and a Korean particle (cpsrk is cps가),
    /// and whether that is the likelier fix: taught so, or English for sure before the
    /// particle (taught, a program's name, a listed word, capitals). One whose head only
    /// looks English, or that is no Korean word either (cps, 첸), is offered after the whole
    /// word flipped; a head that reads as a Korean word is never split (tkrhkfmf is 사과를).
    public func particleSplit(_ piece: String) -> (headKeys: Int, first: Bool)? {
        let form = piece.lowercased()
        if let head = learnedMixed[form] { return (head, true) }
        guard learned[form] == nil, !dictionaryParticleLike.contains(form),
              let split = preferredSplit(piece).flatMap({ $0.head.count >= 2 ? $0 : nil })
                ?? JosaSplitter.candidates(typed: piece).first(where: { $0.head.count >= 2 })
        else { return nil }
        switch englishEvidence(split.head) {
        case .known: return (split.head.count, true)
        case .pattern: return (split.head.count, false)
        case .none:
            guard let keys = KeyStroke.keys(typed: split.head),
                  koreanWords.count(TwoSetKorean.compose(keys)) < thresholds.commonKorean
            else { return nil }
            return (split.head.count, false)
        }
    }
}
