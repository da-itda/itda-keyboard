using System.Text;

namespace KeyboardItda.Engine;

/// <summary>
/// Decides, at a word boundary, whether the word just typed was meant in the other language
/// (spec 5). "When in doubt, leave it" (spec 1.2): every rule below can only hold a
/// conversion back except the scores, and the scores need a clear margin. A port of the
/// Swift engine's Decider, rule for rule and in the same order.
/// </summary>
public sealed partial class Decider
{
    public sealed class Thresholds
    {
        /// <summary>Score margin (nats per key) that converts when the other reading is a known word.</summary>
        public double WithWord = 0.4;
        /// <summary>Margin that converts on the key pattern alone, for words no list has.</summary>
        public double WithoutWord = 1.6;
        /// <summary>Per-billion count above which a typed English word is left alone however Korean its keys look.</summary>
        public double CommonEnglish = 2_000.0;
        /// <summary>Count (in the Korean list's own scale) above which a Korean word is left alone.</summary>
        public double CommonKorean = 3.0;
        /// <summary>Below this an English word is not trusted as a word at all.</summary>
        public double KnownEnglish = 20.0;
        /// <summary>Fewer keys than this convert only from the person's own list (spec 5.2), except the next rule.</summary>
        public int MinimumKeys = 3;
        /// <summary>A two-key English word this common converts from broken Korean on screen (<c>of</c> shows as ㅐㄹ).</summary>
        public double VeryCommonEnglish = 200_000.0;
        /// <summary>A two-key word typed in English mode converts when its Korean reading is this common.</summary>
        public double CommonShortKorean = 100.0;
        /// <summary>In a Korean sentence, a broken word of four keys or fewer converts to English only when this common.</summary>
        public double TypoGuardEnglish = 1_000.0;
        /// <summary>Switching while a word is typed: from this many keys, when this many prefixes in a row are sure.</summary>
        public int SwitchMinimumKeys = 3;
        public int SwitchRun = 2;
        /// <summary>Also ask that the boundary would convert the keys as they stand.</summary>
        public bool SwitchNeedsVerdict;
        /// <summary>Switching from the first keys (<see cref="EarlyOdds"/>): from <c>EarlyFrom</c> to
        /// <c>EarlyUntil</c> keys, when the other language is this many times e (log odds) more likely to start so.</summary>
        public double EarlyOddsThreshold = 5.0;
        public int EarlyFrom = 2;
        public int EarlyUntil = 4;

        public Thresholds Copy() => (Thresholds)MemberwiseClone();
    }

    public enum Reason
    {
        Learned, TooShort, NotALetterWord, CommonWord, Particle, KnownWord, KeyPattern, Unclear,
        BrokenWithoutParticle, EnglishCapital, Command, Chat, ShortKorean, Conversational, Token,
        Mixed, Installed, NoVowel,
        /// <summary>The rules said one thing, the score with the word before another.</summary>
        Score,
    }

    /// <summary>The labels the Mac's logs and tools use for each reason.</summary>
    public static string Label(Reason reason) => reason switch
    {
        Reason.Learned => "학습", Reason.TooShort => "짧음", Reason.NotALetterWord => "기호·숫자",
        Reason.CommonWord => "흔한 단어", Reason.Particle => "조사 분할", Reason.KnownWord => "사전 단어",
        Reason.KeyPattern => "키 패턴", Reason.Unclear => "애매함", Reason.BrokenWithoutParticle => "깨진 조합",
        Reason.EnglishCapital => "영어 대문자", Reason.Command => "터미널 명령어", Reason.Chat => "채팅 자모",
        Reason.ShortKorean => "짧은 한국어", Reason.Conversational => "대화체 어미", Reason.Token => "기호 낀 영어",
        Reason.Mixed => "영어+한국어", Reason.Installed => "설치된 프로그램", Reason.NoVowel => "모음 없는 키",
        Reason.Score => "점수", _ => reason.ToString(),
    };

    /// <param name="Margin">Korean score minus English score, nats per key.</param>
    public sealed record Verdict(ReplacementPlan? Plan, Reason Reason, double Margin);

    public KeyModel Korean { get; }
    public KeyModel English { get; }
    public Lexicon KoreanWords { get; }
    public Lexicon EnglishWords { get; }
    /// <summary>Words the person fixed by hand, by their lowercased keys: the language they meant.</summary>
    public Dictionary<string, InputMode> Learned { get; set; } = new(StringComparer.Ordinal);
    /// <summary>Words fixed by hand into English with Korean after it (cpsrk or 첸가 into cps가), by
    /// their lowercased keys: how many keys stay English.</summary>
    public Dictionary<string, int> LearnedMixed { get; set; } = new(StringComparer.Ordinal);
    /// <summary>Names of programs on this computer: always English, as if learned, unless the switch taught otherwise. Set with <see cref="Fix"/>.</summary>
    public HashSet<string> FixedEnglish { get; private set; } = new(StringComparer.Ordinal);
    /// <summary>Two-letter English written in lower case that the English list leaves out because its keys spell common Korean.</summary>
    public HashSet<string> ShortEnglish { get; set; } = new(["co", "ep", "du", "fl", "fm", "au", "ch", "cl", "cp", "gb", "xl",
                                                              "qb", "ty", "cu", "fb", "db", "sb", "rp"], StringComparer.Ordinal);
    /// <summary>English words in a dictionary whose end reads as a particle (<c>york</c>, <c>dark</c>): never split. From the pack's <c>en.dict</c>.</summary>
    public HashSet<string> DictionaryParticleLike { get; set; } = new(StringComparer.Ordinal);
    public HashSet<string> TerminalCommands { get; set; } = new(["cd", "ls", "mv", "ps", "df", "ll", "la", "ln",
                                                                  "bc", "fg", "bg", "wc", "rg", "jq"], StringComparer.Ordinal);
    public Thresholds Limits { get; set; } = new();
    /// <summary>The learned score over the rules' signals and the word before (<c>score.tsv</c>); null leaves the rules alone.</summary>
    public WordScore? WordScoreModel { get; set; }
    /// <summary>Log odds added to the score per input mode, from the person's fixes where they are typing now.</summary>
    public Dictionary<InputMode, double> ScoreOffsets { get; set; } = [];

    /// <summary>How English words start, for telling from two keys that a word is no English.</summary>
    public WordStarts EnglishStarts { get; }
    /// <summary>The same for English in common use (200 per billion and up).</summary>
    public WordStarts CommonEnglishStarts { get; }
    /// <summary>How Korean words start, as the keys that type them (<c>dkssud</c> for 안녕).</summary>
    public WordStarts KoreanStarts { get; }

    /// <summary>Words of chat the encyclopedia lists lack (넵, 웅, 헐): common Korean all the same.</summary>
    public HashSet<string> ChatKorean { get; set; } = new(["넵", "넹", "넵넵", "네넵", "네넹", "웅", "웅웅", "응응", "헐", "헉", "앗", "엇",
                                                           "엥", "오키", "굿", "아하", "오호", "흠", "음", "넴", "녜", "옙", "예압", "ㅇㅋ"], StringComparer.Ordinal);

    public Decider(KeyModel korean, KeyModel english, Lexicon koreanWords, Lexicon englishWords)
    {
        Korean = korean;
        English = english;
        KoreanWords = koreanWords;
        EnglishWords = englishWords;
        EnglishStarts = new WordStarts(englishWords.SortedWords());
        CommonEnglishStarts = new WordStarts(englishWords.SortedWords(200));
        var koreanKeys = koreanWords.SortedWords()
            .Select(w => TwoSetKorean.Decompose(w))
            .Where(k => k is not null)
            .Select(k => KeyStroke.TypedText(k!))
            .ToList();
        koreanKeys.Sort(StringComparer.Ordinal);
        KoreanStarts = new WordStarts(koreanKeys);
    }

    private Decider(Decider other)
    {
        Korean = other.Korean;
        English = other.English;
        KoreanWords = other.KoreanWords;
        EnglishWords = other.EnglishWords;
        EnglishStarts = other.EnglishStarts;
        CommonEnglishStarts = other.CommonEnglishStarts;
        KoreanStarts = other.KoreanStarts;
        Learned = new Dictionary<string, InputMode>(other.Learned, StringComparer.Ordinal);
        LearnedMixed = new Dictionary<string, int>(other.LearnedMixed, StringComparer.Ordinal);
        FixedEnglish = new HashSet<string>(other.FixedEnglish, StringComparer.Ordinal);
        ShortEnglish = new HashSet<string>(other.ShortEnglish, StringComparer.Ordinal);
        DictionaryParticleLike = other.DictionaryParticleLike;
        TerminalCommands = new HashSet<string>(other.TerminalCommands, StringComparer.Ordinal);
        Limits = other.Limits.Copy();
        WordScoreModel = other.WordScoreModel;
        ScoreOffsets = new Dictionary<InputMode, double>(other.ScoreOffsets);
        ChatKorean = new HashSet<string>(other.ChatKorean, StringComparer.Ordinal);
        Units = new HashSet<string>(other.Units, StringComparer.Ordinal);
    }

    /// <summary>A copy with its own settings and lists (the Swift engine's value semantics);
    /// the models and word lists are shared, as they never change.</summary>
    public Decider Copy() => new(this);

    /// <summary>Takes program names as fixed English, leaving out any whose keys spell a common
    /// Korean word (a program called <c>rkfk</c> would take 가라 away).</summary>
    public HashSet<string> Fix(IEnumerable<string> names)
    {
        FixedEnglish = new HashSet<string>(names.Select(n => n.ToLowerInvariant()).Where(name =>
        {
            if (name.Length < 3 || !name.All(Text.IsAsciiLetter) || KeyStroke.Keys(name) is not { } strokes) return false;
            var reading = TwoSetKorean.Compose(strokes);
            return reading.Any(Text.IsLoneJamo) || KoreanWords.Count(reading) < Limits.CommonKorean;
        }), StringComparer.Ordinal);
        return FixedEnglish;
    }

    /// <summary>How common <paramref name="word"/> is in Korean, chat words included.</summary>
    public double KoreanCount(string word) =>
        ChatKorean.Contains(word) ? Math.Max(KoreanWords.Count(word), Limits.CommonKorean * 100) : KoreanWords.Count(word);

    /// <summary>The keys as Korean words are listed by: Shift only where it changes the jamo.</summary>
    internal static string KoreanListKeys(string keys) =>
        new(keys.Select(c => char.IsUpper(c) && !"QWERTOP".Contains(c) ? char.ToLowerInvariant(c) : c).ToArray());

    private static bool IsEnglishCapital(char c) => char.IsUpper(c) && !"QWERTOP".Contains(c);

    // MARK: The verdict

    /// <summary>The rules' verdict, then the score over it where one is loaded: it may convert a
    /// word the rules left or leave one they converted. Never over the safety rules (a learned
    /// word, an installed program, chat jamo), in a terminal, or after a closing mark.</summary>
    public Verdict Judge(string word, string trailing, InputMode screen, bool? previousWasKorean = null,
                         bool inTerminal = false, bool afterClosing = false)
    {
        var rules = RuleVerdict(word, trailing, screen, previousWasKorean, inTerminal, afterClosing);
        if (WordScoreModel is not { } wordScore || inTerminal || afterClosing
            || rules.Reason is Reason.Learned or Reason.Installed or Reason.Chat or Reason.NotALetterWord or Reason.Command
            || Signals(word, trailing, screen, previousWasKorean, rules.Plan is not null) is not { } signals)
            return rules;
        var probability = wordScore.Probability(signals, ScoreOffsets.GetValueOrDefault(screen));
        var converts = rules.Plan is null ? probability >= wordScore.Threshold : probability >= wordScore.KeepBelow;
        if (converts == (rules.Plan is not null)) return rules;
        if (converts)
        {
            // Two keys typed in English mode stay the rules' call: short English (co, ep, rm)
            // is too common to turn into 채, 데, 그 on the word before alone. One key is never
            // the score's either.
            if ((screen == InputMode.English && signals[13] == 1) || signals[12] >= 1) return rules;
            // A capital off the double-jamo keys typed in English mode was Shift for English.
            if (signals[9] != 0) return rules;
            // Consonants alone in Korean mode (ㅊㅇ, ㄱㅅ) are chat shorthand.
            if (screen == InputMode.Korean && KeyStroke.Keys(word) is { } keys)
            {
                var reading = TwoSetKorean.Compose(keys);
                if (reading.All(Text.IsLoneJamo) && !reading.Any(Text.IsVowelJamo)) return rules;
            }
            // A common Korean word with a capital in it is Shift held by mistake (잇는 as dltSms).
            if (rules.Reason == Reason.CommonWord && signals[8] == 1) return rules;
            // An English head the pack knows keeps its particle apart (36cmdp is 36cm에).
            if (ManualConversion.Plan(word, trailing, screen, splitParticle: signals[16] == 1) is not { } plan) return rules;
            return new Verdict(plan, Reason.Score, rules.Margin);
        }
        // A part of the word converted (B가, PC로, DNA의) is the rules' to keep.
        if (rules.Reason is Reason.Particle or Reason.Mixed or Reason.EnglishCapital or Reason.Token) return rules;
        return new Verdict(null, Reason.Score, rules.Margin);
    }

    /// <param name="word">The key buffer as US-typed text; <paramref name="trailing"/> is the boundary typed after it.</param>
    /// <param name="screen">The input mode the word was typed in.</param>
    /// <param name="previousWasKorean">The language of the word before, null when unknown.</param>
    /// <param name="inTerminal">The word was typed in a terminal, where short commands are common.</param>
    /// <param name="afterClosing">The word was typed straight after <c>)</c>, <c>]</c> or a quote.</param>
    public Verdict RuleVerdict(string word, string trailing, InputMode screen, bool? previousWasKorean = null,
                               bool inTerminal = false, bool afterClosing = false)
    {
        // ㅋㅋ, ㅠ_ㅠ, 개꿀잼ㅋㅋ, 감동.ㅠㅠ typed in Korean mode: chat, on purpose.
        // Not an English word, or one with a particle, whose Korean reading only looks like a face
        // (commandfmf is 채ㅡㅡ뭉를, command를).
        if (screen == InputMode.Korean && !Learned.ContainsKey(word.ToLowerInvariant()) && IsKoreanChat(word) && !ReadsAsEnglish(word, trailing))
            return new Verdict(null, Reason.Chat, 0);
        if (!Learned.ContainsKey(word.ToLowerInvariant()) && TokenPlan(word, trailing, screen) is { } tokenPlan)
            return new Verdict(tokenPlan, Reason.Token, 0);
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys)
            return new Verdict(null, Reason.NotALetterWord, 0);
        var splitParticle = false;
        int? tailKeys = null;
        int? splitHead = null;
        var englishForm = piece.ToLowerInvariant();
        var koreanForm = TwoSetKorean.Compose(keys);
        var margin = Korean.Score(KeyModel.KoreanKeys(piece)) - English.Score(KeyModel.EnglishKeys(piece));
        Verdict Decide(bool convert, Reason reason) =>
            new(convert ? ManualConversion.Plan(word, trailing, screen, splitParticle, tailKeys, splitHead) : null, reason, margin);

        if (Learned.TryGetValue(englishForm, out var meant)) return Decide(meant != screen, Reason.Learned);
        // Taught as English with Korean after it, or a word taught English with a particle after
        // it: cps가 whether typed cpsrk or 첸가.
        if ((LearnedMixed.TryGetValue(englishForm, out var taught) ? taught : TaughtEnglishHead(piece)) is { } head
            && ManualConversion.MixedPlan(word, trailing, screen, head) is { } taughtPlan)
            return new Verdict(taughtPlan, Reason.Learned, margin);
        if (FixedEnglish.Contains(englishForm)) return Decide(screen == InputMode.Korean, Reason.Installed);

        var english = EnglishWords.Count(englishForm);
        var koreanCount = KoreanCount(koreanForm);
        var broken = koreanForm.Any(Text.IsLoneJamo);
        // Shift matters to two-set Korean on seven keys only, so a capital anywhere else was
        // typed for English: DNAdml is DNA의, not 움의.
        var englishCapital = piece.Any(IsEnglishCapital);
        var afterDigit = ManualConversion.PieceFollowsDigit(word, trailing);

        if (afterClosing && screen == InputMode.English && !broken && JosaSplitter.ParticleSet.Contains(koreanForm))
            return Decide(true, Reason.Particle);

        // ㅋㅋㅋ, ㅎㅎ, ㅠㅠ: chat, typed on purpose.
        if (screen == InputMode.Korean && koreanForm.Length >= 2 && koreanForm.All(Text.IsLoneJamo)
            && koreanForm.Distinct().Count() == 1)
            return Decide(false, Reason.Chat);

        // ㅋㅋㅋ typed in English mode (zzz): chat after Korean. First in a line it waits for
        // the word after it (TypingSession), since zzz and gg are English chat too.
        if (screen == InputMode.English && IsChatRun(piece)) return Decide(previousWasKorean == true, Reason.Chat);

        if (keys.Count < Limits.MinimumKeys)
        {
            if (inTerminal && screen == InputMode.Korean && broken && TerminalCommands.Contains(englishForm))
                return Decide(true, Reason.Command);
            // DB, VS, I: Shift does nothing there in Korean mode. QR (ㅃㄲ): Shift on every key
            // and jamo that make nothing is an abbreviation too.
            if (screen == InputMode.Korean && (englishCapital || (keys.Count == 2 && piece.All(char.IsUpper) && broken
                                                                  && english >= Limits.KnownEnglish)))
                return Decide(true, Reason.EnglishCapital);
            // ㅐㅏ (ok), ㅖㄲ (PR): jamo with a vowel among them are never meant.
            if (screen == InputMode.Korean && keys.Count == 2 && koreanForm.All(Text.IsLoneJamo)
                && koreanForm.Any(Text.IsVowelJamo) && koreanForm.Distinct().Count() == 2 && english >= Limits.KnownEnglish)
                return Decide(true, Reason.KnownWord);
            // 네, 그, 이 typed in English mode; after a number, a counter or particle (5건, 3시).
            var particle = JosaSplitter.ParticleSet.Contains(koreanForm);
            if (screen == InputMode.English && !broken && !englishCapital && english < Limits.KnownEnglish
                && !ShortEnglish.Contains(englishForm)
                && (previousWasKorean != false || afterDigit || particle)
                && !(inTerminal && previousWasKorean is null && !afterDigit)
                && koreanCount >= (afterDigit ? Limits.CommonKorean : Limits.CommonShortKorean)
                && !(afterDigit && englishForm == "th"))
                return Decide(true, Reason.ShortKorean);
            // One key alone first on a terminal's line (ㅊ) is no command: left as typed.
            var obvious = screen == InputMode.Korean && broken && english >= Limits.VeryCommonEnglish
                          && !(keys.Count == 1 && inTerminal && previousWasKorean is null);
            return Decide(obvious, obvious ? Reason.KnownWord : Reason.TooShort);
        }

        // An English name with a Korean particle typed straight after it (spec 5.2.1).
        var dictionaryWord = DictionaryParticleLike.Contains(englishForm);
        // An English word and a Korean one, all in English mode: claudezhemrk is claude코드가.
        int? mixedTail = screen == InputMode.English && english < Limits.KnownEnglish
                         && koreanCount < Limits.CommonKorean && margin < Limits.WithWord && previousWasKorean != false
            ? MixedSplit(piece) : null;
        if ((broken || englishCapital) && english < Limits.CommonEnglish && !dictionaryWord
            && PreferredSplit(piece) is { } split
            && (screen == InputMode.English || HeadCanBeEnglish(split.Head, previousWasKorean)))
        {
            splitHead = split.Head.Length;
            var evidence = EnglishEvidence(split.Head);
            if (evidence == Evidence.Known) return Decide(true, Reason.Particle);
            // A head that only looks English: a listed word with a Korean word after it
            // explains the keys better.
            if (mixedTail is { } tail)
            {
                tailKeys = tail;
                return Decide(true, Reason.Mixed);
            }
            if (evidence == Evidence.Pattern && english < Limits.KnownEnglish && previousWasKorean != false)
                return Decide(true, Reason.Particle);
        }
        // The whole can read as Korean too (slackeh is 님차도), so this needs more: a listed
        // English head and a whole that is a word in neither list.
        if (!broken && !dictionaryWord && english < Limits.KnownEnglish && koreanCount < Limits.CommonKorean
            && PreferredSplit(piece) is { } listed
            && listed.Head.Length >= Limits.MinimumKeys && EnglishEvidence(listed.Head) == Evidence.Known
            && (screen == InputMode.English || EnglishMargin(listed.Head) > Limits.WithWord))
        {
            splitParticle = true;
            splitHead = listed.Head.Length;
            return Decide(true, Reason.Particle);
        }

        if (mixedTail is { } mixed)
        {
            tailKeys = mixed;
            return Decide(true, Reason.Mixed);
        }

        // No English word is written without a vowel (spq, sms is SMS).
        if (NoEnglishVowel(piece, screen, inTerminal, previousWasKorean) && (koreanCount >= Limits.CommonKorean || margin > 0))
            return Decide(true, Reason.NoVowel);

        if (screen == InputMode.English)
        {
            // The screen shows English; is it Korean typed in the wrong mode?
            if (broken) return Decide(false, Reason.BrokenWithoutParticle);
            if (englishCapital) return Decide(false, Reason.EnglishCapital);
            if (english >= Limits.CommonEnglish) return Decide(false, Reason.CommonWord);
            if (koreanCount >= Limits.CommonKorean && margin > Limits.WithWord && english < Limits.KnownEnglish)
                return Decide(true, Reason.KnownWord);
            if (margin > Limits.WithoutWord && english < Limits.KnownEnglish) return Decide(true, Reason.KeyPattern);
            // The lists come from encyclopedia text, which hardly says 왜요 or 했어요.
            if (margin > 0 && english < Limits.KnownEnglish && koreanForm.Length >= 2
                && ConversationalEndings.Any(e => koreanForm.EndsWith(e, StringComparison.Ordinal)))
                return Decide(true, Reason.Conversational);
            return Decide(false, Reason.Unclear);
        }
        // The screen shows Korean; is it English typed in the wrong mode?
        if (koreanCount >= Limits.CommonKorean) return Decide(false, Reason.CommonWord);
        // Inside Korean, a short broken word is a typo more often than rare English.
        var rareInKorean = keys.Count <= 4 && !englishCapital
            && ((previousWasKorean == true && english < Limits.TypoGuardEnglish)
                || (previousWasKorean is null && english < Limits.KnownEnglish));
        if (english >= Limits.KnownEnglish && (broken || margin < -Limits.WithWord) && !rareInKorean)
            return Decide(true, Reason.KnownWord);
        // Shift on a key it changes (ㄲ, ㅖ) in syllables that all hold: typed for Korean.
        var koreanShift = piece.Any(c => "QWERTOP".Contains(c)) && !broken;
        if (margin < -Limits.WithoutWord && !(rareInKorean && broken) && (!koreanShift || english >= Limits.KnownEnglish))
            return Decide(true, Reason.KeyPattern);
        return Decide(false, Reason.Unclear);
    }

    /// <summary>Whether the word being typed reads like the other language on screen, though it
    /// may not be sure enough to convert. For the label while typing.</summary>
    public bool LooksMistyped(string word, InputMode screen)
    {
        if (ManualConversion.ConvertiblePiece(word, "") is not var (piece, _) || piece.Length < 3
            || KeyStroke.Keys(piece) is not { } keys)
            return false;
        var form = piece.ToLowerInvariant();
        if (Learned.TryGetValue(form, out var meant) && meant == screen) return false;
        var reading = TwoSetKorean.Compose(keys);
        if (screen == InputMode.Korean)
        {
            // A consonant at the end may yet start the next syllable (있ㄷ on the way to 있다).
            if (reading.Length > 0 && Text.IsLoneJamo(reading[^1]) && !Text.IsVowelJamo(reading[^1])) reading = reading[..^1];
            var lone = reading.Where(Text.IsLoneJamo).ToList();
            return (lone.Count > 0 && lone.Distinct().Count() > 1) || lone.Any(Text.IsVowelJamo);
        }
        if (reading.Any(Text.IsLoneJamo) || piece.Any(IsEnglishCapital)) return false;
        return EnglishWords.Count(form) < Limits.KnownEnglish
               && Korean.Score(KeyModel.KoreanKeys(piece)) - English.Score(KeyModel.EnglishKeys(piece)) > Limits.WithWord;
    }

    /// <summary>How much more likely the other language is to start with these keys than this
    /// one, as natural-log odds from the two key models. <paramref name="bias"/> is added for
    /// the other language (the field, the person's own corrections there).</summary>
    public double EarlyOdds(string word, InputMode screen, double bias = 0)
    {
        var korean = Korean.LogPrefixProbability(KeyModel.KoreanKeys(word));
        var english = English.LogPrefixProbability(KeyModel.EnglishKeys(word));
        return (screen == InputMode.Korean ? english - korean : korean - english) + bias;
    }

    /// <summary>The word being typed is the other language, told from its first keys.</summary>
    public bool EarlyOtherLanguage(string word, InputMode screen, double bias = 0)
    {
        if (word.Length < Limits.EarlyFrom || word.Length > Limits.EarlyUntil || !word.All(Text.IsAsciiLetter)) return false;
        if (screen == InputMode.Korean)
        {
            // Korean mode: chat shorthand is not English; Shift for a double consonant is
            // Korean, unless other capitals make it an abbreviation (PDF).
            if (IsChatShorthand(word)) return false;
            if (word.Any(c => "QWERTOP".Contains(c)) && !word.Any(IsEnglishCapital)) return false;
        }
        else if (word.Any(IsEnglishCapital))
        {
            return false;
        }
        var form = word.ToLowerInvariant();
        if (Learned.Any(pair => pair.Value == screen && pair.Key.StartsWith(form, StringComparison.Ordinal))) return false;
        if (screen == InputMode.English && FixedEnglish.Any(name => name.StartsWith(form, StringComparison.Ordinal))) return false;
        return EarlyOdds(word, screen, bias) >= Limits.EarlyOddsThreshold;
    }

    /// <summary>Sure enough, before the word ends, that it is typed in the wrong mode to switch
    /// the input mode now: keys no word of this language starts with and a word of the other does.</summary>
    public bool SurelyOtherLanguage(string word, InputMode screen, bool? previousWasKorean, bool inTerminal)
    {
        if (word.Length < Limits.SwitchMinimumKeys || !CannotBeThisLanguage(word, screen)
            || ManualConversion.ConvertiblePiece(word, "") is not var (piece, _))
            return false;
        var form = piece.ToLowerInvariant();
        if (Learned.Any(pair => pair.Value == screen && pair.Key.StartsWith(form, StringComparison.Ordinal))) return false;
        if (screen == InputMode.English && FixedEnglish.Any(name => name.StartsWith(form, StringComparison.Ordinal))) return false;
        if (screen == InputMode.Korean)
        {
            if (KoreanStarts.AnyWordStartingWith(KoreanListKeys(piece))) return false;
            if (!(CommonEnglishStarts.AnyWordStartingWith(form) || FixedEnglish.Any(n => n.StartsWith(form, StringComparison.Ordinal))
                  || Learned.Any(p => p.Value == InputMode.English && p.Key.StartsWith(form, StringComparison.Ordinal))))
                return false;
        }
        else if (!(KoreanStarts.AnyWordStartingWith(KoreanListKeys(piece))
                   || Learned.Any(p => p.Value == InputMode.Korean && p.Key.StartsWith(form, StringComparison.Ordinal))))
        {
            return false;
        }
        if (!Limits.SwitchNeedsVerdict) return true;
        return Judge(word, " ", screen, previousWasKorean, inTerminal).Plan is not null;
    }

    /// <summary>Whether the word being typed can only be the other language, from its first keys.</summary>
    public bool CannotBeThisLanguage(string word, InputMode screen)
    {
        if (ManualConversion.ConvertiblePiece(word, "") is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys) return false;
        var form = piece.ToLowerInvariant();
        if (Learned.TryGetValue(form, out var meant) && meant == screen) return false;
        var reading = TwoSetKorean.Compose(keys);
        if (screen == InputMode.Korean)
        {
            // Starts no Korean word but does an English one: ㅇㄷ냐 (desi…), 챙ㄷ (code…).
            if (piece.Length >= 2 && piece.Any(c => !IsConsonantKey(c))
                && !KoreanStarts.AnyWordStartingWith(KoreanListKeys(piece))
                && (CommonEnglishStarts.AnyWordStartingWith(form) || FixedEnglish.Any(n => n.StartsWith(form, StringComparison.Ordinal))
                    || Learned.Any(p => p.Value == InputMode.English && p.Key.StartsWith(form, StringComparison.Ordinal))))
                return true;
            if (!reading.Any(Text.IsVowelJamo)) return false;
            var lone = reading.Where(Text.IsLoneJamo).ToList();
            if (lone.Distinct().Count() == 1 && lone.Count == reading.Length && "ㅠㅜㅡ".Contains(lone[0])) return false;
            return true;
        }
        if (piece.Length < 2 || piece.Any(IsEnglishCapital) || reading.Any(Text.IsVowelJamo)) return false;
        // A consonant at the end may start the next syllable; any other lone jamo is no Korean either.
        var settled = reading;
        if (settled.Length > 0 && Text.IsLoneJamo(settled[^1])) settled = settled[..^1];
        if (settled.Length == 0 || settled.Any(Text.IsLoneJamo)) return false;
        return !EnglishStarts.AnyWordStartingWith(form);
    }

    /// <summary>Keys on an English screen with no English vowel that spell whole Korean syllables
    /// and are no listed English (gk 하, spq 넵).</summary>
    private bool NoEnglishVowel(string piece, InputMode screen, bool inTerminal, bool? previousWasKorean)
    {
        var form = piece.ToLowerInvariant();
        if (screen != InputMode.English || piece.Length < 2 || piece.Any(char.IsUpper) || form.Any(c => "aeiouy".Contains(c))
            || EnglishWords.Count(form) >= Limits.KnownEnglish || ShortEnglish.Contains(form) || TerminalCommands.Contains(form)
            || (inTerminal && previousWasKorean is null) || KeyStroke.Keys(piece) is not { } keys)
            return false;
        // fb로, cm의: an English word or abbreviation with a particle, which the rules for those judge.
        if (JosaSplitter.Candidates(piece, particlesOnly: true) is [var split, ..]
            && (ShortEnglish.Contains(split.Head.ToLowerInvariant()) || EnglishEvidence(split.Head) == Evidence.Known))
            return false;
        return !TwoSetKorean.Compose(keys).Any(Text.IsLoneJamo);
    }

    /// <summary>Whether a word left as typed on an English screen (dj, rk) was Korean after all,
    /// now that the next word was surely Korean.</summary>
    public bool KoreanInContext(string word)
    {
        var form = word.ToLowerInvariant();
        if (word.Length == 0 || word.Any(char.IsUpper) || (Learned.TryGetValue(form, out var meant) && meant == InputMode.English)
            || FixedEnglish.Contains(form) || ShortEnglish.Contains(form) || EnglishWords.Count(form) >= Limits.CommonEnglish
            || KeyStroke.Keys(word) is not { } keys)
            return false;
        if (IsChatRun(word)) return true;
        var reading = TwoSetKorean.Compose(keys);
        if (reading.Any(Text.IsLoneJamo)) return false;
        var count = KoreanCount(reading);
        if (JosaSplitter.ParticleSet.Contains(reading)) return true;
        if (keys.Count <= 2) return count >= Limits.CommonShortKorean;
        return count >= Limits.CommonKorean && Korean.Score(KeyModel.KoreanKeys(word)) > English.Score(KeyModel.EnglishKeys(word));
    }

    /// <summary>Whether the part before a particle on a Korean screen may be English.</summary>
    private bool HeadCanBeEnglish(string head, bool? previousWasKorean)
    {
        var form = head.ToLowerInvariant();
        if ((Learned.TryGetValue(form, out var meant) && meant == InputMode.English) || FixedEnglish.Contains(form)) return true;
        if (head.Any(IsEnglishCapital)) return true;
        if (head.Length < 2) return false;
        if (previousWasKorean != false && head.Length <= 4) return EnglishWords.Count(form) >= Limits.TypoGuardEnglish;
        return true;
    }

    /// <summary>Where an English word ends and a Korean one starts in keys typed all in English
    /// mode: the longest listed head whose rest is a common Korean word of two syllables or more.</summary>
    private int? MixedSplit(string piece)
    {
        if (piece.Length < 7) return null;
        for (var headLength = piece.Length - 4; headLength >= 3; headLength--)
        {
            var head = piece[..headLength];
            var tail = piece[headLength..];
            if (KeyStroke.Keys(tail) is not { } tailStrokes) continue;
            var tailReading = TwoSetKorean.Compose(tailStrokes);
            if (tailReading.Length < 2 || tailReading.Any(Text.IsLoneJamo)
                || KoreanWords.Count(tailReading) < Limits.CommonShortKorean || EnglishEvidence(head) != Evidence.Known)
                continue;
            return tail.Length;
        }
        return null;
    }

    internal static readonly HashSet<string> ChatPairs = new(["ㅇㅋ", "ㄱㅅ", "ㅈㅅ", "ㅊㅋ", "ㅇㅈ", "ㅎㅇ", "ㅂㅇ", "ㅅㄱ", "ㅁㅊ", "ㄹㅇ",
                                                              "ㅈㄹ", "ㄱㄷ", "ㄴㄴ", "ㅇㅇ"], StringComparer.Ordinal);

    /// <summary>Consonants typed as chat (ㅋㅋㅋ, ㅇㅋ, ㄱㅅ): one consonant again and again, or a
    /// shorthand pair and its last consonant repeated.</summary>
    internal static bool IsChatShorthand(string keys)
    {
        if (keys.Length == 0 || !keys.All(IsConsonantKey)) return false;
        if (keys.All(c => c == keys[0])) return true;
        if (keys.Length < 2 || KeyStroke.Keys(keys[..2]) is not { } strokes) return false;
        return ChatPairs.Contains(TwoSetKorean.Compose(strokes)) && keys[2..].All(c => c == keys[1]);
    }

    /// <summary>Keys that type a consonant in two-set Korean.</summary>
    internal static bool IsConsonantKey(char key) => !"yuiophjklbnm".Contains(char.ToLowerInvariant(key));

    /// <summary>Jamo that chat repeats on their own: ㅋㅋ, ㅎㅎ, ㅠㅠ, ㅜㅜ, ㅡㅡ, ㅉㅉ, ㅇㅇ, ㄷㄷ.</summary>
    private const string ChatJamo = "ㅋㅎㅠㅜㅡㅉㅇㄷ";

    /// <summary>Keys typed in Korean mode that read as chat: a run of one chat jamo twice or more,
    /// or a face (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ), alone or beside whole syllables. Lone jamo anywhere else is no chat.</summary>
    public static bool IsKoreanChat(string typed)
    {
        // The screen, as two-set Korean shows the keys; other characters as they are.
        var shown = new StringBuilder();
        var run = new StringBuilder();
        void Flush()
        {
            if (run.Length > 0 && KeyStroke.Keys(run.ToString()) is { } keys) shown.Append(TwoSetKorean.Compose(keys));
            run.Clear();
        }
        foreach (var character in typed)
        {
            if (Text.IsAsciiLetter(character)) run.Append(character);
            else { Flush(); shown.Append(character); }
        }
        Flush();
        var text = shown.ToString();
        var found = false;
        var index = 0;
        var left = new List<char>();
        while (index < text.Length)
        {
            var character = text[index];
            if (!ChatJamo.Contains(character))
            {
                left.Add(character);
                index += 1;
                continue;
            }
            var end = index;
            while (end + 1 < text.Length && text[end + 1] == character) end += 1;
            // A face: jamo, a mark or none, jamo (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ).
            var face = end == index && index + 2 < text.Length && ".,_^".Contains(text[index + 1]) && ChatJamo.Contains(text[index + 2]);
            var pair = end == index && index + 1 < text.Length && "ㅠㅜ".Contains(character) && "ㅠㅜ".Contains(text[index + 1]);
            if (end > index || face || pair)
            {
                found = true;
                index = face ? index + 3 : pair ? index + 2 : end + 1;
            }
            else
            {
                left.Add(character);
                index += 1;
            }
        }
        return found && !left.Any(Text.IsLoneJamo);
    }

    /// <summary>One chat jamo key over and over in lower case, as typed in English mode: zz (ㅋㅋ),
    /// ggg (ㅎㅎㅎ), bbb (ㅠㅠㅠ), nnn (ㅜㅜㅜ). Twice only for ㅋ.</summary>
    internal static bool IsChatRun(string typed)
    {
        if (typed.Length == 0 || !"zgbn".Contains(typed[0]) || typed.Length < (typed[0] == 'z' ? 2 : 3)) return false;
        return typed.All(c => c == typed[0]);
    }

    /// <summary>Polite and plain sentence endings of speech, rare in the encyclopedia text.</summary>
    private static readonly string[] ConversationalEndings = ["요", "죠", "니다", "니까"];

    /// <summary>Units written straight after a number: kept English (4m, 60cm, 5th, 3pm).</summary>
    public HashSet<string> Units { get; set; } = new([
        "km", "cm", "mm", "nm", "um", "m", "kg", "mg", "g", "t", "ml", "l", "cc", "kb", "mb", "gb", "tb", "pb",
        "bit", "bits", "byte", "bytes", "px", "pt", "em", "rem", "dpi", "ppi", "ms", "s", "sec", "min", "h", "hr",
        "hrs", "d", "w", "y", "hz", "khz", "mhz", "ghz", "rpm", "fps", "mph", "kph", "kmh", "kw", "mw", "kwh", "v",
        "a", "mah", "lb", "lbs", "oz", "ft", "in", "yd", "mi", "gal", "am", "pm", "th", "st", "nd", "rd", "k", "x",
        "p", "b", "f", "c", "usd", "krw", "eur", "jpy", "btc", "eth", "years", "days", "hours", "minutes", "times",
    ], StringComparer.Ordinal);

    private static bool IsAbbreviation(string text) => text.All(char.IsUpper) && text.Any(c => !"QWERTOP".Contains(c));

    /// <summary>A word made of parts, read part by part: letters split by digits or symbols
    /// (<c>ㅜㄷㅌㅅ.ㅓㄴ</c> next.js, <c>1990sus</c> 1990년), or a capital abbreviation against
    /// Korean (<c>gksalFTA</c> 한미FTA). Null when nothing flips, when the word is one plain
    /// part, or when a part is unclear.</summary>
    private ReplacementPlan? TokenPlan(string word, string trailing, InputMode screen)
    {
        if (!word.All(c => Text.IsAscii(c) && !char.IsWhiteSpace(c))) return null;
        // A capitalised English word is one English word, a name or a sentence's first (Can
        // typed in Korean mode was C무). Shift on QWERTOP types a Korean double consonant.
        if (screen == InputMode.Korean && word.Length >= 2 && char.IsUpper(word[0]) && !"QWERTOP".Contains(word[0])
            && word[1..].All(char.IsLower) && EnglishWords.Count(word.ToLowerInvariant()) >= Limits.CommonEnglish)
            return ManualConversion.Plan(word, trailing, InputMode.Korean);
        // Letter runs and what lies between them, in order.
        var parts = new List<(string Text, bool Letters)>();
        foreach (var character in word)
        {
            var letter = char.IsLetter(character);
            if (parts.Count > 0 && parts[^1].Letters == letter) parts[^1] = (parts[^1].Text + character, letter);
            else parts.Add((character.ToString(), letter));
        }
        // A capital abbreviation inside a run is a part of its own: FTA in gksalFTA, D in Dchwja.
        var split = new List<(string Text, bool Letters)>();
        foreach (var part in parts)
        {
            if (!part.Letters) { split.Add(part); continue; }
            var pieces = new List<string>();
            var current = new StringBuilder();
            var currentIsCapital = false;
            foreach (var character in part.Text)
            {
                var capital = char.IsUpper(character);
                if (current.Length > 0 && capital != currentIsCapital)
                {
                    pieces.Add(current.ToString());
                    current.Clear();
                }
                current.Append(character);
                currentIsCapital = capital;
            }
            pieces.Add(current.ToString());
            // Join back what is no abbreviation: 잠깐 (wkaRks) stays one run. One capital
            // consonant inside a word before a vowel key is Shift held by mistake (dltSms).
            bool StrayShift(int index)
            {
                if (index <= 0 || index + 1 >= pieces.Count || pieces[index].Length != 1) return false;
                var next = pieces[index + 1][0];
                if (!char.IsLower(next)) return false;
                return IsConsonantKey(pieces[index][0]) && !IsConsonantKey(next);
            }
            var joined = new List<string>();
            for (var index = 0; index < pieces.Count; index++)
            {
                var piece = pieces[index];
                var stray = StrayShift(index) || StrayShift(index - 1);
                if (joined.Count > 0 && (stray || (!IsAbbreviation(piece) && !IsAbbreviation(joined[^1])))) joined[^1] += piece;
                else joined.Add(piece);
            }
            split.AddRange(joined.Select(text => (text, true)));
        }
        var runs = Enumerable.Range(0, split.Count).Where(i => split[i].Letters).ToList();
        if (runs.Count == 0 || split.Count <= 1) return null;
        // One word with punctuation around it (ㅁ사합니다.) is the piece rules' to judge.
        if (runs.Count == 1 && split.All(p => p.Letters || p.Text.All(c => ".,-_".Contains(c)))) return null;
        // Chat with punctuation (ㅋㅋ., ㅠㅠ!) stays.
        if (runs.Count == 1 && KeyStroke.Keys(split[runs[0]].Text) is { } runStrokes)
        {
            var reading = TwoSetKorean.Compose(runStrokes);
            if (reading.Length >= 2 && reading.All(Text.IsLoneJamo) && reading.Distinct().Count() == 1) return null;
        }

        var output = new StringBuilder();
        var flipped = false;
        var lastTarget = screen;
        for (var index = 0; index < split.Count; index++)
        {
            var part = split[index];
            if (!part.Letters || KeyStroke.Keys(part.Text) is not { } strokes)
            {
                output.Append(part.Text);
                continue;
            }
            var reading = TwoSetKorean.Compose(strokes);
            var broken = reading.Any(Text.IsLoneJamo);
            var lower = part.Text.ToLowerInvariant();
            var englishCount = EnglishWords.Count(lower);
            var koreanWord = KoreanWords.Count(reading) >= Limits.CommonKorean || JosaSplitter.ParticleSet.Contains(reading);
            var afterDigit = index > 0 && split[index - 1].Text.Length > 0 && char.IsDigit(split[index - 1].Text[^1]);
            var isLast = index == runs[^1];
            if (screen == InputMode.Korean)
            {
                // The screen shows `reading`. A Korean word on screen stays, English or not.
                bool english;
                if (IsAbbreviation(part.Text)) english = true;
                else if (!broken && koreanWord) english = false;
                else if ((afterDigit && Units.Contains(lower))
                         || (broken && (englishCount >= Limits.KnownEnglish || part.Text.Length <= 2
                                        || EnglishMargin(part.Text) > Limits.WithWord)))
                    english = true;
                else if (broken && isLast && JosaSplitter.Candidates(part.Text, particlesOnly: true) is [var j, ..]
                         && TwoSetKorean.Compose(KeyStroke.Keys(j.Head) ?? []).Any(Text.IsLoneJamo))
                    english = true;
                else if (englishCount >= Limits.KnownEnglish) english = true;
                else return null;
                if (english && isLast && JosaSplitter.Candidates(part.Text, particlesOnly: true) is [var josa, ..]
                    && TwoSetKorean.Compose(KeyStroke.Keys(josa.Head) ?? []).Any(Text.IsLoneJamo))
                {
                    // keyboard-itda가: the particle at the end stays Korean.
                    output.Append(josa.Head + josa.Josa);
                    flipped = true;
                    lastTarget = InputMode.Korean;
                    continue;
                }
                output.Append(english ? part.Text : reading);
                if (english) flipped = true;
                lastTarget = english ? InputMode.English : InputMode.Korean;
            }
            else
            {
                // The screen shows the keys.
                bool korean;
                if (afterDigit && Units.Contains(lower)) korean = false;
                else if (IsAbbreviation(part.Text)) korean = false;
                else if (!broken && koreanWord
                         && (reading.Length >= 2 || afterDigit || JosaSplitter.ParticleSet.Contains(reading))
                         && (afterDigit || englishCount < Limits.KnownEnglish
                             || (isLast && index > 0 && JosaSplitter.ParticleSet.Contains(reading)))
                         && (!part.Text.Any(char.IsUpper) || part.Text.Length > 1))
                    korean = true;
                else if (broken || englishCount >= Limits.KnownEnglish || part.Text.Length <= 2) korean = false;
                else return null;
                output.Append(korean ? reading : part.Text);
                if (korean) flipped = true;
                lastTarget = korean ? InputMode.Korean : InputMode.English;
            }
        }
        if (!flipped) return null;
        // Only what changes is retyped: 17qnxj deletes qnxj, not 17.
        var shown = screen == InputMode.Korean ? TypingSession.Reading(word, InputMode.Korean) : word;
        var outText = output.ToString();
        var kept = 0;
        while (kept < shown.Length && kept < outText.Length && shown[kept] == outText[kept]) kept++;
        return new ReplacementPlan(shown.Length - kept + trailing.Length, shown[kept..] + trailing, outText[kept..] + trailing, lastTarget);
    }

    /// <summary>Whether the word is English for sure (<see cref="EnglishEvidence"/>), alone or before a
    /// particle, and reads as syllables too: ㅋㅋ, ㅠㅜ or mm alone stay faces.</summary>
    private bool ReadsAsEnglish(string word, string trailing)
    {
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys
            || TwoSetKorean.Compose(keys).All(Text.IsLoneJamo))
            return false;
        return (piece.Length >= 4 && EnglishEvidence(piece) == Evidence.Known)
            || JosaSplitter.Candidates(piece).Any(c => c.Head.Length >= 3 && EnglishEvidence(c.Head) == Evidence.Known);
    }

    /// <summary>Where to split an English word from the Korean after it: before the tail whose head is
    /// English for sure, the commonest such head first (video로, not vid대로); else before the longest
    /// tail. The other tails (했어요, 들) take a head English for sure, of three keys or more, a whole
    /// that is no Korean word (clago is 침해, not cla해) nor a listed English one, and a head that does not read as the start of
    /// a Korean word slipped (ㅁ사합니다 for 감사합니다).</summary>
    internal JosaSplit? PreferredSplit(string piece)
    {
        var wholeIsKorean = (KeyStroke.Keys(piece) is { } strokes && KoreanCount(TwoSetKorean.Compose(strokes)) >= Limits.CommonKorean)
                            || EnglishWords.Count(piece.ToLowerInvariant()) >= Limits.KnownEnglish;  // or English (domingo is no domin해)
        var candidates = JosaSplitter.Candidates(piece).Where(split =>
            !JosaSplitter.IsMoreTail(split.Josa)
            || (!wholeIsKorean && split.Head.Length >= 3 && EnglishEvidence(split.Head) == Evidence.Known && !ReadsAsSlippedKorean(split.Head)))
            .ToList();
        var known = candidates.Where(c => EnglishEvidence(c.Head) == Evidence.Known).ToList();
        if (known.Count > 0)
        {
            var best = known[0];
            foreach (var c in known.Skip(1))
                // A tie keeps the longer tail, as the candidates come (Schreibmax라는, not Schreibmaxfk는).
                if (EnglishWords.Count(c.Head.ToLowerInvariant()) > EnglishWords.Count(best.Head.ToLowerInvariant())) best = c;
            return best;
        }
        return candidates.Count > 0 ? candidates[0] : null;
    }

    /// <summary>A head that reads, in Korean, as one consonant left over and whole syllables after it.</summary>
    internal static bool ReadsAsSlippedKorean(string head)
    {
        if (KeyStroke.Keys(head) is not { } keys) return false;
        var reading = TwoSetKorean.Compose(keys);
        if (reading.Length < 2 || !Text.IsLoneJamo(reading[0]) || Text.IsVowelJamo(reading[0])) return false;
        return !reading.Skip(1).Any(Text.IsLoneJamo);
    }

    /// <summary>The keys of a word the person taught as English, when the rest is a particle after
    /// it (cps taught, cpsrk is cps가).</summary>
    private int? TaughtEnglishHead(string piece) =>
        JosaSplitter.Candidates(piece)
            .Where(c => c.Head.Length >= 2 && Learned.TryGetValue(c.Head.ToLowerInvariant(), out var meant) && meant == InputMode.English)
            .Select(c => (int?)c.Head.Length)
            .FirstOrDefault();

    /// <summary>Where the switch splits <paramref name="piece"/> into English and a Korean particle
    /// (cpsrk is cps가), and whether that is the likelier fix: taught so, or English for sure before
    /// the particle (taught, a program's name, a listed word, capitals). One whose head only looks
    /// English, or that is no Korean word either (cps, 첸), is offered after the whole word flipped;
    /// a head that reads as a Korean word is never split (tkrhkfmf is 사과를).</summary>
    public (int HeadKeys, bool First)? ParticleSplit(string piece)
    {
        var form = piece.ToLowerInvariant();
        if (LearnedMixed.TryGetValue(form, out var taught)) return (taught, true);
        if (Learned.ContainsKey(form) || DictionaryParticleLike.Contains(form)) return null;
        JosaSplit? split = PreferredSplit(piece) is { Head.Length: >= 2 } preferred ? preferred
            : JosaSplitter.Candidates(piece).Where(c => c.Head.Length >= 2).Cast<JosaSplit?>().FirstOrDefault();
        if (split is not { } chosen) return null;
        switch (EnglishEvidence(chosen.Head))
        {
            case Evidence.Known: return (chosen.Head.Length, true);
            case Evidence.Pattern: return (chosen.Head.Length, false);
            default:
                if (KeyStroke.Keys(chosen.Head) is not { } keys || KoreanWords.Count(TwoSetKorean.Compose(keys)) >= Limits.CommonKorean)
                    return null;
                return (chosen.Head.Length, false);
        }
    }

    private enum Evidence { None, Pattern, Known }

    /// <summary>How sure it is that the part before a particle is English: learned, listed or an
    /// acronym (known), or only keys that look English (pattern).</summary>
    private Evidence EnglishEvidence(string head)
    {
        var form = head.ToLowerInvariant();
        if ((Learned.TryGetValue(form, out var meant) && meant == InputMode.English) || FixedEnglish.Contains(form)
            || EnglishWords.Count(form) >= Limits.KnownEnglish)
            return Evidence.Known;
        // An acronym (FM, DJ) is English by its capitals, whatever the lists say.
        if (head.Any(IsEnglishCapital)) return Evidence.Known;
        if (head.Length < 2) return Evidence.None;
        return EnglishMargin(head) > Limits.WithWord ? Evidence.Pattern : Evidence.None;
    }

    /// <summary>English score minus Korean score of <paramref name="keys"/>, nats per key.</summary>
    private double EnglishMargin(string keys) =>
        English.Score(KeyModel.EnglishKeys(keys)) - Korean.Score(KeyModel.KoreanKeys(keys));
}
