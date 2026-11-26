using System.Text;

namespace KeyboardItda.Engine;

/// <summary>
/// Everything keyboard-itda decides while someone types, apart from the system itself: the
/// word being typed, the line it is on, the language of the word before (for particles),
/// the last automatic conversion (for undo and for going back over it), the preview while a
/// word is typed and the label for a word the caret went back to. The app feeds it what the
/// keyboard did and carries out what it returns. A port of the Swift engine's TypingSession.
/// Times are seconds on any monotonic clock.
/// </summary>
public sealed class TypingSession
{
    public enum KeyKind
    {
        /// <summary>Part of a word: a letter, <c>-</c>, <c>_</c>, <c>.</c>, a digit or another symbol.</summary>
        Letter,
        /// <summary>Ends the word: a space or punctuation.</summary>
        Boundary,
        /// <summary><c>(</c>, <c>[</c>, <c>{</c>: ends the word too, but nothing before it is converted with it.</summary>
        Opener,
        Backspace,
        /// <summary>The caret one character left or right (an arrow key without Shift).</summary>
        Left, Right,
        /// <summary>Up, down, Home, End, Shift with an arrow: the caret went somewhere unknown.</summary>
        CaretElsewhere,
        /// <summary>Return, Tab, Escape or another key that starts over.</summary>
        Reset,
    }

    /// <summary>A key as far as the session cares.</summary>
    public readonly record struct Key(KeyKind Kind, char Character = '\0')
    {
        public static Key LetterKey(char c) => new(KeyKind.Letter, c);
        public static Key BoundaryKey(char c) => new(KeyKind.Boundary, c);
        public static Key OpenerKey(char c) => new(KeyKind.Opener, c);
        public static readonly Key Backspace = new(KeyKind.Backspace);
        public static readonly Key Left = new(KeyKind.Left);
        public static readonly Key Right = new(KeyKind.Right);
        public static readonly Key CaretElsewhere = new(KeyKind.CaretElsewhere);
        public static readonly Key Reset = new(KeyKind.Reset);

        /// <summary>The character of a key that ends the word before it: a boundary or an opener.</summary>
        public char? EndsWord => Kind is KeyKind.Boundary or KeyKind.Opener ? Character : null;
    }

    public enum Kind
    {
        Automatic, Manual, Undo,
        /// <summary>The word being typed, switched before it ends; the keys after it go on with it.</summary>
        WhileTyping,
    }

    /// <summary>One way to carry out a conversion: the plan if the word shows in <see cref="Screen"/> mode.</summary>
    public sealed record Choice(InputMode Screen, ReplacementPlan Plan);

    public enum CorrectionKind
    {
        /// <summary>Left as typed, then switched by hand: it should have converted.</summary>
        Missed,
        /// <summary>Converted, then undone: it should have been left.</summary>
        Wrong,
        /// <summary>A switch taken straight back: the miss it counted was no miss.</summary>
        Withdrawn,
    }

    /// <summary>A fix by hand, as a verdict on the automatic decision for a word typed in <see cref="Screen"/>.</summary>
    public sealed record Correction(CorrectionKind Kind, InputMode Screen);

    /// <summary>A conversion for the app to carry out, then report with <see cref="Finished"/>.</summary>
    /// <param name="Choices">The app picks the one the screen shows (or the input mode says).</param>
    /// <param name="KnownScreen">The word's mode is known, so where the screen cannot be checked it is trusted.</param>
    public sealed record Conversion(int Id, Kind Kind, IReadOnlyList<Choice> Choices, bool KnownScreen)
    {
        /// <summary>Keys to press once the input mode is Korean, after the plan's text: the last
        /// syllable, so the input method composes it and the next keys can join it.</summary>
        public string ComposeKeys { get; init; } = "";

        /// <summary>The same conversion made before <paramref name="boundary"/>, the key that ended the
        /// word, reaches the app: the app holds that key and sends it after, so the app's own
        /// autocorrect never sees the wrong word. Null when a plan does not end with it.</summary>
        public Conversion? Before(char boundary)
        {
            if (Kind != Kind.Automatic) return null;
            var held = new List<Choice>();
            foreach (var choice in Choices)
            {
                var plan = choice.Plan;
                if (plan.DeleteCount <= 0 || !plan.ExpectedOnScreen.EndsWith(boundary) || !plan.Insert.EndsWith(boundary)) return null;
                held.Add(new Choice(choice.Screen, new ReplacementPlan(plan.DeleteCount - 1, plan.ExpectedOnScreen[..^1],
                                                                       plan.Insert[..^1], plan.Target)));
            }
            return this with { Choices = held };
        }
    }

    public abstract record Anchor
    {
        /// <summary>The caret the app reports.</summary>
        public sealed record Caret : Anchor;
        /// <summary>A terminal's caret, found on screen from the text around it.</summary>
        public sealed record Terminal(string Before, string After, int PendingColumns) : Anchor;
    }

    /// <summary>The small label by the caret.</summary>
    /// <param name="Target">The language <see cref="Text"/> is in.</param>
    /// <param name="Hint">A key to press, shown faintly.</param>
    public sealed record Label(string Text, InputMode Target, string Hint, Anchor Anchor);

    /// <summary>Why a word was or was not converted, for the decision log.</summary>
    public sealed record Note(InputMode Screen, int Keys, bool? PreviousWasKorean, string Reason, double Margin, bool Converted)
    {
        public string Word { get; init; } = "";
        public string Trailing { get; init; } = "";
        public string Shown { get; init; } = "";
        public string Result { get; init; } = "";
        /// <summary>The line as followed, after the word.</summary>
        public string Line { get; init; } = "";
    }

    /// <summary>What a call asks the app to do.</summary>
    public sealed class Effects
    {
        public Conversion? Conversion { get; set; }
        public Note? Note { get; set; }
        /// <summary>Words learned, to be saved.</summary>
        public List<(string Keys, InputMode Meant)> Learned { get; } = [];
        /// <summary>Words to forget: a fix taken straight back.</summary>
        public List<string> Forgotten { get; } = [];
        /// <summary>Words learned as English with Korean after it, to be saved: the keys and how
        /// many stay English. A word has one lesson: this one replaces one in <see cref="Learned"/>.</summary>
        public List<(string Keys, int HeadKeys)> LearnedMixed { get; } = [];
        /// <summary>What a fix by hand says about the automatic decision here.</summary>
        public Correction? Correction { get; set; }
        /// <summary>Hide the label now.</summary>
        public bool HideLabel { get; set; }
        /// <summary>Call <see cref="Check"/> once the caret has rested a moment.</summary>
        public bool CheckSoon { get; set; }
        /// <summary>The switch found no word to fix: the person pressed it for the other language from here on,
        /// so the input mode goes over.</summary>
        public bool ToggleSource { get; set; }
    }

    public Decider? Decider { get; set; }
    /// <summary>Words fixed by hand: the language meant, by lowercased keys.</summary>
    public Dictionary<string, InputMode> Learned { get; set; } = new(StringComparer.Ordinal);
    /// <summary>Words fixed by hand into English with Korean after it (cps가): how many keys stay English.</summary>
    public Dictionary<string, int> LearnedMixed { get; set; } = new(StringComparer.Ordinal);
    public bool Automatic { get; set; } = true;
    public bool PreviewEnabled { get; set; } = true;
    /// <summary>Show the other reading of the word being typed from its first key, whatever the engine thinks of it.</summary>
    public bool PreviewAlways { get; set; }
    public bool CheckEnabled { get; set; } = true;
    /// <summary>Switch the word being typed as soon as it is sure to be the other language, before the space.</summary>
    public bool SwitchWhileTyping { get; set; } = true;

    public WordBuffer Buffer { get; private set; } = new();
    public TerminalLine Line { get; private set; } = new();
    /// <summary>The language of the word before, for the particle rule; null when unknown.</summary>
    public bool? PreviousWasKorean { get; private set; }
    /// <summary>Keys handled; the switch undoes an automatic conversion only if none came since.</summary>
    public int TypedCount { get; private set; }

    /// <summary>The switch right after an automatic conversion undoes it within this long.</summary>
    public double UndoWindow { get; set; } = 3.0;
    /// <summary>A word ended by a space stays the switch's while nothing else is typed.</summary>
    public double SwitchWindow { get; set; } = 600.0;

    private sealed record AutomaticRecord(int Id, string Word, string Trailing, InputMode Screen, ReplacementPlan Plan, int TypedCount, double At);

    private AutomaticRecord? lastAutomatic;
    /// <summary>Set by Backspace straight after an automatic conversion: the next word is left as
    /// typed, and the same keys again are learned (spec 10.1 item 4).</summary>
    private (string Keys, InputMode Screen)? editing;
    private int backspacesSinceAutomatic;
    /// <summary>The word by a caret the person moved back, while its other reading is shown.</summary>
    public (string Keys, InputMode Screen, string Trailing)? Checked { get; private set; }
    /// <summary>The last boundary closed a bracket or quote, and the word now typed came straight after it.</summary>
    private bool closingBefore;
    private bool wordAfterClosing;
    private string previewWord = "";
    private int previewRun;
    private int mistypedRun;
    private int nextID;

    private sealed record PendingManual(string Word, string Trailing, bool InLine, List<int> Breaks, bool Whole, SwitchStep? Step = null);
    private readonly Dictionary<int, PendingManual> pendingManual = [];
    private readonly Dictionary<int, AutomaticRecord> pendingUndo = [];
    /// <summary>The rounds of forms a first press of the switch offered, by the mode each is for.</summary>
    private readonly Dictionary<int, Dictionary<InputMode, List<SwitchForm>>> pendingRounds = [];

    public TypingSession(Decider? decider = null) => Decider = decider;

    /// <summary>The session's decider with the person's learned words, as the Swift engine
    /// stamps them on its copy before each use.</summary>
    private Decider? Current()
    {
        if (Decider is null) return null;
        Decider.Learned = Learned;
        Decider.LearnedMixed = LearnedMixed;
        return Decider;
    }

    // MARK: Keys

    /// <param name="screen">The input mode the key goes in, null when it is neither.</param>
    /// <param name="inTerminal">The frontmost app is a terminal.</param>
    /// <returns>For a boundary, possibly an automatic conversion; the app holds the keys typed after it until the conversion is done.</returns>
    public Effects KeyPressed(Key key, InputMode? screen, bool inTerminal, double now)
    {
        TypedCount += 1;
        var effects = new Effects();
        if (key.Kind != KeyKind.Letter) surelyRun = 0;
        if (key.Kind != KeyKind.Backspace) erasedWord = false;
        switch (key.Kind)
        {
            case KeyKind.Letter:
                EndCheck();
                if (Buffer.Current.Length == 0)
                {
                    wordAfterClosing = closingBefore;
                    // Keys typed straight on to letters on screen (⌫ back into a word, then the rest typed
                    // again: 어|렵다고, 드릴|께요) go on a word whose start is not theirs.
                    // After the person's own switch of the input mode they are a part of their own (1password,
                    // then 에 typed as dp).
                    startedOnLetters = !goesOnFromSwitch && Line.BeforeCaret.Length > 0 && char.IsLetterOrDigit(Line.BeforeCaret[^1]);
                    wordIsWhole = !goesOnFromSwitch && !startedOnLetters;
                    goesOnFromSwitch = false;
                    switchedThisWord = false;
                    switchedFrom = null;
                    switchedEarly = false;
                    keptByPerson = false;
                    setByPerson = null;
                    lastContinued = null;
                    surelyRun = 0;
                }
                closingBefore = false;
                Buffer.Type(key.Character, screen == InputMode.Korean);
                effects.Conversion = SwitchedWhileTyping(screen, inTerminal);
                break;
            case KeyKind.Boundary or KeyKind.Opener:
                // `(` ends the word before it as a space does.
                EndCheck();
                goesOnFromSwitch = false;
                Buffer.Boundary(key.Character, now);
                if (Buffer.EndedWord is { } ended)
                    effects = WordEnded(ended.Word, ended.Trailing, ended.Breaks, screen, inTerminal, now);
                else
                    Line.Type(key.Character.ToString());
                closingBefore = ")]}'\"".Contains(key.Character);
                wordAfterClosing = false;
                break;
            case KeyKind.Backspace:
                EndCheck();
                BackspacePressed(screen);
                break;
            case KeyKind.Left or KeyKind.Right or KeyKind.CaretElsewhere:
                effects.HideLabel = true;
                CaretMoved(key, screen, inTerminal);
                effects.CheckSoon = CheckEnabled;
                break;
            case KeyKind.Reset:
                ContextLost();
                break;
        }
        return effects;
    }

    /// <summary>A shortcut, a click outside a terminal, a change of app: the caret may be anywhere.</summary>
    public void ContextLost()
    {
        Buffer.Reset();
        Line.Reset();
        PreviousWasKorean = null;
        editing = null;
        // ⌘A then ⌫ is no going back over the last conversion.
        lastAutomatic = null;
        lastSwitch = null;
        leftAlone = null;
        goesOnFromSwitch = false;
        EndCheck();
    }

    /// <summary>The person switched the input mode: a new word starts, but the sentence goes on.
    /// Switched back, mid-word, to the mode the session switched the word from while it was
    /// typed: that switch was wrong. The word goes back to its keys in that mode and goes on
    /// there, and is kept so at its end (learned, as an undo would).</summary>
    /// <param name="previous">The mode the word so far was typed in.</param>
    public Effects SourceSwitched(InputMode? previous)
    {
        var effects = new Effects();
        if (Automatic && switchedFrom is { } started && previous is { } prior && prior != started
            && Buffer.Current.Length > 0 && Buffer.Breaks.Count == 0)
        {
            var word = Buffer.Current;
            if (ManualPlan(word, "", prior, []) is { } plan && plan.Target == started && FlipsWhole(word, plan, prior))
            {
                var composeKeys = "";
                if (started == InputMode.Korean)
                {
                    var tail = WordBuffer.LastSyllableLengthOf(word);
                    composeKeys = Text.Suffix(word, tail);
                    var head = KeyStroke.Keys(Text.DropLast(word, tail)) is { } strokes ? TwoSetKorean.Compose(strokes) : "";
                    plan = plan with { Insert = head, Target = InputMode.Korean };
                }
                switchedFrom = null;
                switchedEarly = false;
                keptByPerson = true;
                Buffer.Restart(word, composeKeys.Length);
                effects.Conversion = MakeConversion(Kind.WhileTyping, [new Choice(prior, plan)], true, composeKeys);
                return effects;
            }
        }
        CommitWord(previous);
        EndCheck();
        return effects;
    }

    /// <summary>Drops the word being typed, as after a conversion; the line keeps it.</summary>
    public void DropWord() => Buffer.Reset();

    /// <summary>The word being typed has ended without a boundary; the line takes what it shows.</summary>
    private void CommitWord(InputMode? screen)
    {
        if (Buffer.Current.Length > 0 && screen is { } mode)
        {
            Line.Type(mode == InputMode.Korean ? Buffer.KoreanReading : Buffer.Current);
            // The keys after it go on the same word on screen: what they make is part of one.
            goesOnFromSwitch = true;
        }
        Buffer.Reset();
    }

    private void BackspacePressed(InputMode? screen)
    {
        var before = Buffer.Current;
        if (screen is { } mode) Buffer.Backspace(mode == InputMode.Korean);
        else Buffer.Reset();
        if (before.Length == 0) Line.Backspace();
        else if (Buffer.Current.Length == 0) erasedWord = true;
        // Going back over an automatic conversion, with nothing else typed since.
        if (lastAutomatic is not { } last || TypedCount - last.TypedCount != backspacesSinceAutomatic + 1
            || ManualConversion.ConvertiblePiece(last.Word, last.Trailing) is not var (piece, _))
            return;
        backspacesSinceAutomatic += 1;
        editing = (piece.ToLowerInvariant(), last.Screen);
    }

    private void CaretMoved(Key key, InputMode? screen, bool inTerminal)
    {
        CommitWord(screen);
        PreviousWasKorean = null;
        editing = null;
        EndCheck();
        if (!inTerminal) { Line.Reset(); return; }
        switch (key.Kind)
        {
            case KeyKind.Left: Line.Left(); break;
            case KeyKind.Right: Line.Right(); break;
            default: Line.Reset(); break;
        }
    }

    private void EndCheck() => Checked = null;

    // MARK: Automatic conversion

    private static string ResultOf(string shown, string trailing, ReplacementPlan? plan) =>
        plan is null ? shown + trailing
                     : Text.DropLast(shown + trailing, Math.Min(plan.DeleteCount, shown.Length + trailing.Length)) + plan.Insert;

    private Effects WordEnded(string word, string trailing, List<int> breaks, InputMode? screenOrNull, bool inTerminal, double now)
    {
        var effects = new Effects();
        var left = leftAlone;
        leftAlone = null;
        endedSure = null;
        lastContinued = null;
        var set = setByPerson;
        setByPerson = null;
        var shownWord = screenOrNull == InputMode.Korean ? WordBuffer.KoreanReadingOf(word, breaks) : word;
        if (!Automatic || Current() is not { } decider || screenOrNull is not { } screen)
        {
            if (screenOrNull is not null) Line.Type(shownWord + trailing);
            PreviousWasKorean = screenOrNull is { } m ? m == InputMode.Korean : null;
            return effects;
        }
        // Fixed with Backspace in a way plain composing would not show (가ㄱ, not 각): the
        // screen is the person's, left as it is; the switch still takes it.
        if (shownWord != Reading(word, screen))
        {
            Line.Type(shownWord + trailing);
            PreviousWasKorean = screen == InputMode.Korean;
            effects.Note = new Note(screen, word.Length, null, "고치는 중", 0, false)
            {
                Word = word, Trailing = trailing, Shown = shownWord, Result = shownWord + trailing, Line = Line.Text,
            };
            return effects;
        }
        // Switched by the person while typed, nothing typed after: the word is what the switch made it (sns,
        // not 눈 again at the space). Learned when it would have been changed.
        if (set == word)
        {
            var prior = PreviousWasKorean;
            Line.Type(shownWord + trailing);
            PreviousWasKorean = screen == InputMode.Korean;
            if (decider.Judge(word, trailing, screen, prior, inTerminal).Plan is not null
                && ManualConversion.ConvertiblePiece(word, trailing) is var (setPiece, _) && setPiece.Length >= 2)
                effects.Learned.Add(Learn(setPiece.ToLowerInvariant(), screen));
            effects.Note = new Note(screen, word.Length, null, "스위치로 정함", 0, false)
            {
                Word = word, Trailing = trailing, Shown = shownWord, Result = shownWord + trailing, Line = Line.Text,
            };
            return effects;
        }
        if (keptByPerson)
        {
            // Switched back by the person: as typed, and learned.
            keptByPerson = false;
            Line.Type(shownWord + trailing);
            PreviousWasKorean = screen == InputMode.Korean;
            if (ManualConversion.ConvertiblePiece(word, trailing) is var (piece, _) && piece.Length >= 2)
                effects.Learned.Add(Learn(piece.ToLowerInvariant(), screen));
            effects.Note = new Note(screen, word.Length, null, "치는 중 바꿈을 되돌림 (학습)", 0, false)
            {
                Word = word, Trailing = trailing, Shown = shownWord, Result = shownWord + trailing, Line = Line.Text,
            };
            return effects;
        }
        var wasEditing = editing;
        if (editing is not null)
        {
            // Only the space after a word converted to English taken back, and a particle typed
            // on to it in English mode (cps, ⌫, rk): the particle is Korean (cps가).
            if (lastAutomatic is { Trailing: " " } converted && converted.Plan.Target == InputMode.English && backspacesSinceAutomatic == 1
                && screen == InputMode.English && word.All(Text.IsAsciiLetter) && KeyStroke.Keys(word) is { } particleKeys
                && JosaSplitter.ParticleSet.Contains(TwoSetKorean.Compose(particleKeys)))
            {
                editing = null;
                lastAutomatic = null;
                var particle = TwoSetKorean.Compose(particleKeys);
                var attach = new ReplacementPlan(word.Length + trailing.Length, word + trailing, particle + trailing, InputMode.Korean);
                Line.Type(particle + trailing);
                PreviousWasKorean = true;
                effects.Note = new Note(screen, word.Length, false, "조사 이어 붙임", 0, true)
                {
                    Word = word, Trailing = trailing, Shown = word, Result = particle + trailing, Line = Line.Text,
                };
                effects.Conversion = MakeConversion(Kind.Automatic, [new Choice(screen, attach)], false);
                return effects;
            }
            editing = null;
        }
        // Only the space after a conversion taken back: a word glued on to it (cps가, then cpsfmf
        // for cps를), not the conversion gone back over; it is judged as any word.
        var gluedOn = lastAutomatic is { Trailing: " " } && backspacesSinceAutomatic == 1;
        // Gone back over a conversion, then a different word typed whole in the mode it left (gowntpdy for
        // 해주세요 after gonwtpdy): the mode was the session's, not the person's, so a word sure to be the other
        // language is converted as any.
        var typedOverSwitch = wasEditing is { } over && !startedOnLetters && wordIsWhole && over.Keys != word.ToLowerInvariant()
            && decider.Judge(word, trailing, screen, PreviousWasKorean, inTerminal) is { Plan: not null } overVerdict
            && overVerdict.Reason is Engine.Decider.Reason.CommonWord or Engine.Decider.Reason.KnownWord or Engine.Decider.Reason.Learned;
        if (wasEditing is { } edit && !gluedOn && !typedOverSwitch)
        {
            // Going back over a conversion: leave this word as typed. Typing the original keys
            // again says the conversion was wrong.
            Line.Type(Reading(word, screen) + trailing);
            PreviousWasKorean = screen == InputMode.Korean;
            var keys = ManualConversion.ConvertiblePiece(word, trailing) is var (p, _) ? p.ToLowerInvariant() : null;
            // Never jamo kept as Korean (ㅕㄴㄷㄱ들이): typed again, that was trying it once more.
            var retyped = keys == edit.Keys && screen == edit.Screen
                          && !(screen == InputMode.Korean && Reading(word, screen).Any(Text.IsLoneJamo));
            if (retyped) effects.Learned.Add(Learn(edit.Keys, edit.Screen));
            effects.Note = new Note(screen, word.Length, null, retyped ? "고쳐 다시 침 (학습)" : "고치는 중", 0, false)
            {
                Word = word, Trailing = trailing, Shown = Reading(word, screen), Result = Reading(word, screen), Line = Line.Text,
            };
            return effects;
        }
        // Typed on to letters on screen: the rest of a word whose start the session never saw (셨다는 after 르,
        // 께요 after 드릴), no word to judge. Left as typed; the switch still takes it.
        if (startedOnLetters && !gluedOn)
        {
            var asTyped = Reading(word, screen);
            lastContinued = word;
            Line.Type(asTyped + trailing);
            PreviousWasKorean = screen == InputMode.Korean;
            effects.Note = new Note(screen, word.Length, null, "이어 친 단어", 0, false)
            {
                Word = word, Trailing = trailing, Shown = asTyped, Result = asTyped + trailing, Line = Line.Text,
            };
            return effects;
        }
        var verdict = decider.Judge(word, trailing, screen, PreviousWasKorean, inTerminal, wordAfterClosing);
        var shown = Reading(word, screen);
        var plan = verdict.Plan;
        var reason = Decider.Label(verdict.Reason);
        // Switched while typed: the space decides as if it had not been, from the mode the word
        // was started in, and the screen is brought to that. Never flipped back whole.
        if (switchedFrom is { } started)
        {
            plan = null;
            reason = "치는 중 바꿈";
            var then = decider.Judge(word, trailing, started, PreviousWasKorean, inTerminal, wordAfterClosing);
            var before = Reading(word, started) + trailing;
            var meant = then.Plan is { } thenPlan ? Text.DropLast(before, thenPlan.DeleteCount) + thenPlan.Insert : before;
            var nowText = shown + trailing;
            // Switched by the odds alone: the whole word takes it back when it is sure the word
            // was meant as typed (a word of that language, a command, a learned word) or a Korean
            // slip (aben is 모두 mistyped, 뮤두), not when it is merely too short to tell (dl at a
            // sentence's start is 이) or broken (dlallw is no English). Unclear, the keys' look
            // decides (margin: Korean over English).
            var leansAsTyped = then.Reason == Engine.Decider.Reason.Unclear && (started == InputMode.Korean) == (then.Margin > 0);
            var sureAsTyped = then.Plan is null && (SureReasons.Contains(then.Reason) || leansAsTyped);
            // Never a head put back as typed that is no sure word there (tkaqnrhf of 삼부골2로, switched to Korean
            // from its first keys): the switch read it better.
            var unsureHead = then.Plan is not null && !KeptHeadIsSure(word, before, meant, started, decider, PreviousWasKorean, inTerminal);
            if (meant != nowText && !unsureHead && (meant != before || (switchedEarly && sureAsTyped)))
            {
                var kept = CommonPrefix(nowText, meant);
                var insert = meant[kept..];
                plan = new ReplacementPlan(nowText.Length - kept, nowText[kept..], insert,
                                           insert.Any(c => !Text.IsAscii(c) && char.IsLetter(c)) ? InputMode.Korean : InputMode.English);
                reason = "치는 중 바꿈+" + Decider.Label(then.Reason);
            }
        }
        // Sure of this word as Korean, the word just before, left as English for being short or
        // unclear, goes with it when it is a Korean word too: dj dkssud is 어 안녕.
        if (left is { } leftWord && plan is { } current && screen == InputMode.English && current.Target == InputMode.Korean
            && current.ExpectedOnScreen == word + trailing && leftWord.TypedCount + word.Length + 1 == TypedCount
            && leftWord.Trailing == " " && decider.KoreanInContext(leftWord.Word))
        {
            var leftKorean = Reading(leftWord.Word, InputMode.Korean);
            plan = new ReplacementPlan(leftWord.Word.Length + 1 + current.DeleteCount, leftWord.Word + " " + current.ExpectedOnScreen,
                                       leftKorean + " " + current.Insert, InputMode.Korean);
            reason += "+앞 단어";
        }
        Line.Type(shown + trailing);
        if (plan is not null) Line.ReplaceBeforeCaret(plan.DeleteCount, plan.Insert);
        effects.Note = new Note(screen, word.Length, PreviousWasKorean, reason, verdict.Margin, plan is not null)
        {
            Word = word, Trailing = trailing, Shown = shown, Result = ResultOf(shown, trailing, plan), Line = Line.Text,
        };
        PreviousWasKorean = (plan?.Target ?? screen) == InputMode.Korean;
        if (plan is null)
        {
            if (switchedFrom is null && SureAsTyped(word, trailing, screen, verdict.Reason, decider)) endedSure = TypedCount;
            if (screen == InputMode.English
                && verdict.Reason is Engine.Decider.Reason.TooShort or Engine.Decider.Reason.Unclear or Engine.Decider.Reason.Chat)
                leftAlone = (word, trailing, TypedCount);
            if (switchedFrom is { } from) RecordSwitchWhileTyped(word, trailing, from, shown + trailing, screen, now);
            return effects;
        }
        var conversion = MakeConversion(Kind.Automatic, [new Choice(screen, plan)], false);
        // Recorded now, not when it is done: a Backspace may come first.
        lastAutomatic = new AutomaticRecord(conversion.Id, word, trailing, screen, plan, TypedCount, now);
        if (switchedFrom is { } origin && plan.DeleteCount <= shown.Length + trailing.Length)
        {
            var fixedText = Text.DropLast(shown + trailing, plan.DeleteCount) + plan.Insert;
            RecordSwitchWhileTyped(word, trailing, origin, fixedText, plan.Target, now, conversion.Id);
        }
        backspacesSinceAutomatic = 0;
        effects.Conversion = conversion;
        return effects;
    }

    private static int CommonPrefix(string a, string b)
    {
        var kept = 0;
        while (kept < a.Length && kept < b.Length && a[kept] == b[kept]) kept++;
        return kept;
    }

    /// <summary>A word switched while typed, now ended, counts as converted automatically from the
    /// mode it was started in: the switch straight after takes it all back.</summary>
    private void RecordSwitchWhileTyped(string word, string trailing, InputMode started, string shown, InputMode target,
                                        double now, int? id = null)
    {
        var before = Reading(word, started) + trailing;
        var conversionID = id ?? ++nextID;
        lastAutomatic = new AutomaticRecord(conversionID, word, trailing, started,
                                            new ReplacementPlan(before.Length, before, shown, target), TypedCount, now);
        backspacesSinceAutomatic = 0;
    }

    // MARK: The switch

    /// <summary>The switch key on its own.</summary>
    /// <param name="screenText">For an app that reports its text, what is before and after the
    /// caret; asked only when the session has no word of its own.</param>
    public Effects SwitchPressed(double now, bool inTerminal, Func<(string Before, string After)?> screenText)
    {
        var effects = new Effects { HideLabel = true };
        // Right after an automatic conversion, with nothing typed since: undo it.
        if (lastAutomatic is { } last && TypedCount == last.TypedCount && now - last.At <= UndoWindow)
        {
            lastAutomatic = null;
            var undo = new ReplacementPlan(last.Plan.Insert.Length, last.Plan.Insert, last.Plan.ExpectedOnScreen, last.Screen);
            effects.Conversion = MakeConversion(Kind.Undo, [new Choice(last.Plan.Target, undo)], true);
            pendingUndo[effects.Conversion.Id] = last;
            Buffer.Reset();
            return effects;
        }
        lastAutomatic = null;
        // Straight after a word left as typed for sure, nothing typed since: the switch is for the language of
        // what comes next (이것을 then ⌘, px), not for that word.
        if (Buffer.Current.Length == 0 && Checked is null && (lastSwitch is not { } recent || recent.TypedCount != TypedCount)
            && endedSure == TypedCount)
        {
            endedSure = null;
            effects.ToggleSource = true;
            return effects;
        }
        // The switch again with nothing typed since: the next form of the word (cpsrk, cps가,
        // 첸가), and from the last the word goes back as it was.
        if (lastSwitch is { } done && TypedCount == done.TypedCount)
        {
            lastSwitch = null;
            Conversion conversion;
            if (done.Round is { } round)
            {
                var next = new SwitchStep(round.Forms, (round.At + 1) % round.Forms.Count);
                var from = round.Form;
                conversion = MakeConversion(Kind.Manual, [new Choice(from.Mode, from.PlanTo(next.Form))], true);
                pendingManual[conversion.Id] = new PendingManual(done.Word, done.Trailing, done.InLine, done.Breaks, done.Whole, next);
            }
            else
            {
                var back = new ReplacementPlan(done.Plan.Insert.Length, done.Plan.Insert, done.Plan.ExpectedOnScreen, done.Screen);
                conversion = MakeConversion(Kind.Manual, [new Choice(done.Plan.Target, back)], true);
                pendingManual[conversion.Id] = new PendingManual(done.Word, done.Trailing, done.InLine, done.Breaks, done.Whole);
            }
            Buffer.Reset();
            effects.Conversion = conversion;
            return effects;
        }
        // The word being typed was erased: the switch is for typing it again in the other language. The word now
        // before the caret was finished long before.
        if (erasedWord && Buffer.Current.Length == 0)
        {
            erasedWord = false;
            EndCheck();
            Buffer.Reset();
            effects.ToggleSource = true;
            return effects;
        }
        // The word being typed or just ended; else the one a moved caret rests after; else the
        // one before the caret on screen.
        (string Word, string Trailing, InputMode? Screen, bool InLine, List<int> Breaks)? target = null;
        var whole = true;
        if (Buffer.Target(now, SwitchWindow) is { } buffered)
        {
            target = (buffered.Word, buffered.Trailing, null, buffered.Trailing.Length > 0, buffered.Breaks);
            whole = wordIsWhole;
        }
        else if (Checked is { } check)
        {
            target = (check.Keys, check.Trailing, check.Screen, inTerminal, []);
        }
        else if (inTerminal)
        {
            if (WordEnding(Line.BeforeCaret, Line.AfterCaret) is { } found) target = (found.Keys, found.Trailing, found.Screen, true, []);
        }
        else if (screenText() is { } text && WordEnding(text.Before, text.After) is { } onScreen)
        {
            target = (onScreen.Keys, onScreen.Trailing, onScreen.Screen, false, []);
        }
        // Only the keys typed on to the word before, never that word: it was finished.
        if (lastContinued is { } continued && target is { } ending && ending.Word.Length > continued.Length
            && ending.Word.ToLowerInvariant().EndsWith(continued.ToLowerInvariant(), StringComparison.Ordinal))
        {
            target = (continued, ending.Trailing, ending.Screen, ending.InLine, []);
            whole = false;
        }
        lastContinued = null;
        EndCheck();
        Buffer.Reset();
        // No word to fix: the switch is for the other language from here on.
        if (target is not { } t)
        {
            effects.ToggleSource = true;
            return effects;
        }
        var choices = new List<Choice>();
        var rounds = new Dictionary<InputMode, List<SwitchForm>>();
        foreach (var mode in new[] { InputMode.English, InputMode.Korean })
        {
            if (t.Screen is { } only && only != mode) continue;
            if (SwitchPlan(t.Word, t.Trailing, mode, t.Breaks, Current()) is not { } plan) continue;
            if (SwitchRound(t.Word, t.Trailing, mode, plan) is { } forms)
            {
                rounds[mode] = forms;
                choices.Add(new Choice(mode, forms[0].PlanTo(forms[1])));
            }
            else
            {
                choices.Add(new Choice(mode, plan));
            }
        }
        var manual = MakeConversion(Kind.Manual, choices, t.Screen is not null);
        pendingManual[manual.Id] = new PendingManual(t.Word, t.Trailing, t.InLine, t.Breaks, whole);
        pendingRounds[manual.Id] = rounds;
        effects.Conversion = manual;
        return effects;
    }

    /// <summary>A form the switch turns a word into: the text over the word's letters (and what
    /// follows them), the mode it leaves the input method in, and, for English with Korean after
    /// it, how many keys stay English.</summary>
    internal sealed record SwitchForm(string Text, InputMode Mode, int? HeadKeys)
    {
        public ReplacementPlan PlanTo(SwitchForm other) => new(Text.Length, Text, other.Text, other.Mode);
    }

    /// <summary>Where a press of the switch got to in a word's round of forms (0: back as typed).</summary>
    internal sealed record SwitchStep(List<SwitchForm> Forms, int At)
    {
        public SwitchForm Form => Forms[At];
    }

    /// <summary>For a word that may be English with a Korean particle (cpsrk, 첸가), the forms the
    /// switch goes round: as typed, then the likelier of cps가 and the whole word flipped, then
    /// the other. Null for any other word: the switch flips it and back.</summary>
    private List<SwitchForm>? SwitchRound(string word, string trailing, InputMode screen, ReplacementPlan flip)
    {
        if (Current() is not { } decider || ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _)
            || decider.ParticleSplit(piece) is not var (headKeys, first)
            || ManualConversion.MixedPlan(word, trailing, screen, headKeys) is not { } mixed
            // The flip already splits it (APIfmf is API를).
            || flip.Insert == mixed.Insert || flip.DeleteCount != mixed.DeleteCount)
            return null;
        var asTyped = new SwitchForm(flip.ExpectedOnScreen, screen, null);
        var flipped = new SwitchForm(flip.Insert, flip.Target, null);
        var split = new SwitchForm(mixed.Insert, InputMode.Korean, headKeys);
        return first ? [asTyped, split, flipped] : [asTyped, flipped, split];
    }

    /// <summary>How a Korean screen shows <paramref name="piece"/>, the letters <paramref name="word"/> ends with.</summary>
    internal static string KoreanPiece(string word, string piece, List<int> breaks)
    {
        var start = word.Length - piece.Length;
        return WordBuffer.KoreanReadingOf(piece, breaks.Where(b => b > start).Select(b => b - start).ToList());
    }

    /// <summary>The switch's plan, with the Korean reading as the screen has it after Backspace
    /// (가ㄱ is two characters to delete, 각 one).</summary>
    internal static ReplacementPlan? ManualPlan(string word, string trailing, InputMode screen, List<int> breaks)
    {
        if (ManualConversion.Plan(word, trailing, screen) is not { } plan) return null;
        if (screen != InputMode.Korean || breaks.Count == 0
            || ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, moved) || KeyStroke.Keys(piece) is not { } keys)
            return plan;
        // The piece ends the word, before any separators moved to the trailing text.
        var end = word.Length - (moved.Length - trailing.Length);
        var start = end - piece.Length;
        var shown = WordBuffer.KoreanReadingOf(piece, breaks.Where(b => b > start && b < end).Select(b => b - start).ToList());
        var extra = shown.Length - TwoSetKorean.Compose(keys).Length;
        if (extra == 0) return plan;
        return plan with { DeleteCount = plan.DeleteCount + extra, ExpectedOnScreen = shown + moved };
    }

    /// <summary>The switch's plan for a word with digits or marks in it: the letters on both sides flip and the
    /// digits and marks stay (ㅇㅁ3ㅗㅕㅜㅜㅛ is da3hunny, ㅡㅔ3 is mp3, not ㅇㅁ3hunny), back to a part that reads
    /// right as it is (했다.ㅗ디ㅣㅐ keeps 했다, llama.체ㅔ keeps llama).</summary>
    internal static ReplacementPlan? SwitchPlan(string word, string trailing, InputMode screen, List<int> breaks, Decider? decider)
    {
        static bool IsLetter(char c) => c is >= 'a' and <= 'z' or >= 'A' and <= 'Z';
        string Shown(int start, int end)
        {
            var keys = word[start..end];
            return screen == InputMode.English
                ? keys : WordBuffer.KoreanReadingOf(keys, breaks.Where(b => b > start && b < end).Select(b => b - start).ToList());
        }
        // Digits and marks after the last letters stay where they are, after the word.
        var end = word.Length;
        while (end > 0 && !IsLetter(word[end - 1])) end--;
        var start = end;
        while (start > 0 && IsLetter(word[start - 1])) start--;
        if (start == end) return null;
        var after = word[end..] + trailing;
        if (ManualPlan(word[start..end], after, screen, breaks.Where(b => b > start && b < end).Select(b => b - start).ToList())
            is not { } last)
            return null;
        // Only when the last letters flip whole: cps가 typed on English keeps what is before it.
        if (start == 0 || last.ExpectedOnScreen != Shown(start, end) + after) return last;
        string shownBefore = "", insertBefore = "";
        var cut = start;
        while (cut > 0)
        {
            var marks = cut;
            while (marks > 0 && !IsLetter(word[marks - 1])) marks--;
            var letters = marks;
            while (letters > 0 && IsLetter(word[letters - 1])) letters--;
            if (letters == marks) break;
            var keys = word[letters..marks];
            var reading = Shown(letters, marks);
            if (!FlipsBesides(keys, reading, screen, decider) || KeyStroke.Keys(keys) is not { } strokes) break;
            var between = word[marks..cut];
            shownBefore = reading + between + shownBefore;
            insertBefore = (screen == InputMode.English ? TwoSetKorean.Compose(strokes) : keys) + between + insertBefore;
            cut = letters;
        }
        if (insertBefore.Length == 0) return last;
        return new ReplacementPlan(shownBefore.Length + last.DeleteCount, shownBefore + last.ExpectedOnScreen,
                                   insertBefore + last.Insert, last.Target);
    }

    /// <summary>Whether letters before a digit or mark flip with the word after it: they show no word of their
    /// screen as typed (ㅇㅁ, 첸), and on English keys they read as Korean.</summary>
    internal static bool FlipsBesides(string keys, string reading, InputMode screen, Decider? decider)
    {
        if (screen == InputMode.Korean)
        {
            if (reading.Any(Text.IsLoneJamo)) return true;
            return decider is not null && decider.KoreanCount(reading) < decider.Limits.CommonKorean;
        }
        if (decider is null || KeyStroke.Keys(keys) is not { } strokes) return false;
        var korean = TwoSetKorean.Compose(strokes);
        return !korean.Any(Text.IsLoneJamo)
            && decider.EnglishWords.Count(keys.ToLowerInvariant()) < decider.Limits.KnownEnglish
            && decider.KoreanCount(korean) >= decider.Limits.CommonKorean;
    }

    /// <summary>The app carried out <paramref name="conversion"/> (<paramref name="carried"/> is the choice made) or gave it up (null).</summary>
    public Effects Finished(Conversion conversion, Choice? carried)
    {
        var effects = new Effects();
        switch (conversion.Kind)
        {
            case Kind.Automatic:
                if (carried is null && lastAutomatic?.Id == conversion.Id)
                {
                    lastAutomatic = null;
                    editing = null;
                }
                break;
            case Kind.WhileTyping:
                // Not carried out: what the screen shows is no longer known.
                if (carried is null) Buffer.Reset();
                break;
            case Kind.Undo:
            {
                if (!pendingUndo.Remove(conversion.Id, out var last) || carried is null) return effects;
                Line.ReplaceBeforeCaret(carried.Plan.DeleteCount, carried.Plan.Insert);
                if (ManualConversion.ConvertiblePiece(last.Word, last.Trailing) is var (piece, _))
                {
                    var keys = piece.ToLowerInvariant();
                    // A common word is learned on the second undo: one switch pressed for
                    // something else must not stop 것은 or 그동안 from ever converting again.
                    undoneOnce[keys] = undoneOnce.GetValueOrDefault(keys) + 1;
                    if (undoneOnce[keys] >= 2 || !IsCommon(keys, carried.Screen)) effects.Learned.Add(Learn(keys, last.Screen));
                }
                PreviousWasKorean = last.Screen == InputMode.Korean;
                effects.Correction = new Correction(CorrectionKind.Wrong, last.Screen);
                break;
            }
            case Kind.Manual:
            {
                pendingRounds.Remove(conversion.Id, out var rounds);
                if (!pendingManual.Remove(conversion.Id, out var target) || carried is null) return effects;
                var step = target.Step ?? (rounds is not null && rounds.TryGetValue(carried.Screen, out var forms) ? new SwitchStep(forms, 1) : null);
                // The word being typed, flipped whole: the keys after it go on with it.
                var continues = !target.InLine && FlipsWhole(target.Word, carried.Plan, carried.Screen);
                if (continues)
                {
                    Buffer.Restart(target.Word);
                    setByPerson = target.Word;
                }
                else if (target.InLine) Line.ReplaceBeforeCaret(carried.Plan.DeleteCount, carried.Plan.Insert);
                else Line.Type(carried.Plan.Insert);
                // Typed into the line now, unless it went on as the word being typed.
                lastSwitch = new SwitchRecord(carried.Plan, carried.Screen, target.Word, target.Trailing, target.InLine || !continues,
                                              target.Breaks, target.Whole, TypedCount, step);
                PreviousWasKorean = carried.Plan.Target == InputMode.Korean;
                if (step is not null) return LearnRound(step, target.Word, target.Trailing, target.Whole, carried.Screen, effects);
                if (ManualConversion.Lesson(target.Word, target.Trailing, carried.Plan) is not var (lessonKeys, lessonMeant)) return effects;
                // The same word switched straight back: the first switch was a mistake, so
                // whatever it taught goes, and the word is as it was.
                if (lastManual is { } previous && previous.Keys == lessonKeys && TypedCount == previous.TypedCount)
                {
                    lastManual = null;
                    if (previous.Before is { } prior) Learned[lessonKeys] = prior; else Learned.Remove(lessonKeys);
                    if (previous.Taught) effects.Forgotten.Add(lessonKeys);
                    if (previous.Before is { } restored && previous.Taught) effects.Learned.Add((lessonKeys, restored));
                    if (previous.CountedMiss) effects.Correction = new Correction(CorrectionKind.Withdrawn, previous.Screen);
                    // Nor does it count toward learning the word.
                    if (!previous.Taught && switchedOnce.TryGetValue(lessonKeys, out var count))
                    {
                        if (count > 1) switchedOnce[lessonKeys] = count - 1; else switchedOnce.Remove(lessonKeys);
                    }
                    return effects;
                }
                // Fixed by hand once, done automatically from now on, if the fix makes a word. A fix that makes no
                // word the lists know (db, 한번 to gksqjs) and a word common the other way (ro is 개) are learned the
                // second time: one may be a slip, two are meant.
                // A word switched while typed and switched back: the person said what it is.
                var takesBackSwitchWhileTyping = switchedThisWord && !target.InLine;
                var makesWord = takesBackSwitchWhileTyping || MakesAWord(lessonKeys, lessonMeant, carried.Plan.Insert);
                var taught = target.Whole && lessonKeys.Length >= 2;
                if (taught && (!makesWord || IsCommon(lessonKeys, carried.Screen)))
                {
                    switchedOnce[lessonKeys] = switchedOnce.GetValueOrDefault(lessonKeys) + 1;
                    taught = switchedOnce[lessonKeys] >= 2;
                }
                // A whole word left as typed and switched by hand was a miss here.
                var missed = target.Whole && !takesBackSwitchWhileTyping;
                if (missed) effects.Correction = new Correction(CorrectionKind.Missed, carried.Screen);
                lastManual = new ManualRecord(lessonKeys, Learned.TryGetValue(lessonKeys, out var had) ? had : null,
                                              LearnedMixed.TryGetValue(lessonKeys, out var hadMixed) ? hadMixed : null,
                                              TypedCount, taught, carried.Screen, missed);
                if (taught) effects.Learned.Add(Learn(lessonKeys, lessonMeant));
                break;
            }
        }
        return effects;
    }

    private sealed record ManualRecord(string Keys, InputMode? Before, int? BeforeMixed, int TypedCount, bool Taught, InputMode Screen,
                                       bool CountedMiss);

    /// <summary>What a press in a word's round teaches: the form it got to, learned for the word's
    /// keys (cps가 for cpsrk), in place of what the press before taught; back as typed, the word is
    /// as it was before the round.</summary>
    private Effects LearnRound(SwitchStep step, string word, string trailing, bool whole, InputMode screen, Effects effects)
    {
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _)) return effects;
        var keys = piece.ToLowerInvariant();
        (InputMode? Meant, int? Mixed) now = (Learned.TryGetValue(keys, out var meant) ? meant : null,
                                              LearnedMixed.TryGetValue(keys, out var head) ? head : null);
        var before = now;
        var countedMiss = false;
        var firstScreen = screen;
        if (lastManual is { } last && last.Keys == keys && TypedCount == last.TypedCount)
        {
            before = (last.Before, last.BeforeMixed);
            countedMiss = last.CountedMiss;
            firstScreen = last.Screen;
        }
        // What the word is learned as after this press: as before the round, or the form got to.
        var after = before;
        var taught = step.At != 0 && whole && keys.Length >= 2;
        if (taught) after = step.Form.HeadKeys is { } keep ? (null, keep) : (step.Form.Mode, null);
        if (after.Meant is { } m) Learned[keys] = m; else Learned.Remove(keys);
        if (after.Mixed is { } k) LearnedMixed[keys] = k; else LearnedMixed.Remove(keys);
        // Only what changed, as one lesson: the app keeps one entry per word.
        if (after != now)
        {
            if (after.Mixed is { } keptKeys) effects.LearnedMixed.Add((keys, keptKeys));
            else if (after.Meant is { } language) effects.Learned.Add((keys, language));
            else effects.Forgotten.Add(keys);
        }
        if (step.At == 0)
        {
            lastManual = null;
            if (countedMiss) effects.Correction = new Correction(CorrectionKind.Withdrawn, firstScreen);
            return effects;
        }
        // A whole word left as typed and switched by hand was a miss here, once a round.
        if (whole && !countedMiss)
        {
            countedMiss = true;
            effects.Correction = new Correction(CorrectionKind.Missed, screen);
        }
        lastManual = new ManualRecord(keys, before.Meant, before.Mixed, TypedCount, taught, firstScreen, countedMiss);
        return effects;
    }

    /// <summary>The last switch by hand, for taking it straight back.</summary>
    private ManualRecord? lastManual;

    /// <summary>Learned words that would not be learned now: 것은 kept English, aside turned to ㅁ냥ㄷ.</summary>
    public List<string> LearnedNotWorthKeeping()
    {
        var result = new List<string>();
        foreach (var (keys, meant) in Learned)
        {
            // A key on its own (ㅠ kept as b): part of a word switched on the way.
            if (keys.Length < 2) { result.Add(keys); continue; }
            // A word taught English with a particle after it, kept whole (첸가 or cpsrk from before
            // the switch offered cps가): the taught word and the particle decide it.
            if (JosaSplitter.Candidates(keys).Any(c => c.Head.Length >= 2 && Learned.TryGetValue(c.Head, out var headMeant)
                                                         && headMeant == InputMode.English))
            {
                result.Add(keys);
                continue;
            }
            // Words that make no listed word, or two keys common the other way (db as 유), are learned only on a
            // second fix now: kept, they were meant (dropping them undid db, sns, dns, do at every launch).
        }
        return result;
    }

    /// <summary>Whether a lesson holds only where it was taught (the app keeps it per kind of field): a word of
    /// two keys or fewer that is common the other way (db is meant in a terminal, its 유 is "you" in a chat).</summary>
    public bool LearnsOnlyHere(string keys, InputMode meant) =>
        keys.Length <= 2 && IsCommon(keys, meant == InputMode.English ? InputMode.Korean : InputMode.English);

    /// <summary>Whether a fix by hand turned the word into something worth learning: Korean with no
    /// lone jamo, or English that is a listed word or came from broken Korean.</summary>
    private bool MakesAWord(string keys, InputMode meant, string insert)
    {
        if (Decider is not { } decider || KeyStroke.Keys(keys) is not { } strokes) return true;
        var korean = TwoSetKorean.Compose(strokes);
        return meant == InputMode.Korean
            ? !insert.Any(Text.IsLoneJamo)
            : decider.EnglishWords.Count(keys) >= decider.Limits.KnownEnglish || korean.Any(Text.IsLoneJamo);
    }

    /// <summary>Undos per word, for common words learned on the second. The app keeps them across launches:
    /// counted only since launch, a word fixed once a day was never learned (db).</summary>
    public Dictionary<string, int> UndoneOnce => undoneOnce;
    private readonly Dictionary<string, int> undoneOnce = new(StringComparer.Ordinal);
    /// <summary>Switches by hand per word, for words common the other way (db is 유); kept as above.</summary>
    public Dictionary<string, int> SwitchedOnce => switchedOnce;
    private readonly Dictionary<string, int> switchedOnce = new(StringComparer.Ordinal);

    private sealed record SwitchRecord(ReplacementPlan Plan, InputMode Screen, string Word, string Trailing, bool InLine,
                                       List<int> Breaks, bool Whole, int TypedCount, SwitchStep? Round);

    /// <summary>The last switch by hand, for the switch again to take back.</summary>
    private SwitchRecord? lastSwitch;
    /// <summary>The word typed from its start: not keys that went on from a switch of input mode.</summary>
    private bool wordIsWhole = true;
    /// <summary>The word being typed started straight after letters on screen.</summary>
    private bool startedOnLetters;
    /// <summary>The word being typed as the person's switch left it.</summary>
    private string? setByPerson;
    /// <summary>The keys of the last word, typed on to letters on screen: the switch after it takes them, not the
    /// earlier word they are glued to (ego of 사용했다는ㄷ해).</summary>
    private string? lastContinued;
    /// <summary>The last word ended was left as typed for sure (a common word of its screen, its other reading
    /// no word), at this key count: the switch straight after it, with nothing typed, is for the next word's
    /// language, not for it (이것을 then ⌘ for px).</summary>
    private int? endedSure;
    /// <summary>The word being typed was taken back by ⌫ to nothing, and only ⌫ came after: a switch now is for
    /// the word about to be typed again, not for one before it on screen (예로들어 then id typed and erased: ⌘ is
    /// the language of the id, not 예로들어 → dPfhemfdj).</summary>
    private bool erasedWord;

    /// <summary>Reasons that say a word left as typed is a word of its screen's language, not merely left for
    /// want of a better reading.</summary>
    internal static readonly HashSet<Decider.Reason> SureReasons =
    [
        Decider.Reason.Learned, Decider.Reason.CommonWord, Decider.Reason.KnownWord, Decider.Reason.Command,
        Decider.Reason.Installed, Decider.Reason.EnglishCapital, Decider.Reason.Chat, Decider.Reason.ShortKorean,
        Decider.Reason.Conversational, Decider.Reason.KoreanTypo,
    ];

    /// <summary>Whether the start of <paramref name="meant"/> that the space would put back as typed in
    /// <paramref name="screen"/> (all of it before the part the verdict changed) is a sure word there. True when
    /// nothing is put back as typed, or the keys of that start cannot be told.</summary>
    internal static bool KeptHeadIsSure(string word, string before, string meant, InputMode screen, Decider decider,
                                        bool? previousWasKorean, bool inTerminal)
    {
        var kept = before[..CommonPrefix(before, meant)];
        var letters = new string(kept.TakeWhile(char.IsLetter).ToArray());
        if (letters.Length < 2) return true;
        var length = Enumerable.Range(1, word.Length).Reverse().FirstOrDefault(n => Reading(word[..n], screen) == letters);
        if (length == 0) return true;
        var head = decider.Judge(word[..length], "", screen, previousWasKorean, inTerminal);
        return head.Plan is null && SureReasons.Contains(head.Reason);
    }

    /// <summary>A word left as typed for sure: common in its screen's language, or taught so, and its other
    /// reading no common word of the other (이것을, 폰트는: not dlrjtdmf; so is 내 as well, which the switch may
    /// be for).</summary>
    internal static bool SureAsTyped(string word, string trailing, InputMode screen, Decider.Reason reason, Decider decider)
    {
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys)
            return false;
        var form = piece.ToLowerInvariant();
        if (!(reason == Engine.Decider.Reason.CommonWord
              || (reason == Engine.Decider.Reason.Learned && decider.Learned.TryGetValue(form, out var meant) && meant == screen)))
            return false;
        return screen == InputMode.Korean
            ? decider.EnglishWords.Count(form) < decider.Limits.CommonEnglish
            : decider.KoreanCount(TwoSetKorean.Compose(keys)) < decider.Limits.CommonKorean;
    }
    /// <summary>The input mode was switched in the middle of a word: the next keys go on with it.</summary>
    private bool goesOnFromSwitch;
    /// <summary>The last word, left as typed on an English screen for being short or unclear, and
    /// the key count when it ended: the next word may show it was Korean.</summary>
    private (string Word, string Trailing, int TypedCount)? leftAlone;

    /// <summary>Whether <paramref name="plan"/> turned all of <paramref name="word"/> into the other language.</summary>
    internal static bool FlipsWhole(string word, ReplacementPlan plan, InputMode screen)
    {
        if (plan.Target == screen || ManualConversion.ConvertiblePiece(word, "") is not var (piece, moved)
            || moved.Length != 0 || KeyStroke.Keys(piece) is not { } keys)
            return false;
        return plan.Insert == (plan.Target == InputMode.English ? piece : TwoSetKorean.Compose(keys));
    }

    /// <summary>Whether what the app had made of <paramref name="keys"/> is a common word in that language.</summary>
    private bool IsCommon(string keys, InputMode mode)
    {
        if (Decider is not { } decider) return false;
        if (mode == InputMode.Korean && KeyStroke.Keys(keys) is { } strokes)
            return decider.KoreanWords.Count(TwoSetKorean.Compose(strokes)) >= decider.Limits.CommonKorean * 10;
        return decider.EnglishWords.Count(keys) >= decider.Limits.CommonEnglish;
    }

    private (string Keys, InputMode Meant) Learn(string keys, InputMode meant)
    {
        Learned[keys] = meant;
        return (keys, meant);
    }

    private Conversion MakeConversion(Kind kind, List<Choice> choices, bool knownScreen, string composeKeys = "")
    {
        nextID += 1;
        return new Conversion(nextID, kind, choices, knownScreen) { ComposeKeys = composeKeys };
    }

    /// <summary>Prefixes in a row sure to be the other language.</summary>
    private int surelyRun;
    /// <summary>Switch a word from its first keys when the odds say so.</summary>
    public bool EarlySwitch { get; set; } = true;
    /// <summary>How much likelier English is where the person types now, as log odds.</summary>
    public double EnglishBias { get; set; }
    /// <summary>The word was switched by the odds alone, which the whole word may overrule.</summary>
    private bool switchedEarly;
    /// <summary>The person switched a word back after the session switched it while typed.</summary>
    private bool keptByPerson;
    /// <summary>The word being typed was switched while typed, by the session.</summary>
    private bool switchedThisWord;
    /// <summary>The mode it was started in.</summary>
    private InputMode? switchedFrom;

    /// <summary>The word being typed, switched now if it is sure to be the other language. Once
    /// per word; a word typed over a switch or fixed with Backspace is left to the person.</summary>
    private Conversion? SwitchedWhileTyping(InputMode? screenOrNull, bool inTerminal)
    {
        // Letters only: a link or a path (www.naver.com) is judged whole at its end.
        if (!SwitchWhileTyping || !Automatic || switchedThisWord || !wordIsWhole || editing is not null || Checked is not null
            || Buffer.Breaks.Count != 0 || !Buffer.Current.All(Text.IsAsciiLetter) || screenOrNull is not { } screen
            || Current() is not { } decider)
        {
            surelyRun = 0;
            return null;
        }
        var word = Buffer.Current;
        // A key missed in a Korean word after a Korean word (해ㅜ typed gon for 해주…): left for the space, which
        // judges the whole word.
        if (screen == InputMode.Korean && PreviousWasKorean == true && decider.MissedKeyOfKorean(word))
        {
            surelyRun = 0;
            return null;
        }
        var sure = decider.SurelyOtherLanguage(word, screen, PreviousWasKorean, inTerminal);
        surelyRun = sure ? surelyRun + 1 : 0;
        // From the first keys, by the odds of the two languages; the space then has the last
        // word and takes it back if the whole word says so.
        var early = EarlySwitch && decider.EarlyOtherLanguage(word, screen, screen == InputMode.Korean ? EnglishBias : -EnglishBias);
        var byRule = surelyRun >= decider.Limits.SwitchRun;
        if (!(early || byRule) || ManualPlan(word, "", screen, []) is not { } plan || !FlipsWhole(word, plan, screen)) return null;
        surelyRun = 0;
        switchedEarly = !byRule;
        switchedThisWord = true;
        switchedFrom = screen;
        var composeKeys = "";
        if (plan.Target == InputMode.Korean)
        {
            // The last syllable is pressed as keys once the mode is Korean; the rest is text.
            var tail = WordBuffer.LastSyllableLengthOf(word);
            composeKeys = Text.Suffix(word, tail);
            var head = KeyStroke.Keys(Text.DropLast(word, tail)) is { } strokes ? TwoSetKorean.Compose(strokes) : "";
            plan = plan with { Insert = head, Target = InputMode.Korean };
        }
        // The word just before, left as English for being short (dj, rhe), goes with it when it
        // is a Korean word too, as at the space: dj dkssu is 어 안녀.
        if (plan.Target == InputMode.Korean && leftAlone is { } left && left.Trailing == " "
            && left.TypedCount + word.Length == TypedCount && decider.KoreanInContext(left.Word))
        {
            leftAlone = null;
            var leftKorean = Reading(left.Word, InputMode.Korean);
            Line.ReplaceBeforeCaret(left.Word.Length + 1, leftKorean + " ");
            plan = new ReplacementPlan(left.Word.Length + 1 + plan.DeleteCount, left.Word + " " + plan.ExpectedOnScreen,
                                       leftKorean + " " + plan.Insert, InputMode.Korean);
            PreviousWasKorean = true;
        }
        Buffer.Restart(word, composeKeys.Length);
        return MakeConversion(Kind.WhileTyping, [new Choice(screen, plan)], true, composeKeys);
    }

    // MARK: Labels

    /// <summary>What the word being typed becomes at the next space, if anything; called after
    /// each key. Null means no label.</summary>
    public Label? Preview(InputMode? screenOrNull, bool inTerminal)
    {
        var current = Buffer.Current;
        var grew = current.Length == previewWord.Length + 1 && current.StartsWith(previewWord, StringComparison.Ordinal);
        previewWord = current;
        if (!grew) { previewRun = 0; mistypedRun = 0; }
        if (PreviewAlways)
        {
            if (!PreviewEnabled || Checked is not null || screenOrNull is not { } always) return null;
            return LiveReading(current, always, inTerminal);
        }
        // From the first key: keys that cannot be this language (ㅔ for p, dk for 아).
        if (PreviewEnabled && editing is null && Checked is null && screenOrNull is { } first && Decider is { } plain
            && plain.CannotBeThisLanguage(current, first))
            return LiveReading(current, first, inTerminal);
        if (!PreviewEnabled || !Automatic || editing is not null || Checked is not null || current.Length < 3
            || Current() is not { } decider || screenOrNull is not { } screen
            || ManualConversion.ConvertiblePiece(current, " ") is not var (piece, trailing) || KeyStroke.Keys(piece) is null)
        {
            previewRun = 0;
            mistypedRun = 0;
            return null;
        }
        var verdict = decider.Judge(current, " ", screen, PreviousWasKorean, inTerminal);
        var onScreen = screen == InputMode.English ? piece : KoreanPiece(current, piece, Buffer.Breaks);
        // A terminal draws the syllable being composed apart from its text: two columns.
        var prefix = Reading(Text.DropLast(current, piece.Length), screen);
        Anchor anchor = inTerminal
            ? new Anchor.Terminal(Line.BeforeCaret + prefix + (screen == InputMode.English ? onScreen : Text.DropLast(onScreen, 1)),
                                  Line.AfterCaret, screen == InputMode.English ? 0 : 2)
            : new Anchor.Caret();
        // Fixed with Backspace into what composing alone would not show: the space leaves it.
        var edited = screen == InputMode.Korean && Buffer.KoreanReading != Reading(current, InputMode.Korean);
        previewRun = verdict.Plan is null || edited ? 0 : previewRun + 1;
        mistypedRun = decider.LooksMistyped(current, screen) ? mistypedRun + 1 : 0;
        if (verdict.Plan is { } plan && (previewRun >= 3 || (verdict.Reason == Engine.Decider.Reason.KnownWord && current.Length >= 5)))
        {
            // What the space will make of it: the part the plan keeps, then what it types.
            var result = Text.DropLast(onScreen, plan.DeleteCount - trailing.Length) + Text.DropLast(plan.Insert, trailing.Length);
            return new Label(result, plan.Target, "", anchor);
        }
        // Not sure enough to convert, but it reads like the other language: show what the keys
        // say there; the switch takes it.
        if (mistypedRun >= 2 && ManualConversion.Plan(current, "", screen) is { } other)
            return new Label(Text.DropLast(onScreen, other.DeleteCount) + other.Insert, other.Target, "⌘", anchor);
        return null;
    }

    /// <summary>The word being typed read the other way, from its first key.</summary>
    private Label? LiveReading(string current, InputMode screen, bool inTerminal)
    {
        if (current.Length == 0 || ManualConversion.ConvertiblePiece(current, "") is not var (piece, _) || KeyStroke.Keys(piece) is null
            || ManualConversion.Plan(current, "", screen) is not { } plan)
            return null;
        var onScreen = screen == InputMode.English ? piece : KoreanPiece(current, piece, Buffer.Breaks);
        var other = Text.DropLast(onScreen, plan.DeleteCount) + plan.Insert;
        var prefix = Reading(Text.DropLast(current, piece.Length), screen);
        Anchor anchor = inTerminal
            ? new Anchor.Terminal(Line.BeforeCaret + prefix + (screen == InputMode.English ? onScreen : Text.DropLast(onScreen, 1)),
                                  Line.AfterCaret, screen == InputMode.English ? 0 : 2)
            : new Anchor.Caret();
        return new Label(other, plan.Target, "⌘", anchor);
    }

    /// <summary>The caret has rested after moving: the word just before it, read in the other language.</summary>
    /// <param name="screenText">What the app reports around the caret; null in a terminal, where the
    /// line followed from the keys is used.</param>
    public Label? Check((string Before, string After)? screenText, bool inTerminal)
    {
        if (!CheckEnabled) return null;
        var before = screenText?.Before ?? (inTerminal ? Line.BeforeCaret : "");
        var after = screenText?.After ?? (inTerminal ? Line.AfterCaret : "");
        // What the switch would make of it: a particle stays Korean (Docsfh → Docs로).
        if (WordEnding(before, after) is not { } word || ManualConversion.Plan(word.Keys, "", word.Screen) is not { } plan) return null;
        var shown = Reading(word.Keys, word.Screen);
        var other = Text.DropLast(shown, plan.DeleteCount) + plan.Insert;
        Checked = word;
        return new Label(other, plan.Target, "⌘", inTerminal ? new Anchor.Terminal(before, after, 0) : new Anchor.Caret());
    }

    // MARK: Reading

    /// <summary>What <paramref name="keys"/> show on screen in <paramref name="mode"/>: in Korean mode
    /// each run of letters composes, anything else shows as it is.</summary>
    public static string Reading(string keys, InputMode mode)
    {
        if (mode != InputMode.Korean) return keys;
        var result = new StringBuilder();
        var run = new StringBuilder();
        void Flush()
        {
            if (run.Length > 0 && KeyStroke.Keys(run.ToString()) is { } strokes) result.Append(TwoSetKorean.Compose(strokes));
            run.Clear();
        }
        foreach (var character in keys)
        {
            if (Text.IsAsciiLetter(character)) run.Append(character);
            else { Flush(); result.Append(character); }
        }
        Flush();
        return result.ToString();
    }

    /// <summary>The word typed with <paramref name="keys"/> in <paramref name="mode"/>, read in the other language.</summary>
    public static string? OtherReading(string keys, InputMode mode) =>
        mode == InputMode.Korean ? keys : KeyStroke.Keys(keys) is { } strokes ? TwoSetKorean.Compose(strokes) : null;

    /// <summary>The word that <paramref name="before"/> ends with, possibly followed by one space:
    /// Hangul as the keys that typed it, or English letters as they are. Null inside a word or
    /// after anything else.</summary>
    public static (string Keys, InputMode Screen, string Trailing)? WordEnding(string before, string after)
    {
        static bool IsHangul(char c) => c is >= '가' and <= '힣' or >= 'ㄱ' and <= 'ㅣ';
        var text = before;
        var trailing = "";
        if (text.EndsWith(' ')) { trailing = " "; text = text[..^1]; }
        if (text.Length == 0) return null;
        var last = text[^1];
        // The caret in the middle of a word: what to convert is unclear.
        if (trailing.Length == 0 && after.Length > 0 && (IsHangul(after[0]) || Text.IsAsciiLetter(after[0]))) return null;
        if (IsHangul(last))
        {
            var start = text.Length;
            while (start > 0 && IsHangul(text[start - 1])) start--;
            // Straight after English, a particle at its start goes with the English: in cps가첸 the
            // word is 첸.
            var run = text[start..];
            if (start > 0 && Text.IsAsciiLetter(text[start - 1])
                && JosaSplitter.Particles.Where(p => run.StartsWith(p, StringComparison.Ordinal) && run.Length > p.Length)
                    .OrderByDescending(p => p.Length).FirstOrDefault() is { } particle)
                start += particle.Length;
            if (TwoSetKorean.Decompose(text[start..]) is not { } strokes) return null;
            return (KeyStroke.TypedText(strokes), InputMode.Korean, trailing);
        }
        if (Text.IsAsciiLetter(last))
        {
            var start = text.Length;
            while (start > 0 && Text.IsAsciiLetter(text[start - 1])) start--;
            return (text[start..], InputMode.English, trailing);
        }
        return null;
    }
}
