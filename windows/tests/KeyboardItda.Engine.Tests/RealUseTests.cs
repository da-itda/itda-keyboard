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
}
