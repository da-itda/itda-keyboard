/// Decides, at a word boundary, whether the word just typed was meant in the other language
/// (spec 5). "When in doubt, leave it" (spec 1.2): every rule below can only hold a
/// conversion back except the scores, and the scores need a clear margin.
public struct Decider: Sendable {
    public struct Thresholds: Sendable {
        /// Score margin (nats per key) that converts when the other reading is a known word.
        public var withWord = 0.4
        /// Margin that converts on the key pattern alone, for words no list has.
        public var withoutWord = 1.6
        /// Per-billion count above which a typed English word is left alone however Korean
        /// its keys look. wordfreq lists Korean typed in English mode too (`gk`, `rk`).
        public var commonEnglish = 2_000.0
        /// Count (in the Korean list's own scale) above which a Korean word is left alone.
        public var commonKorean = 3.0
        /// Below this an English word is not trusted as a word at all.
        public var knownEnglish = 20.0
        /// Fewer keys than this convert only from the person's own list (spec 5.2), except
        /// the next rule.
        public var minimumKeys = 3
        /// A two-key English word this common converts from broken Korean on screen (`of`
        /// shows as ㅐㄹ). Chat jamo stay: ㅋㅋ (zz), ㅎㅎ (gg), ㅇㅇ (dd) are far rarer.
        public var veryCommonEnglish = 200_000.0

        public init() {}
    }

    public enum Reason: String, Sendable {
        case learned = "학습"
        case tooShort = "짧음"
        case notALetterWord = "기호·숫자"
        case commonWord = "흔한 단어"
        case particle = "조사 분할"
        case knownWord = "사전 단어"
        case keyPattern = "키 패턴"
        case unclear = "애매함"
        case brokenWithoutParticle = "깨진 조합"
        case englishCapital = "영어 대문자"
        case command = "터미널 명령어"
    }

    public struct Verdict: Sendable {
        public let plan: ReplacementPlan?
        public let reason: Reason
        /// Korean score minus English score, nats per key.
        public let margin: Double
    }

    public var korean: KeyModel
    public var english: KeyModel
    public var koreanWords: Lexicon
    public var englishWords: Lexicon
    /// Words the person fixed by hand, by their lowercased keys: the language they meant.
    public var learned: [String: InputMode] = [:]
    /// Two-key shell commands, converted in a terminal although they are short: ㅊㅇ there
    /// is `cd`. Only ones whose keys never read as Korean in use: not ㅅㄱ (tr, 수고) or
    /// ㄹㅇ (fd, 레알), nor rm (그) or du (여).
    public var terminalCommands: Set<String> = ["cd", "ls", "mv", "ps", "df", "ll", "la", "ln",
                                                "bc", "fg", "bg", "wc", "rg", "jq"]
    public var thresholds = Thresholds()

    public init(korean: KeyModel, english: KeyModel, koreanWords: Lexicon, englishWords: Lexicon) {
        self.korean = korean
        self.english = english
        self.koreanWords = koreanWords
        self.englishWords = englishWords
    }

    /// - Parameters:
    ///   - word: the key buffer as US-typed text; `trailing` is the boundary typed after it.
    ///   - screen: the input mode the word was typed in.
    ///   - previousWasKorean: the language of the word before, nil when unknown. No particle
    ///     is split off after English: `New York` is not `New Yo가`.
    ///   - inTerminal: the word was typed in a terminal, where short commands are common.
    public func verdict(word: String, trailing: String, screen: InputMode,
                        previousWasKorean: Bool? = nil, inTerminal: Bool = false) -> Verdict {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return Verdict(plan: nil, reason: .notALetterWord, margin: 0) }
        var splitParticle = false
        let plan = { ManualConversion.plan(word: word, trailing: trailing, screen: screen, splitParticle: splitParticle) }
        let englishForm = String(piece).lowercased()
        let koreanForm = TwoSetKorean.compose(keys)
        let margin = korean.score(KeyModel.koreanKeys(piece)) - english.score(KeyModel.englishKeys(piece))
        func verdict(_ convert: Bool, _ reason: Reason) -> Verdict {
            Verdict(plan: convert ? plan() : nil, reason: reason, margin: margin)
        }

        if let meant = learned[englishForm] { return verdict(meant != screen, .learned) }

        let english = englishWords.count(englishForm)
        let koreanCount = koreanWords.count(koreanForm)
        let broken = koreanForm.contains(where: ManualConversion.isLoneJamo)

        if keys.count < thresholds.minimumKeys {
            if inTerminal, screen == .korean, broken, terminalCommands.contains(englishForm) {
                return verdict(true, .command)
            }
            let obvious = screen == .korean && broken && english >= thresholds.veryCommonEnglish
            return verdict(obvious, obvious ? .knownWord : .tooShort)
        }

        // Shift matters to two-set Korean on seven keys only, so a capital anywhere else
        // was typed for English: DNAdml is DNA의, not 움의.
        let englishCapital = piece.contains { $0.isUppercase && !"QWERTOP".contains($0) }

        // An English name with a Korean particle typed straight after it (spec 5.2.1).
        // The plan splits off the longest particle, so that is the one judged.
        // A particle straight after English is Korean, unless an English sentence is going
        // on (New Yorkrk). A head that only looks English must not make a listed English
        // word of the whole (woodwork is not woodwo가).
        if broken || englishCapital, english < thresholds.commonEnglish, previousWasKorean != false,
           let split = JosaSplitter.candidates(typed: String(piece)).first {
            let evidence = englishEvidence(split.head)
            if evidence == .known || (evidence == .pattern && english < thresholds.knownEnglish) {
                return verdict(true, .particle)
            }
        }
        // The whole can read as Korean too (slackeh is 님차도), so this needs more: a listed
        // English head and a whole that is a word in neither list. On a
        // Korean screen the head must also look English by its keys: 덱은 is not epr은.
        if !broken, previousWasKorean != false, english < thresholds.knownEnglish,
           koreanCount < thresholds.commonKorean,
           let split = JosaSplitter.candidates(typed: String(piece)).first,
           split.head.count >= thresholds.minimumKeys, englishEvidence(split.head) == .known,
           screen == .english || englishMargin(split.head) > thresholds.withWord {
            splitParticle = true
            return verdict(true, .particle)
        }

        switch screen {
        case .english:
            // The screen shows English; is it Korean typed in the wrong mode?
            if broken { return verdict(false, .brokenWithoutParticle) }
            if englishCapital { return verdict(false, .englishCapital) }
            if english >= thresholds.commonEnglish { return verdict(false, .commonWord) }
            if koreanCount >= thresholds.commonKorean, margin > thresholds.withWord,
               english < thresholds.knownEnglish {
                return verdict(true, .knownWord)
            }
            if margin > thresholds.withoutWord, english < thresholds.knownEnglish {
                return verdict(true, .keyPattern)
            }
            return verdict(false, .unclear)
        case .korean:
            // The screen shows Korean; is it English typed in the wrong mode?
            if koreanCount >= thresholds.commonKorean { return verdict(false, .commonWord) }
            if english >= thresholds.knownEnglish, broken || margin < -thresholds.withWord {
                return verdict(true, .knownWord)
            }
            if margin < -thresholds.withoutWord { return verdict(true, .keyPattern) }
            return verdict(false, .unclear)
        }
    }

    private enum Evidence { case none, pattern, known }

    /// How sure it is that the part before a particle is English: learned, listed or an
    /// acronym (known), or only keys that look English (pattern).
    private func englishEvidence(_ head: String) -> Evidence {
        let form = head.lowercased()
        if learned[form] == .english || englishWords.count(form) >= thresholds.knownEnglish { return .known }
        // An acronym (FM, DJ) is English by its capitals, whatever the lists say.
        if head.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }) { return .known }
        guard head.count >= 2 else { return .none }
        return englishMargin(head) > thresholds.withWord ? .pattern : .none
    }

    /// English score minus Korean score of `keys`, nats per key.
    private func englishMargin(_ keys: String) -> Double {
        english.score(KeyModel.englishKeys(keys)) - korean.score(KeyModel.koreanKeys(keys))
    }
}
