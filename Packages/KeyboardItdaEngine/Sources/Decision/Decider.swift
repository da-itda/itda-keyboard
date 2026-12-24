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
        /// A two-key word typed in English mode converts when its Korean reading is this
        /// common and the keys are no English word: `sp` 네, `rm` 그, `dl` 이.
        public var commonShortKorean = 100.0
        /// In a Korean sentence, a broken word of four keys or fewer converts to English only
        /// when this common: fast Korean typing leaves broken words too.
        public var typoGuardEnglish = 1_000.0
        /// Switching while a word is typed: from this many keys, when this many prefixes in
        /// a row are sure (`surelyOtherLanguage`).
        public var switchMinimumKeys = 3
        public var switchRun = 2
        /// Also ask that the boundary would convert the keys as they stand.
        public var switchNeedsVerdict = false
        /// Switching from the first keys (`earlyOdds`): from `earlyFrom` to `earlyUntil`
        /// keys, when the other language is this many times e (log odds) more likely to
        /// start so. At 5, held-out words typed right switch 0.02% (Korean) and 0.04%
        /// (English, by use); typed in the wrong mode, Korean switches by its 2nd key 45%,
        /// 3rd 74%, English 62% and 73% (`langpack early`, 2026-10-28).
        public var earlyOdds = 5.0
        /// From the third key, and only on keys that start a word of the other language: from
        /// the second, a Korean slip switched 26–47% of the time (그러나 typed rfjsk switched at
        /// rf); now 6–11%, with as many words in the wrong mode switched while typed
        /// (`langpack typos`, 2026-11-02).
        public var earlyFrom = 3
        public var earlyUntil = 4
        /// The first keys switch only when they start a word of the other language as well.
        public var earlyNeedsStart = true
        /// A broken word on a Korean screen one slip from a Korean word this common is that
        /// word mistyped, left as typed (`koreanSlip`).
        public var slipKorean = 30.0
        /// An English head and a particle that are together a Korean word one key off (햇을,
        /// got을) stay Korean when the keys favour Korean by this much (slack도 is 0.27).
        public var typoWithParticle = 0.8
        /// Keys in no list that still read as syllables are English only past this margin:
        /// Korean with several slips scores 1.6–4.6 (`langpack judge` on real typing, 2026-12-24).
        /// Of 678 program names, 81% still convert after Korean at 4.5, 78% at 5, 89% without it.
        public var slipsMargin = 4.5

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
        case chat = "채팅 자모"
        case shortKorean = "짧은 한국어"
        case conversational = "대화체 어미"
        case token = "기호 낀 영어"
        case mixed = "영어+한국어"
        case installed = "설치된 프로그램"
        case noVowel = "모음 없는 키"
        case koreanTypo = "한국어 오타"
        /// The rules said one thing, the score with the word before another.
        case score = "점수"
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
    /// Words fixed by hand into English with Korean after it (cpsrk or 첸가 into cps가), by
    /// their lowercased keys: how many keys stay English.
    public var learnedMixed: [String: Int] = [:]
    /// Two-key shell commands, converted in a terminal although they are short: ㅊㅇ there
    /// is `cd`. Only ones whose keys never read as Korean in use: not ㅅㄱ (tr, 수고) or
    /// ㄹㅇ (fd, 레알), nor rm (그) or du (여).
    /// Names of programs on this Mac (Ghostty, KakaoTalk, flutterflow, brew commands):
    /// always English, as if learned, unless the switch taught otherwise. Set with `fix`.
    public private(set) var fixedEnglish: Set<String> = []

    /// Takes program names as fixed English, leaving out any whose keys spell a common
    /// Korean word (a program called `rkfk` would take 가라 away).
    /// - Returns: the names taken.
    @discardableResult
    public mutating func fix(_ names: some Sequence<String>) -> Set<String> {
        fixedEnglish = Set(names.map { $0.lowercased() }.filter { name in
            guard name.count >= 3, name.allSatisfy({ $0.isASCII && $0.isLetter }),
                  let strokes = KeyStroke.keys(typed: name)
            else { return false }
            let reading = TwoSetKorean.compose(strokes)
            return reading.contains(where: ManualConversion.isLoneJamo)
                || koreanWords.count(reading) < thresholds.commonKorean
        })
        return fixedEnglish
    }

    /// Two-letter English written in lower case that the English list leaves out because
    /// its keys spell common Korean (`co` 채, `fl` 리): never the short Korean rule's.
    public var shortEnglish: Set<String> = ["co", "ep", "du", "fl", "fm", "au", "ch", "cl", "cp", "gb", "xl",
                                            "qb", "ty", "cu", "fb", "db", "sb", "rp"]
    /// English words in a dictionary whose end reads as a particle (`york`, `dark`): never
    /// split, whatever comes before. Loaded from the pack's `en.dict`.
    public var dictionaryParticleLike: Set<String> = []
    public var terminalCommands: Set<String> = ["cd", "ls", "mv", "ps", "df", "ll", "la", "ln",
                                                "bc", "fg", "bg", "wc", "rg", "jq"]
    public var thresholds = Thresholds()
    /// The learned score over the rules' signals and the word before (`score.tsv`); nil
    /// leaves the rules alone.
    public var wordScore: WordScore?
    /// Log odds added to the score per input mode, from the person's fixes where they are
    /// typing now (`Adaptation.scoreOffset`).
    public var scoreOffsets: [InputMode: Double] = [:]

    /// How English words start, for telling from two keys that a word is no English.
    public var englishStarts: WordStarts
    /// The same for English in common use (200 per billion and up), for saying a word on a
    /// Korean screen was meant in English: a Korean typo starts some rare English word.
    public var commonEnglishStarts: WordStarts
    /// How Korean words start, as the keys that type them (`dkssud` for 안녕): ㅇㄷ냐 is
    /// the start of no Korean word, so it was typed for English (design).
    public var koreanStarts: WordStarts
    /// The same for Korean in common use (30 and up, `slipKorean`), for a key the person
    /// missed: gon starts no Korean word, but gown (해주…) starts a common one.
    public var commonKoreanStarts: WordStarts

    /// Words of chat the encyclopedia lists lack (넵, 웅, 헐): common Korean all the same.
    public var chatKorean: Set<String> = ["넵", "넹", "넵넵", "네넵", "네넹", "웅", "웅웅", "응응", "헐", "헉", "앗", "엇",
                                          "엥", "오키", "굿", "아하", "오호", "흠", "음", "넴", "녜", "옙", "예압", "ㅇㅋ"]

    public init(korean: KeyModel, english: KeyModel, koreanWords: Lexicon, englishWords: Lexicon) {
        self.korean = korean
        self.english = english
        self.koreanWords = koreanWords
        self.englishWords = englishWords
        englishStarts = WordStarts(englishWords.sortedWords())
        commonEnglishStarts = WordStarts(englishWords.sortedWords(minimumCount: 200))
        koreanStarts = WordStarts(koreanWords.sortedWords().compactMap { TwoSetKorean.decompose($0)?.typedText }.sorted())
        commonKoreanStarts = WordStarts(koreanWords.sortedWords(minimumCount: 30)
            .compactMap { TwoSetKorean.decompose($0)?.typedText }.sorted())
    }

    /// How common `word` is in Korean, chat words included.
    public func koreanCount(_ word: String) -> Double {
        chatKorean.contains(word) ? max(koreanWords.count(word), thresholds.commonKorean * 100) : koreanWords.count(word)
    }

    /// The rules' verdict, then the score over it where one is loaded: it may convert a word
    /// the rules left (to after English in Korean mode) or leave one they converted. Never
    /// over the safety rules (a learned word, an installed program, chat jamo), in a
    /// terminal, or after a closing mark, none of which it learned from.
    public func verdict(word: String, trailing: String, screen: InputMode,
                        previousWasKorean: Bool? = nil, inTerminal: Bool = false,
                        afterClosing: Bool = false) -> Verdict {
        let rules = ruleVerdict(word: word, trailing: trailing, screen: screen, previousWasKorean: previousWasKorean,
                                inTerminal: inTerminal, afterClosing: afterClosing)
        // Shift held by mistake and the word left Korean: not the score's to make English.
        if withoutStrayShift(word, screen: screen) != word, rules.plan == nil { return rules }
        guard let wordScore, !inTerminal, !afterClosing,
              ![.learned, .installed, .chat, .notALetterWord, .command, .koreanTypo].contains(rules.reason),
              let signals = signals(word: word, trailing: trailing, screen: screen, previousWasKorean: previousWasKorean,
                                    ruleConverts: rules.plan != nil)
        else { return rules }
        let probability = wordScore.probability(signals, offset: scoreOffsets[screen] ?? 0)
        let converts = rules.plan == nil ? probability >= wordScore.threshold : probability >= wordScore.keepBelow
        guard converts != (rules.plan != nil) else { return rules }
        if converts {
            // Two keys typed in English mode stay the rules' call: short English (co, ep,
            // rm) is too common to turn into 채, 데, 그 on the word before alone. One key
            // (ㅎ, ㅋ) is never the score's either.
            guard !(screen == .english && signals[13] == 1), signals[12] < 1 else { return rules }
            // A capital off the double-jamo keys typed in English mode was Shift for English
            // (el-Foqa), never Korean.
            guard signals[9] == 0 else { return rules }
            // Consonants alone in Korean mode (ㅊㅇ, ㄱㅅ) are chat shorthand; the examples
            // hold no chat.
            if screen == .korean, let keys = KeyStroke.keys(typed: word) {
                let reading = TwoSetKorean.compose(keys)
                guard !(reading.allSatisfy(ManualConversion.isLoneJamo) && !reading.contains(where: Self.isVowelJamo))
                else { return rules }
            }
            // A common Korean word with a capital in it is Shift held by mistake (잇는 as
            // dltSms), no English: the examples hold no stray Shift to learn that from.
            guard !(rules.reason == .commonWord && signals[8] == 1) else { return rules }
            // Nor a Korean word with a slip in it (ㄷ해ㅏㄴ for 대한).
            if screen == .korean, let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
               isKoreanTypo(String(piece)) {
                return rules
            }
            // An English head the pack knows keeps its particle apart (36cmdp is 36cm에).
            guard let plan = ManualConversion.plan(word: word, trailing: trailing, screen: screen,
                                                   splitParticle: signals[16] == 1)
            else { return rules }
            return Verdict(plan: plan, reason: .score, margin: rules.margin)
        }
        // A part of the word converted (B가, PC로, DNA의) is the rules' to keep: the score
        // only knows the word whole.
        guard ![.particle, .mixed, .englishCapital, .token].contains(rules.reason) else { return rules }
        return Verdict(plan: nil, reason: .score, margin: rules.margin)
    }

    /// - Parameters:
    ///   - word: the key buffer as US-typed text; `trailing` is the boundary typed after it.
    ///   - screen: the input mode the word was typed in.
    ///   - previousWasKorean: the language of the word before, nil when unknown. No particle
    ///     is split off after English: `New York` is not `New Yo가`.
    ///   - inTerminal: the word was typed in a terminal, where short commands are common.
    ///   - afterClosing: the word was typed straight after `)`, `]` or a quote, where a
    ///     particle is what follows in Korean (XIV)는).
    public func ruleVerdict(word: String, trailing: String, screen: InputMode,
                            previousWasKorean: Bool? = nil, inTerminal: Bool = false,
                            afterClosing: Bool = false) -> Verdict {
        // Judged without a Shift held by mistake, as long as that leaves it Korean: a word that
        // still comes out English had its capitals on purpose (Wi-Fi, Amaury의).
        let lowered = withoutStrayShift(word, screen: screen)
        if lowered != word {
            let verdict = rules(word: lowered, trailing: trailing, screen: screen, previousWasKorean: previousWasKorean,
                                inTerminal: inTerminal, afterClosing: afterClosing)
            if !(verdict.plan?.insert.contains(where: { $0.isASCII && $0.isLetter }) ?? false) { return verdict }
        }
        return rules(word: word, trailing: trailing, screen: screen, previousWasKorean: previousWasKorean,
                     inTerminal: inTerminal, afterClosing: afterClosing)
    }

    private func rules(word: String, trailing: String, screen: InputMode, previousWasKorean: Bool?, inTerminal: Bool,
                       afterClosing: Bool) -> Verdict {
        // ㅋㅋ, ㅠ_ㅠ, 개꿀잼ㅋㅋ, 감동.ㅠㅠ typed in Korean mode: chat, on purpose.
        // Not an English word, or one with a particle, whose Korean reading only looks like a
        // face (commandfmf is 채ㅡㅡ뭉를, command를).
        if screen == .korean, learned[word.lowercased()] == nil, Self.isKoreanChat(word), !readsAsEnglish(word, trailing: trailing) {
            return Verdict(plan: nil, reason: .chat, margin: 0)
        }
        if screen == .korean, learned[word.lowercased()] == nil, shiftSlip(of: word) != nil {
            return Verdict(plan: nil, reason: .koreanTypo, margin: 0)
        }
        if learned[word.lowercased()] == nil, let plan = tokenPlan(word: word, trailing: trailing, screen: screen) {
            return Verdict(plan: plan, reason: .token, margin: 0)
        }
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return Verdict(plan: nil, reason: .notALetterWord, margin: 0) }
        var splitParticle = false
        var tailKeys: Int?
        var splitHead: Int?
        let plan = {
            ManualConversion.plan(word: word, trailing: trailing, screen: screen, splitParticle: splitParticle,
                                  tailKeys: tailKeys, headKeys: splitHead)
        }
        let englishForm = String(piece).lowercased()
        let koreanForm = TwoSetKorean.compose(keys)
        let margin = korean.score(KeyModel.koreanKeys(piece)) - english.score(KeyModel.englishKeys(piece))
        func verdict(_ convert: Bool, _ reason: Reason) -> Verdict {
            Verdict(plan: convert ? plan() : nil, reason: reason, margin: margin)
        }

        if let meant = learned[englishForm] { return verdict(meant != screen, .learned) }
        // Taught as English with Korean after it, or a word taught English with a particle
        // after it: cps가 whether typed cpsrk or 첸가.
        if let head = learnedMixed[englishForm] ?? taughtEnglishHead(String(piece)),
           let mixed = ManualConversion.mixedPlan(word: word, trailing: trailing, screen: screen, headKeys: head) {
            return Verdict(plan: mixed, reason: .learned, margin: margin)
        }
        if fixedEnglish.contains(englishForm) { return verdict(screen == .korean, .installed) }

        let english = englishWords.count(englishForm)
        let koreanCount = koreanCount(koreanForm)
        let broken = koreanForm.contains(where: ManualConversion.isLoneJamo)
        // Shift matters to two-set Korean on seven keys only, so a capital anywhere else
        // was typed for English: DNAdml is DNA의, not 움의.
        let englishCapital = piece.contains { $0.isUppercase && !"QWERTOP".contains($0) }
        let afterDigit = ManualConversion.pieceFollowsDigit(word: word, trailing: trailing)
        // A Korean word with a slip in it, on a Korean screen: left as typed unless the English
        // is for sure (a common word, taught, a program, capitals). Asked only where a rule
        // would convert.
        var slipChecked: Bool?
        func koreanTypo() -> Bool {
            if let slipChecked { return slipChecked }
            let typo = screen == .korean && isKoreanTypo(String(piece))
            slipChecked = typo
            return typo
        }

        if afterClosing, screen == .english, !broken, JosaSplitter.particles.contains(koreanForm) {
            return verdict(true, .particle)
        }

        // ㅋㅋㅋ, ㅎㅎ, ㅠㅠ: chat, typed on purpose.
        if screen == .korean, koreanForm.count >= 2, koreanForm.allSatisfy(ManualConversion.isLoneJamo),
           Set(koreanForm).count == 1 {
            return verdict(false, .chat)
        }

        // ㅋㅋㅋ typed in English mode (zzz): chat after Korean. First in a line it waits
        // for the word after it (TypingSession), since zzz and gg are English chat too.
        if screen == .english, Self.isChatRun(String(piece)) {
            return verdict(previousWasKorean == true, .chat)
        }

        if keys.count < thresholds.minimumKeys {
            if inTerminal, screen == .korean, broken, terminalCommands.contains(englishForm) {
                return verdict(true, .command)
            }
            // DB, VS, I: Shift does nothing there in Korean mode. QR (ㅃㄲ): Shift on every key
            // and jamo that make nothing is an abbreviation too.
            if screen == .korean, englishCapital || (keys.count == 2 && piece.allSatisfy(\.isUppercase) && broken
                                                     && english >= thresholds.knownEnglish) {
                return verdict(true, .englishCapital)
            }
            // ㅐㅏ (ok), ㅖㄲ (PR): jamo with a vowel among them are never meant; Korean chat
            // shorthand is consonants (ㅇㅋ) or one vowel twice (ㅠㅠ).
            if screen == .korean, keys.count == 2, koreanForm.allSatisfy(ManualConversion.isLoneJamo),
               koreanForm.contains(where: Self.isVowelJamo), Set(koreanForm).count == 2,
               english >= thresholds.knownEnglish {
                return verdict(true, .knownWord)
            }
            // 네, 그, 이 typed in English mode; after a number, a counter or particle (5건, 3시).
            // Not with a capital (DB), not inside English, and not first on a terminal's line,
            // where `rm` is a command.
            // A particle on its own after a name or a number (keyboard-itda 가, 15로) is no
            // English either.
            let particle = JosaSplitter.particles.contains(koreanForm)
            if screen == .english, !broken, !englishCapital, english < thresholds.knownEnglish,
               !shortEnglish.contains(englishForm),
               previousWasKorean != false || afterDigit || particle,
               !(inTerminal && previousWasKorean == nil && !afterDigit),
               koreanCount >= (afterDigit ? thresholds.commonKorean : thresholds.commonShortKorean),
               !(afterDigit && englishForm == "th") {
                return verdict(true, .shortKorean)
            }
            // One key alone first on a terminal's line (ㅊ) is no command: left as typed. One
            // key alone is English only as a or I, or a capital (R): ㅅ is a slip, not t.
            let obvious = screen == .korean && broken && english >= thresholds.veryCommonEnglish
                && !(keys.count == 1 && inTerminal && previousWasKorean == nil)
                && (keys.count > 1 || ["a", "i"].contains(englishForm) || piece.first?.isUppercase == true)
            return verdict(obvious, obvious ? .knownWord : .tooShort)
        }

        // An English name with a Korean particle typed straight after it (spec 5.2.1).
        // The plan splits off the longest particle, so that is the one judged. A word in
        // the dictionary is never split (york is not yo가). A listed head splits after an
        // English word too (Claude Codefh is Claude Code로); a head that only looks English
        // needs no English sentence going on and no listed English whole (woodwork).
        let dictionaryWord = dictionaryParticleLike.contains(englishForm)
        // An English word and a Korean one, all in English mode: claudezhemrk is
        // claude코드가. Not when the whole reads as Korean (xorqork is 택배가).
        let mixedTail: Int? = screen == .english && english < thresholds.knownEnglish
            && koreanCount < thresholds.commonKorean && margin < thresholds.withWord && previousWasKorean != false
            ? mixedSplit(piece) : nil
        if broken || englishCapital, english < thresholds.commonEnglish, !dictionaryWord,
           let split = preferredSplit(String(piece), afterDigit: afterDigit),
           screen == .english || headCanBeEnglish(split.head, previousWasKorean: previousWasKorean) {
            splitHead = split.head.count
            let evidence = englishEvidence(split.head)
            // A slip reading is a mistake; a listed head with a particle (ssh에, not 노에 with a
            // key doubled) none, so a head in use beats it. Not two keys: ㅊㅇ가 is no cd가.
            // Two keys and a particle, one key off a common Korean word: ㅐㄴ가 is 내가, not os가.
            if screen == .korean, split.head.count == 2, split.head.allSatisfy(\.isLowercase), !isNamed(split.head),
               englishWords.count(split.head) < thresholds.commonEnglish * 5, previousWasKorean != false, let meant = koreanSlip(of: String(piece)),
               self.koreanCount(meant) >= thresholds.commonKorean * 10 {
                return verdict(false, .koreanTypo)
            }
            if evidence == .known, !koreanTypo() || isSurelyEnglish(split.head)
                || split.head.count >= 3 && englishWords.count(split.head.lowercased()) >= thresholds.commonEnglish / 2 {
                return verdict(true, .particle)
            }
            // A head that only looks English: a listed word with a Korean word after it
            // explains the keys better.
            if let mixedTail {
                tailKeys = mixedTail
                return verdict(true, .mixed)
            }
            if evidence == .pattern && english < thresholds.knownEnglish && previousWasKorean != false && !koreanTypo() {
                return verdict(true, .particle)
            }
        }
        // The whole can read as Korean too (slackeh is 님차도), so this needs more: a listed
        // English head and a whole that is a word in neither list. On a
        // Korean screen the head must also look English by its keys: 덱은 is not epr은.
        if !broken, !dictionaryWord, english < thresholds.knownEnglish,
           koreanCount < thresholds.commonKorean,
           let split = preferredSplit(String(piece), afterDigit: afterDigit),
           split.head.count >= thresholds.minimumKeys, englishEvidence(split.head) == .known,
           screen == .english || englishMargin(split.head) > thresholds.withWord,
           // A Korean word one key off whose first keys happen to be English: 햇을 is 했을,
           // not got을. English that is no chance of three keys (form을, cps를) is still split.
           !(koreanTypo() && margin > thresholds.typoWithParticle && !isNoChance(split.head)) {
            splitParticle = true
            splitHead = split.head.count
            return verdict(true, .particle)
        }

        if let mixedTail {
            tailKeys = mixedTail
            return verdict(true, .mixed)
        }

        // No English word is written without a vowel (spq, sms is SMS): keys that make
        // whole Korean syllables and no listed English are Korean.
        if noEnglishVowel(piece, screen: screen, inTerminal: inTerminal, previousWasKorean: previousWasKorean),
           koreanCount >= thresholds.commonKorean || margin > 0 {
            return verdict(true, .noVowel)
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
            // The lists come from encyclopedia text, which hardly says 왜요 or 했어요.
            if margin > 0, english < thresholds.knownEnglish, koreanForm.count >= 2,
               Self.conversationalEndings.contains(where: koreanForm.hasSuffix) {
                return verdict(true, .conversational)
            }
            return verdict(false, .unclear)
        case .korean:
            // The screen shows Korean; is it English typed in the wrong mode?
            if koreanCount >= thresholds.commonKorean { return verdict(false, .commonWord) }
            // Inside Korean, a short broken word is a typo more often than rare English: ㄴ지
            // is not swl.
            // Capitals were typed on purpose (MBC), so they are no typo.
            // First on a line, the same for keys no English list has (ㄱ솓 is no rthe).
            let rareInKorean = keys.count <= 4 && !englishCapital
                && (previousWasKorean == true && english < thresholds.typoGuardEnglish
                    || previousWasKorean == nil && english < thresholds.knownEnglish)
            if english >= thresholds.knownEnglish, broken || margin < -thresholds.withWord, !rareInKorean, !koreanTypo() {
                return verdict(true, .knownWord)
            }
            // Shift on a key it changes (ㄲ, ㅖ) in syllables that all hold: typed for
            // Korean, the Shift held a moment long (RPthr is 계속).
            let koreanShift = piece.contains { "QWERTOP".contains($0) } && !broken
            // Several slips at once: no one-key slip finds the word, but it still reads as syllables.
            if english < thresholds.knownEnglish, previousWasKorean != false, !englishCapital,
               margin > -thresholds.slipsMargin, Self.holdsTogether(koreanForm), !startsWithEnglishWord(englishForm),
               // npm을, json에서: a listed head with a particle is no slip.
               !(plan()?.insert.contains(where: { !$0.isASCII && $0.isLetter }) ?? false) {
                return verdict(false, .koreanTypo)
            }
            if margin < -thresholds.withoutWord, !(rareInKorean && broken), !koreanShift || english >= thresholds.knownEnglish {
                return verdict(!koreanTypo(), koreanTypo() ? .koreanTypo : .keyPattern)
            }
            return verdict(false, .unclear)
        }
    }

    /// Whether the word being typed reads like the other language on screen, though it may
    /// not be sure enough to convert: Korean mode showing broken jamo (ㅗ디ㅣ for hel…), or
    /// English mode showing keys that make whole Korean syllables and no English word
    /// (dkssud). For the label while typing; the person decides with the switch.
    public func looksMistyped(word: String, screen: InputMode) -> Bool {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: ""), piece.count >= 3,
              let keys = KeyStroke.keys(typed: piece)
        else { return false }
        let form = String(piece).lowercased()
        if learned[form] == screen { return false }
        var reading = TwoSetKorean.compose(keys)
        switch screen {
        case .korean:
            // A consonant at the end may yet start the next syllable (있ㄷ on the way to 있다).
            if let last = reading.last, ManualConversion.isLoneJamo(last), !Self.isVowelJamo(last) { reading.removeLast() }
            let lone = reading.filter(ManualConversion.isLoneJamo)
            return !lone.isEmpty && Set(lone).count > 1 || lone.contains(where: Self.isVowelJamo)
        case .english:
            guard !reading.contains(where: ManualConversion.isLoneJamo),
                  !piece.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) })
            else { return false }
            return englishWords.count(form) < thresholds.knownEnglish
                && korean.score(KeyModel.koreanKeys(piece)) - english.score(KeyModel.englishKeys(piece)) > thresholds.withWord
        }
    }

    /// How much more likely the other language is to start with these keys than this one,
    /// as natural-log odds from the two key models: no word list needed, so a word neither
    /// list has (a name, new slang) is judged by its keys. `bias` is added for the other
    /// language (the field, the person's own corrections there).
    public func earlyOdds(word: String, screen: InputMode, bias: Double = 0) -> Double {
        let korean = korean.logPrefixProbability(KeyModel.koreanKeys(word))
        let english = english.logPrefixProbability(KeyModel.englishKeys(word))
        return (screen == .korean ? english - korean : korean - english) + bias
    }

    /// The word being typed is the other language, told from its first keys: 2 to 4 keys
    /// whose other reading is far likelier. A word kept in this language (learned, or a
    /// program's name in English mode) that starts so is left alone.
    public func earlyOtherLanguage(word: String, screen: InputMode, bias: Double = 0) -> Bool {
        // A word taught as the other language switches as soon as its keys are all there, even
        // two (ㅖㅊ is PC), when they start no word of this language and no taught word of it.
        let form = word.lowercased()
        if word.count >= 2, word.allSatisfy({ $0.isASCII && $0.isLetter }), let meant = learned[form], meant != screen,
           !learned.contains(where: { $0.value == screen && $0.key.hasPrefix(form) }) {
            switch screen {
            case .korean: if !koreanStarts.anyWord(startingWith: Self.koreanKeys(word)) { return true }
            case .english: if !englishStarts.anyWord(startingWith: form) { return true }
            }
        }
        guard (thresholds.earlyFrom...thresholds.earlyUntil).contains(word.count),
              word.allSatisfy({ $0.isASCII && $0.isLetter })
        else { return false }
        // Korean mode: chat shorthand (ㅋㅋ, ㅇㅋ) is not English; Shift for a double consonant
        // (ㅉ in duW, 여쭤) is Korean, unless other capitals make it an abbreviation (PDF).
        // English mode: Shift on a key where it types no Korean (B, M) is a capital, so English.
        switch screen {
        case .korean:
            guard !Self.isChatShorthand(word),
                  !word.contains(where: { "QWERTOP".contains($0) })
                    || word.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) })
            else { return false }
        case .english: guard !word.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }) else { return false }
        }
        guard !learned.contains(where: { $0.value == screen && $0.key.hasPrefix(form) }),
              screen == .korean || !fixedEnglish.contains(where: { $0.hasPrefix(form) })
        else { return false }
        // The keys must start a word of the other language too: a slip in Korean makes keys no
        // Korean word starts with, but no English one either (대한 typed eoks, 그러나 rfjsk).
        if thresholds.earlyNeedsStart {
            switch screen {
            case .korean:
                guard commonEnglishStarts.anyWord(startingWith: form) || fixedEnglish.contains(where: { $0.hasPrefix(form) })
                        || learned.contains(where: { $0.value == .english && $0.key.hasPrefix(form) })
                else { return false }
            case .english:
                guard koreanStarts.anyWord(startingWith: Self.koreanKeys(word))
                        || learned.contains(where: { $0.value == .korean && $0.key.hasPrefix(form) })
                else { return false }
            }
        }
        return earlyOdds(word: word, screen: screen, bias: bias) >= thresholds.earlyOdds
    }

    /// Sure enough, before the word ends, that it is typed in the wrong mode to switch the
    /// input source now: keys no word of this language starts with and a word of the other
    /// does. Spec 1.2 still holds: the rest of the word is then
    /// typed in the other mode, and the switch takes it all back.
    public func surelyOtherLanguage(word: String, screen: InputMode, previousWasKorean: Bool?,
                                    inTerminal: Bool) -> Bool {
        guard word.count >= thresholds.switchMinimumKeys, cannotBeThisLanguage(word: word, screen: screen),
              let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: "")
        else { return false }
        // And they start a word of the other language: a slip (ㅏㄴ드 for 만드, thsi for
        // this) starts none.
        let form = String(piece).lowercased()
        // Nor the start of a word kept in this language: one learned (rkskek kept as typed),
        // or a program's name in English mode.
        guard !learned.contains(where: { $0.value == screen && $0.key.hasPrefix(form) }),
              screen == .korean || !fixedEnglish.contains(where: { $0.hasPrefix(form) })
        else { return false }
        switch screen {
        case .korean:
            guard !koreanStarts.anyWord(startingWith: Self.koreanKeys(piece)),
                  commonEnglishStarts.anyWord(startingWith: form) || fixedEnglish.contains(where: { $0.hasPrefix(form) })
                    || learned.contains(where: { $0.value == .english && $0.key.hasPrefix(form) })
            else { return false }
        case .english:
            guard koreanStarts.anyWord(startingWith: Self.koreanKeys(piece))
                    || learned.contains(where: { $0.value == .korean && $0.key.hasPrefix(form) })
            else { return false }
        }
        guard thresholds.switchNeedsVerdict else { return true }
        return verdict(word: word, trailing: " ", screen: screen, previousWasKorean: previousWasKorean,
                       inTerminal: inTerminal).plan != nil
    }

    /// Whether the word being typed can only be the other language, from its first keys:
    /// in Korean mode a vowel key with no consonant before it (no Korean word starts so:
    /// ㅔ is p), in English mode keys no English word starts with that read as Korean
    /// syllables (dk is 아). The chat vowels ㅠ, ㅜ, ㅡ alone or repeated do not count.
    public func cannotBeThisLanguage(word: String, screen: InputMode) -> Bool {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: ""),
              let keys = KeyStroke.keys(typed: piece)
        else { return false }
        let form = String(piece).lowercased()
        if learned[form] == screen { return false }
        let reading = TwoSetKorean.compose(keys)
        switch screen {
        case .korean:
            // Starts no Korean word but does an English one: ㅇㄷ냐 (desi…), 챙ㄷ (code…).
            // Chat shorthand is consonants only (ㅇㅋ), so a vowel key must be among them.
            if piece.count >= 2, piece.contains(where: { !Self.isConsonantKey($0) }),
               !koreanStarts.anyWord(startingWith: Self.koreanKeys(piece)),
               commonEnglishStarts.anyWord(startingWith: form) || fixedEnglish.contains(where: { $0.hasPrefix(form) })
                || learned.contains(where: { $0.value == .english && $0.key.hasPrefix(form) }) {
                return true
            }
            guard reading.contains(where: Self.isVowelJamo) else { return false }
            let lone = reading.filter(ManualConversion.isLoneJamo)
            if Set(lone).count == 1, lone.count == reading.count, "ㅠㅜㅡ".contains(lone.first!) { return false }
            return true
        case .english:
            guard piece.count >= 2, !piece.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }),
                  !reading.contains(where: Self.isVowelJamo)
            else { return false }
            // A consonant at the end may start the next syllable; any other lone jamo is no
            // Korean either.
            var settled = reading
            if let last = settled.last, ManualConversion.isLoneJamo(last) { settled.removeLast() }
            guard !settled.isEmpty, !settled.contains(where: ManualConversion.isLoneJamo) else { return false }
            return !englishStarts.anyWord(startingWith: form)
        }
    }

    /// Keys on an English screen with no English vowel (a e i o u y) that spell whole Korean
    /// syllables and are no listed English (gk 하, spq 넵): no English word is written so.
    /// Not with a capital (an acronym), and not first on a terminal's line (a command).
    private func noEnglishVowel(_ piece: Substring, screen: InputMode, inTerminal: Bool, previousWasKorean: Bool?) -> Bool {
        let form = piece.lowercased()
        guard screen == .english, piece.count >= 2, !piece.contains(where: \.isUppercase),
              !form.contains(where: { "aeiouy".contains($0) }),
              englishWords.count(form) < thresholds.knownEnglish, !shortEnglish.contains(form),
              !terminalCommands.contains(form), !(inTerminal && previousWasKorean == nil),
              let keys = KeyStroke.keys(typed: piece)
        else { return false }
        // fb로, cm의: an English word or abbreviation with a particle, which the rules for
        // those judge.
        if let split = JosaSplitter.candidates(typed: String(piece), particlesOnly: true).first,
           shortEnglish.contains(split.head.lowercased()) || englishEvidence(split.head) == .known {
            return false
        }
        return !TwoSetKorean.compose(keys).contains(where: ManualConversion.isLoneJamo)
    }

    /// Whether a word left as typed on an English screen (dj, rk) was Korean after all, now
    /// that the next word was surely Korean: whole syllables that are a common Korean word,
    /// and no common English word, name or word the person kept English.
    public func koreanInContext(_ word: String) -> Bool {
        let form = word.lowercased()
        guard !word.isEmpty, !word.contains(where: \.isUppercase), learned[form] != .english,
              !fixedEnglish.contains(form), !shortEnglish.contains(form),
              englishWords.count(form) < thresholds.commonEnglish,
              let keys = KeyStroke.keys(typed: word)
        else { return false }
        if Self.isChatRun(word) { return true }
        let reading = TwoSetKorean.compose(keys)
        guard !reading.contains(where: ManualConversion.isLoneJamo) else { return false }
        let count = koreanCount(reading)
        if JosaSplitter.particles.contains(reading) { return true }
        if keys.count <= 2 { return count >= thresholds.commonShortKorean }
        return count >= thresholds.commonKorean
            && korean.score(KeyModel.koreanKeys(word)) > english.score(KeyModel.englishKeys(word))
    }

    /// Whether the part before a particle on a Korean screen may be English: a letter on
    /// its own is no word (ㄱ으로 is no r으로), and inside Korean a short head must be a
    /// common word, as a broken word is (ㄱ제를 is no rwp를).
    private func headCanBeEnglish(_ head: String, previousWasKorean: Bool?) -> Bool {
        let form = head.lowercased()
        if learned[form] == .english || fixedEnglish.contains(form) { return true }
        if head.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }) { return true }
        guard head.count >= 2 else { return false }
        if previousWasKorean != false, head.count <= 4 { return englishWords.count(form) >= thresholds.typoGuardEnglish }
        return true
    }

    /// Where an English word ends and a Korean one starts in keys typed all in English mode:
    /// the longest listed head whose rest is a common Korean word of two syllables or more
    /// (ghost|tyrk, 쇼가, is not one). The keys of the Korean part.
    private func mixedSplit(_ piece: Substring) -> Int? {
        guard piece.count >= 7 else { return nil }
        for headLength in stride(from: piece.count - 4, through: 3, by: -1) {
            let head = String(piece.prefix(headLength)), tail = piece.suffix(piece.count - headLength)
            guard let tailStrokes = KeyStroke.keys(typed: tail) else { continue }
            let tailReading = TwoSetKorean.compose(tailStrokes)
            guard tailReading.count >= 2, !tailReading.contains(where: ManualConversion.isLoneJamo),
                  koreanWords.count(tailReading) >= thresholds.commonShortKorean,
                  englishEvidence(head) == .known
            else { continue }
            return tail.count
        }
        return nil
    }

    /// Units written straight after a number: kept English (4m, 60cm, 5th, 3pm).
    public var units: Set<String> = [
        "km", "cm", "mm", "nm", "um", "m", "kg", "mg", "g", "t", "ml", "l", "cc", "kb", "mb", "gb", "tb", "pb",
        "bit", "bits", "byte", "bytes", "px", "pt", "em", "rem", "dpi", "ppi", "ms", "s", "sec", "min", "h", "hr",
        "hrs", "d", "w", "y", "hz", "khz", "mhz", "ghz", "rpm", "fps", "mph", "kph", "kmh", "kw", "mw", "kwh", "v",
        "a", "mah", "lb", "lbs", "oz", "ft", "in", "yd", "mi", "gal", "am", "pm", "th", "st", "nd", "rd", "k", "x",
        "p", "b", "f", "c", "usd", "krw", "eur", "jpy", "btc", "eth", "years", "days", "hours", "minutes", "times"
    ]

    /// A word made of parts, read part by part: letters split by digits or symbols
    /// (`ㅜㄷㅌㅅ.ㅓㄴ` next.js, `ㅍ2로` v2로, `wp229eo` 제229대, `1990sus` 1990년), or a
    /// capital abbreviation against Korean (`ㅁ급` A급, `gksalFTA` 한미FTA). Each part
    /// keeps its language or flips on its own; nil when nothing flips, when the word is
    /// one plain part (the piece rules judge those), or when a part is unclear.
    private func tokenPlan(word: String, trailing: String, screen: InputMode) -> ReplacementPlan? {
        guard word.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return nil }
        // A capitalised English word is one English word, a name or a sentence's first: not
        // an abbreviation and the rest (Can typed in Korean mode was C무). Shift on QWERTOP
        // types a Korean double consonant (To is 쌔), so those are left to the rules below.
        if screen == .korean, word.count >= 2, let first = word.first, first.isUppercase, !"QWERTOP".contains(first),
           word.dropFirst().allSatisfy(\.isLowercase), englishWords.count(word.lowercased()) >= thresholds.commonEnglish {
            return ManualConversion.plan(word: word, trailing: trailing, screen: .korean)
        }
        // Letter runs and what lies between them, in order.
        var parts: [(text: String, letters: Bool)] = []
        for character in word {
            let letter = character.isLetter
            if let last = parts.last, last.letters == letter {
                parts[parts.count - 1].text.append(character)
            } else {
                parts.append((String(character), letter))
            }
        }
        // A capital abbreviation inside a run is a part of its own: FTA in gksalFTA, D in
        // Dchwja. Shift on QWERTOP types Korean double consonants (ㄲ is R), so a run of
        // capitals counts only with a letter outside them.
        func isAbbreviation(_ text: String) -> Bool {
            text.allSatisfy(\.isUppercase) && text.contains { !"QWERTOP".contains($0) }
        }
        var split: [(text: String, letters: Bool)] = []
        for part in parts {
            guard part.letters else { split.append(part); continue }
            var pieces: [String] = []
            var current = "", currentIsCapital = false
            for character in part.text {
                let capital = character.isUppercase
                if !current.isEmpty, capital != currentIsCapital {
                    pieces.append(current)
                    current = ""
                }
                current.append(character)
                currentIsCapital = capital
            }
            pieces.append(current)
            // Join back what is no abbreviation: 잠깐 (wkaRks) stays one run. One capital
            // consonant inside a word before a vowel key starts a Korean syllable, Shift held
            // by mistake (dltSms is 잇는, Shift does nothing on S): no abbreviation either. At
            // the start of a word a capital is a name's (Dick, Claus).
            func strayShift(at index: Int) -> Bool {
                guard index > 0, index + 1 < pieces.count, pieces[index].count == 1,
                      let next = pieces[index + 1].first, next.isLowercase
                else { return false }
                return Self.isConsonantKey(pieces[index].first!) && !Self.isConsonantKey(next)
            }
            var joined: [String] = []
            for (index, piece) in pieces.enumerated() {
                let stray = strayShift(at: index) || strayShift(at: index - 1)
                if let last = joined.last, stray || (!isAbbreviation(piece) && !isAbbreviation(last)) {
                    joined[joined.count - 1] += piece
                } else {
                    joined.append(piece)
                }
            }
            split += joined.map { ($0, true) }
        }
        let runs = split.indices.filter { split[$0].letters }
        guard !runs.isEmpty, split.count > 1 else { return nil }
        // One word with punctuation around it (ㅁ사합니다.) is the piece rules' to judge.
        if runs.count == 1, split.allSatisfy({ $0.letters || $0.text.allSatisfy { ".,-_".contains($0) } }) {
            return nil
        }
        // Chat with punctuation (ㅋㅋ., ㅠㅠ!) stays.
        if runs.count == 1, let strokes = KeyStroke.keys(typed: split[runs[0]].text) {
            let reading = TwoSetKorean.compose(strokes)
            if reading.count >= 2, reading.allSatisfy(ManualConversion.isLoneJamo), Set(reading).count == 1 { return nil }
        }

        var out = "", flipped = false, lastTarget = screen
        for (index, part) in split.enumerated() {
            guard part.letters, let strokes = KeyStroke.keys(typed: part.text) else {
                out += part.text
                continue
            }
            let reading = TwoSetKorean.compose(strokes)
            let broken = reading.contains(where: ManualConversion.isLoneJamo)
            let lower = part.text.lowercased()
            let englishCount = englishWords.count(lower)
            let koreanWord = koreanWords.count(reading) >= thresholds.commonKorean
                || JosaSplitter.particles.contains(reading)
            let afterDigit = index > 0 && split[index - 1].text.last?.isNumber == true
            let isLast = index == runs.last
            let english: Bool
            switch screen {
            case .korean:
                // The screen shows `reading`.
                // A Korean word on screen stays, English or not (1990년: `sus` is English too).
                if isAbbreviation(part.text) {
                    english = true
                } else if !broken, koreanWord {
                    english = false
                } else if afterDigit && units.contains(lower) {
                    english = true
                } else if broken, !(afterDigit && preferredSplit(part.text, afterDigit: true).map { units.contains($0.head.lowercased()) } == true),
                          isKoreanTypo(part.text) {
                    // A Korean word with a slip (1명ㅇ이라고): the person's typo, left.
                    return nil
                } else if broken && (englishCount >= thresholds.knownEnglish || part.text.count <= 2
                                     || englishMargin(part.text) > thresholds.withWord) {
                    // Broken and English-looking: a Korean typo is broken too.
                    english = true
                } else if broken, isLast, let josa = preferredSplit(part.text, afterDigit: afterDigit),
                          TwoSetKorean.compose(KeyStroke.keys(typed: josa.head) ?? []).contains(where: ManualConversion.isLoneJamo) {
                    english = true
                } else if englishCount >= thresholds.knownEnglish {
                    english = true
                } else {
                    return nil
                }
                if english, isLast, let josa = preferredSplit(part.text, afterDigit: afterDigit),
                   TwoSetKorean.compose(KeyStroke.keys(typed: josa.head) ?? []).contains(where: ManualConversion.isLoneJamo) {
                    // keyboard-itda가: the particle at the end stays Korean.
                    out += josa.head + josa.josa
                    flipped = true
                    lastTarget = .korean
                    continue
                }
                out += english ? part.text : reading
                if english { flipped = true }
                lastTarget = english ? .english : .korean
            case .english:
                // The screen shows the keys.
                let korean: Bool
                if afterDigit, units.contains(lower) {
                    korean = false
                } else if isAbbreviation(part.text) {
                    korean = false
                } else if !broken, koreanWord,
                          reading.count >= 2 || afterDigit || JosaSplitter.particles.contains(reading),
                          afterDigit || englishCount < thresholds.knownEnglish
                            || (isLast && index > 0 && JosaSplitter.particles.contains(reading)),
                          !part.text.contains(where: \.isUppercase) || part.text.count > 1 {
                    korean = true
                } else if broken || englishCount >= thresholds.knownEnglish || part.text.count <= 2 {
                    korean = false
                } else {
                    return nil
                }
                out += korean ? reading : part.text
                if korean { flipped = true }
                lastTarget = korean ? .korean : .english
            }
        }
        guard flipped else { return nil }
        // Only what changes is retyped: 17qnxj deletes qnxj, not 17.
        let shown = screen == .korean ? TypingSession.reading(word, .korean) : word
        let kept = zip(shown, out).prefix { $0 == $1 }.count
        return ReplacementPlan(deleteCount: shown.count - kept + trailing.count,
                               expectedOnScreen: String(shown.dropFirst(kept)) + trailing,
                               insert: String(out.dropFirst(kept)) + trailing, target: lastTarget)
    }

    enum Evidence { case none, pattern, known }

    /// Keys on a Korean screen that are a Korean word with one slip, and English for sure
    /// neither by capitals nor by being common, taught, a program or a command. Four keys at
    /// least: a shorter word is near too much Korean (cpp is one key from 체, ssh from 노).
    func isKoreanTypo(_ piece: String) -> Bool {
        let form = piece.lowercased()
        guard piece.count >= 4, learned[form] == nil, !fixedEnglish.contains(form), !terminalCommands.contains(form)
        else { return false }
        return !piece.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) })
            && englishWords.count(form) < thresholds.commonEnglish && koreanSlip(of: piece) != nil
    }

    /// A name made on a common English word of five letters or more (ghost in ghostty).
    func startsWithEnglishWord(_ form: String) -> Bool {
        form.count > 5 && (5..<form.count).contains { englishWords.count(String(form.prefix($0))) >= thresholds.commonEnglish }
    }

    /// A name whatever the keys look like: taught, a program's, or a command.
    func isNamed(_ head: String) -> Bool {
        let form = head.lowercased()
        return learned[form] == .english || fixedEnglish.contains(form) || terminalCommands.contains(form)
    }

    /// English before a particle that a Korean slip seldom makes: a name, a common word of
    /// four letters or more, or an abbreviation in use (no vowel: cps, sns). Three keys with a
    /// vowel are half a Korean syllable or two too often (got, fur, fir).
    func isNoChance(_ head: String) -> Bool {
        let form = head.lowercased()
        return isNamed(head) || englishWords.count(form) >= thresholds.commonEnglish
            && (form.count >= 4 || !form.contains(where: { "aeiouy".contains($0) }))
    }

    /// English for sure whatever the keys look like: taught, a program's name, a command
    /// of three keys or more (ssh에 is no 노에 typo), common, or an abbreviation in capitals.
    func isSurelyEnglish(_ head: String) -> Bool {
        let form = head.lowercased()
        return learned[form] == .english || fixedEnglish.contains(form)
            || (form.count >= 3 && terminalCommands.contains(form))
            || englishWords.count(form) >= thresholds.commonEnglish
            || head.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) })
    }

    /// `word` with the capitals of Shift held by mistake while typing Korean taken off
    /// (`onlyStrayShift`), when the keys make whole syllables and no English word.
    func withoutStrayShift(_ word: String, screen: InputMode) -> String {
        guard screen == .korean, word.count >= 4, Self.onlyStrayShift(word), englishWords.count(word.lowercased()) < thresholds.knownEnglish,
              learned[word.lowercased()] == nil
        else { return word }
        let lowered = Self.koreanKeys(word)
        let letters = lowered.split(whereSeparator: { !($0.isASCII && $0.isLetter) })
        guard letters.allSatisfy({ run in
            KeyStroke.keys(typed: run).map { !TwoSetKorean.compose($0).contains(where: ManualConversion.isLoneJamo) } ?? false
        }) else { return word }
        return lowered
    }

    /// How sure it is that the part before a particle is English: learned, listed or an
    /// acronym (known), or only keys that look English (pattern).
    func englishEvidence(_ head: String) -> Evidence {
        let form = head.lowercased()
        if learned[form] == .english || fixedEnglish.contains(form) { return .known }
        // Shift on a double-consonant key inside lower case, and no other capital, is Korean
        // (ㄲ in dlR는, ㅆ in dpT는); a name starts with its capital (OpenWrt), an abbreviation
        // has others (IgE), and common English may have one (iPhone).
        if head.contains(where: { "QWERTOP".contains($0) }), head.first?.isLowercase == true,
           !head.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }),
           head != "kW", form.count < 4 || englishWords.count(form) < thresholds.commonEnglish { return .none }
        if englishWords.count(form) >= thresholds.knownEnglish { return .known }
        // An acronym (FM, DJ) is English by its capitals, whatever the lists say.
        if head.contains(where: { $0.isUppercase && !"QWERTOP".contains($0) }) { return .known }
        guard head.count >= 2 else { return .none }
        return englishMargin(head) > thresholds.withWord ? .pattern : .none
    }

    /// English score minus Korean score of `keys`, nats per key.
    func englishMargin(_ keys: String) -> Double {
        english.score(KeyModel.englishKeys(keys)) - korean.score(KeyModel.koreanKeys(keys))
    }
}
