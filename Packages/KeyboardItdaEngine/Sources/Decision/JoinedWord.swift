/// A word typed straight on to letters on screen: put into the middle of a line, or typed
/// with no space (필드가disable, cli를). Often it is part of a word whose start was typed long
/// before (셨다는 after 르, rk after wo), so it is converted only where what stands before it
/// and the word itself leave no doubt, and it teaches nothing.
///
/// Until 2026-12-24 such a word was never converted: it and the words typed again after a
/// conversion were a ninth of all words and two thirds of the finished words changed by hand.
extension Decider {
    /// - Parameter before: the line up to the word.
    /// - Returns: nil to leave the word as typed.
    public func joinedVerdict(word: String, trailing: String, before: String, screen: InputMode) -> Verdict? {
        guard let last = before.last, last.isLetter || last.isNumber,
              let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing) else { return nil }
        let own = verdict(word: word, trailing: trailing, screen: screen)
        return screen == .korean ? englishJoined(own) : koreanJoined(own, piece: String(piece), word: word, trailing: trailing, before: before)
    }

    /// English typed in Korean mode: a common word of three keys or more whose keys leave
    /// broken Korean (얀뮤ㅣㄷ), never whole syllables that may end a word (련 of 관련 is fus).
    private func englishJoined(_ own: Verdict) -> Verdict? {
        guard let plan = own.plan, [.commonWord, .knownWord, .token, .particle, .installed, .learned].contains(own.reason)
        else { return nil }
        let head = String(plan.insert.drop { !($0.isASCII && $0.isLetter) }.prefix { $0.isASCII && $0.isLetter })
        guard head.count >= 3, isSurelyEnglish(head), let keys = KeyStroke.keys(typed: head),
              TwoSetKorean.compose(keys).contains(where: ManualConversion.isLoneJamo) else { return nil }
        // Korean with a key hit twice (입력허|ㅈ지 is no wwl), or with any key too many in a word
        // of three (사용했다는|ㄷ해 may be 해 as well as ego).
        let typed = Array(head)
        for index in typed.indices where typed.count == 3 || (index > 0 && typed[index] == typed[index - 1]) {
            var once = typed
            once.remove(at: index)
            if let keys = KeyStroke.keys(typed: String(once)),
               koreanCount(TwoSetKorean.compose(keys)) >= thresholds.commonKorean { return nil }
        }
        return own
    }

    /// Korean typed in English mode, after Korean (진행dmf) or as the ending of English (clifmf).
    private func koreanJoined(_ own: Verdict, piece: String, word: String, trailing: String, before: String) -> Verdict? {
        let head = String(before.reversed().prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }.reversed())
        let toKorean = own.plan?.target == .korean ? own : nil
        guard !head.isEmpty else { return toKorean }
        // The rest of an English word (wo|rk), typed after its start.
        guard englishWords.count((head + piece).lowercased()) < thresholds.knownEnglish else { return nil }
        guard let keys = KeyStroke.keys(typed: piece) else { return nil }
        // A whole Korean word after a letter or two left over (g|gkskfmf is 하나를).
        if keys.count >= 5, [.commonWord, .knownWord, .noVowel].contains(own.reason), let toKorean { return toKorean }
        // The two together are English with a particle, and all of that is in the part typed now.
        let whole = verdict(word: head + word, trailing: trailing, screen: .english)
        if let plan = whole.plan, [.particle, .mixed].contains(whole.reason), plan.deleteCount <= word.count + trailing.count {
            return whole
        }
        if head.count >= 2 || head.allSatisfy({ $0.isNumber || $0.isUppercase }), keys.count >= 2,
           JosaSplitter.particles.contains(TwoSetKorean.compose(keys)),
           let plan = ManualConversion.plan(word: word, trailing: trailing, screen: .english, splitParticle: false) {
            return Verdict(plan: plan, reason: .particle, margin: own.margin)
        }
        return nil
    }
}
