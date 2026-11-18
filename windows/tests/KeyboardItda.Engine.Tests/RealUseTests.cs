namespace KeyboardItda.Engine.Tests;

/// <summary>
/// What real use showed wrong (2026-11-02 to 11-03), as the Swift engine's DeciderTests and
/// TypingSessionTests check it: Korean with a slip or Shift held is left as typed, the switch
/// after a right word is for the next word, keys typed on to a word are no word of their own,
/// and a word taught as English switches as soon as its keys are typed.
/// </summary>
public class RealUseTests
{
    private static readonly Decider Pack = LanguagePack.Load(Path.Combine(AppContext.BaseDirectory, "LangPacks", "ko-en"));

    private static List<TypingSession.Conversion> Type(string keys, TypingSession session, InputMode mode, ref double time)
    {
        var conversions = new List<TypingSession.Conversion>();
        foreach (var character in keys)
        {
            time += 0.1;
            var key = character == ' ' ? TypingSession.Key.BoundaryKey(' ') : TypingSession.Key.LetterKey(character);
            var effects = session.KeyPressed(key, mode, true, time);
            if (effects.Conversion is not { } conversion) continue;
            conversions.Add(conversion);
            session.DropWord();
            session.Finished(conversion, conversion.Choices.FirstOrDefault());
        }
        return conversions;
    }

    [Theory]
    [InlineData("dlRsms")] [InlineData("dpTsms")] [InlineData("Smrladmf")] [InlineData("emflfRPDy")]
    [InlineData("ehlqselk")] [InlineData("akseme")] [InlineData("rudd")] [InlineData("egoks")] [InlineData("t")]
    [InlineData("DlTek")] [InlineData("1audddlfkrh")]
    public void KoreanSlipsAreNotEnglish(string keys) =>
        Assert.Null(Pack.Judge(keys, " ", InputMode.Korean, previousWasKorean: true).Plan);

    [Theory]
    [InlineData("apifmf", "api를 ")] [InlineData("cpsrk", "cps가 ")] [InlineData("pptfmf", "ppt를 ")]
    [InlineData("PCdptj", "PC에서 ")] [InlineData("DNAdml", "DNA의 ")] [InlineData("pretendard", "pretendard ")]
    [InlineData("Wi-Fi", "Wi-Fi ")] [InlineData("4mdlek", "4m이다 ")]
    public void EnglishForSureStillIs(string keys, string meant)
    {
        var verdict = Pack.Judge(keys, " ", InputMode.Korean, previousWasKorean: true);
        var shown = TypingSession.Reading(keys, InputMode.Korean) + " ";
        var result = verdict.Plan is { } plan ? shown[..^plan.DeleteCount] + plan.Insert : shown;
        Assert.Equal(meant, result);
    }

    [Fact]
    public void TheSwitchAfterARightWordIsForTheNextWord()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Assert.Empty(Type("rmflrh dlrjtdmf ", session, InputMode.Korean, ref time));
        var press = session.SwitchPressed(time + 0.3, true, () => null);
        Assert.Null(press.Conversion);
        Assert.True(press.ToggleSource);
        Assert.Empty(Type("so ", session, InputMode.Korean, ref time));
        var fix = session.SwitchPressed(time + 0.3, true, () => null);
        Assert.Equal("so ", fix.Conversion!.Choices.First(c => c.Screen == InputMode.Korean).Plan.Insert);
        var empty = new TypingSession(Pack);
        var nothing = empty.SwitchPressed(1, true, () => null);
        Assert.True(nothing.Conversion is null && nothing.ToggleSource);
    }

    [Fact]
    public void KeysTypedOnToAWordAreLeft()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = true };
        var time = 0.0;
        Assert.Empty(Type("djfudnfrjt ", session, InputMode.Korean, ref time));
        for (var i = 0; i < 4; i++) { time += 0.1; session.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time); }
        Assert.Empty(Type("fuqekrh ", session, InputMode.Korean, ref time));
        Assert.EndsWith("어렵다고 ", session.Line.Text);
    }

    [Fact]
    public void ATaughtShortWordSwitchesWhileTyped()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = true };
        session.Learned["pc"] = InputMode.English;
        var time = 0.0;
        var conversions = Type("PC", session, InputMode.Korean, ref time);
        Assert.Equal(TypingSession.Kind.WhileTyping, conversions.First().Kind);
        Assert.Equal("PC", conversions.First().Choices[0].Plan.Insert);
    }

    // Real use 2026-11-09/10: the space after a switch, a key missed in Korean, a word switched by hand, keys
    // typed on to a word, and a word typed over a conversion (TypingSessionTests in Swift).

    [Fact]
    public void TheSpaceKeepsAWordSwitchedWhileTyped()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = true };
        var time = 0.0;
        var inserts = new List<string>();
        foreach (var character in "tkaqnrhf2fh ")
        {
            time += 0.1;
            var mode = inserts.Count == 0 && session.Buffer.Current.Length < 3 ? InputMode.English : InputMode.Korean;
            var key = character == ' ' ? TypingSession.Key.BoundaryKey(' ') : TypingSession.Key.LetterKey(character);
            var effects = session.KeyPressed(key, mode, false, time);
            if (effects.Conversion is not { } conversion) continue;
            if (conversion.Kind == TypingSession.Kind.Automatic) session.DropWord();
            session.Finished(conversion, conversion.Choices.FirstOrDefault());
            inserts.Add(conversion.Choices.FirstOrDefault()?.Plan.Insert ?? "");
        }
        Assert.DoesNotContain(inserts, i => i.Contains("tkaqnrhf"));
        Assert.EndsWith("삼부골2로 ", session.Line.Text);
        Assert.Equal("ssh에", ShownAfter("sshdp"));
    }

    private static string ShownAfter(string keys)
    {
        var verdict = Pack.Judge(keys, " ", InputMode.Korean, previousWasKorean: true);
        var shown = TypingSession.Reading(keys, InputMode.Korean) + " ";
        return (verdict.Plan is { } plan ? shown[..^plan.DeleteCount] + plan.Insert : shown).Trim();
    }

    [Fact]
    public void AMissedKeyInKoreanIsNoSwitch()
    {
        Assert.True(Pack.MissedKeyOfKorean("gon"));
        Assert.False(Pack.MissedKeyOfKorean("you"));
        var session = new TypingSession(Pack) { SwitchWhileTyping = true };
        var time = 0.0;
        Assert.DoesNotContain(Type("wprhdehlwl dksgehfhr gonwtpdy ", session, InputMode.Korean, ref time),
                              c => c.Kind == TypingSession.Kind.WhileTyping);
    }

    [Fact]
    public void AWordSwitchedByHandStaysAtTheSpace()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Type("sns", session, InputMode.Korean, ref time);
        var press = session.SwitchPressed(time + 0.3, true, () => null);
        var choice = press.Conversion!.Choices.First(c => c.Screen == InputMode.Korean);
        Assert.Equal("sns", choice.Plan.Insert);
        session.Finished(press.Conversion, choice);
        var end = session.KeyPressed(TypingSession.Key.BoundaryKey(' '), InputMode.English, true, time + 0.5);
        Assert.Null(end.Conversion);
        Assert.Equal(InputMode.English, session.Learned["sns"]);
    }

    [Fact]
    public void TheSwitchTakesOnlyKeysTypedOnToAWord()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Type("tkdydgoTeksms ", session, InputMode.Korean, ref time);
        session.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time += 0.1);
        Type("ego ", session, InputMode.Korean, ref time);
        session.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time += 0.1);
        var press = session.SwitchPressed(time + 0.5, true, () => null);
        var choice = press.Conversion!.Choices.First(c => c.Screen == InputMode.Korean);
        Assert.Equal(("ㄷ해", "ego"), (choice.Plan.ExpectedOnScreen, choice.Plan.Insert));
        Assert.Empty(session.Finished(press.Conversion, choice).Learned);
    }

    /// <summary>Real use (2026-11-11): an id with a digit typed in Korean mode; the switch changed only the
    /// letters after the digit. The digit stays and the letters on both sides flip.</summary>
    [Fact]
    public void TheSwitchFlipsLettersOnBothSidesOfADigit()
    {
        string KoreanChoice(string keys)
        {
            var session = new TypingSession(Pack) { SwitchWhileTyping = false };
            var time = 0.0;
            Type(keys, session, InputMode.Korean, ref time);
            var press = session.SwitchPressed(time + 0.3, true, () => null);
            var plan = press.Conversion!.Choices.First(c => c.Screen == InputMode.Korean).Plan;
            return plan.ExpectedOnScreen + "→" + plan.Insert;
        }
        Assert.Equal("ㅌㅋ3ㅗ디ㅣㅐ→xz3hello", KoreanChoice("xz3hello"));
        Assert.Equal("ㅡㅔ3→mp3", KoreanChoice("mp3"));
        // A Korean word before a mark stays.
        Assert.Equal("ㅗ디ㅣㅐ→hello", KoreanChoice("goTek.hello"));
    }

    /// <summary>Real use (2026-11-11): a word typed after 예로들어, erased with ⌫, and the switch changed
    /// 예로들어, finished long before. Erasing the word being typed makes the switch the language for typing it
    /// again; ⌫ over only the space after a word still fixes that word.</summary>
    [Fact]
    public void TheSwitchAfterErasingAWordChangesNoEarlierWord()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Type("dPfhemfdj ", session, InputMode.Korean, ref time);
        Type("dah", session, InputMode.Korean, ref time);
        for (var i = 0; i < 3; i++) session.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time += 0.1);
        var press = session.SwitchPressed(time + 0.5, true, () => null);
        Assert.Null(press.Conversion);
        Assert.True(press.ToggleSource);
        var other = new TypingSession(Pack) { SwitchWhileTyping = false };
        time = 0;
        Type("sns ", other, InputMode.Korean, ref time);
        other.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time += 0.1);
        Assert.Equal("sns", other.SwitchPressed(time + 0.5, true, () => null).Conversion?.Choices.First().Plan.Insert);
    }

    /// <summary>Real use (2026-11-18): db typed in Korean mode shows 유 and makes no word the lists know, so one
    /// switch teaches nothing; the second, even in a new session with the count carried over, does.</summary>
    [Fact]
    public void ASecondSwitchAfterARestartTeaches()
    {
        var first = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Type("db ", first, InputMode.Korean, ref time);
        var press = first.SwitchPressed(time + 0.3, true, () => null);
        var choice = press.Conversion!.Choices.First(c => c.Screen == InputMode.Korean);
        Assert.Equal("db ", choice.Plan.Insert);
        Assert.Empty(first.Finished(press.Conversion, choice).Learned);
        Assert.Equal(1, first.SwitchedOnce["db"]);
        var later = new TypingSession(Pack) { SwitchWhileTyping = false };
        foreach (var (keys, n) in first.SwitchedOnce) later.SwitchedOnce[keys] = n;
        time = 0;
        Type("db ", later, InputMode.Korean, ref time);
        var again = later.SwitchPressed(time + 0.3, true, () => null);
        var second = again.Conversion!.Choices.First(c => c.Screen == InputMode.Korean);
        Assert.Contains(later.Finished(again.Conversion, second).Learned, l => l.Keys == "db" && l.Meant == InputMode.English);
    }

    [Fact]
    public void AWordTypedOverASwitchIsJudged()
    {
        var session = new TypingSession(Pack) { SwitchWhileTyping = false };
        var time = 0.0;
        Assert.Equal("apple ", Type("apple ", session, InputMode.Korean, ref time).First().Choices.First().Plan.Insert);
        for (var i = 0; i < 6; i++) session.KeyPressed(TypingSession.Key.Backspace, InputMode.English, true, time += 0.1);
        Assert.Equal("해주세요 ", Type("gowntpdy ", session, InputMode.English, ref time).FirstOrDefault()?.Choices.First().Plan.Insert);
    }
}
