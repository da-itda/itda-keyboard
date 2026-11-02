namespace KeyboardItda.Engine.Tests;

/// <summary>
/// English with a Korean particle straight after it (cps가) as one word, as the Swift engine's
/// TypingSessionTests check it: typed all in one mode (cpsrk, 첸가), the switch offers it, learns
/// it whole, and the next time it comes out so by itself.
/// </summary>
public class MixedWordTests
{
    private static readonly Decider Pack = LanguagePack.Load(Path.Combine(AppContext.BaseDirectory, "LangPacks", "ko-en"));

    private static TypingSession NewSession() => new(Pack) { SwitchWhileTyping = false };

    /// <summary>Types <paramref name="keys"/> in <paramref name="mode"/>, carrying out each conversion as the app would.</summary>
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

    private static (string Insert, TypingSession.Effects Effects) Press(TypingSession session, InputMode screen, ref double time)
    {
        time += 0.5;
        var conversion = session.SwitchPressed(time, true, () => null).Conversion!;
        var choice = conversion.Choices.First(c => c.Screen == screen);
        return (choice.Plan.Insert, session.Finished(conversion, choice));
    }

    [Fact]
    public void EnglishWithAParticleIsLearnedWhole()
    {
        var session = NewSession();
        session.Learned["cps"] = InputMode.English;
        var time = 0.0;
        // A word taught English takes any particle after it, typed in either mode.
        foreach (var mode in new[] { InputMode.Korean, InputMode.English })
        {
            Assert.Equal("cps가 ", Type("cpsrk ", session, mode, ref time).First().Choices[0].Plan.Insert);
            time += 1;
        }
        // Not taught: the switch goes round cps가, 첸가 and back as typed.
        session.Learned.Clear();
        session.Automatic = false;
        Assert.Empty(Type("cpsrk", session, InputMode.English, ref time));
        var inserts = new[] { Press(session, InputMode.English, ref time), Press(session, InputMode.Korean, ref time),
                              Press(session, InputMode.Korean, ref time) };
        Assert.Equal(new HashSet<string> { "cps가", "cpsrk", "첸가" }, inserts.Select(i => i.Insert).ToHashSet());
        Assert.Equal("cpsrk", inserts[^1].Insert);
        Assert.False(session.Learned.ContainsKey("cpsrk") || session.LearnedMixed.ContainsKey("cpsrk"));
        // Once more round to cps가, and left there.
        session.Automatic = true;
        time += 1;
        Assert.Empty(Type(" cpsrk", session, InputMode.English, ref time));
        var (insert, effects) = Press(session, InputMode.English, ref time);
        if (insert != "cps가") (insert, effects) = Press(session, InputMode.Korean, ref time);
        Assert.Equal("cps가", insert);
        Assert.Equal(["cpsrk"], effects.LearnedMixed.Select(l => l.Keys));
        Assert.Equal(3, session.LearnedMixed["cpsrk"]);
        // From now on 첸가 is cps가 by itself.
        time += 1;
        Assert.Equal("cps가 ", Type(" cpsrk ", session, InputMode.Korean, ref time).Last().Choices[0].Plan.Insert);
    }

    [Fact]
    public void ParticleTypedOnToAConvertedWordIsKorean()
    {
        var session = NewSession();
        session.Learned["cps"] = InputMode.English;
        var time = 0.0;
        Assert.Equal("cps ", Type("cps ", session, InputMode.Korean, ref time).First().Choices[0].Plan.Insert);
        time += 0.2;
        session.KeyPressed(TypingSession.Key.Backspace, InputMode.English, true, time);
        Assert.Equal("가 ", Type("rk ", session, InputMode.English, ref time).First().Choices[0].Plan.Insert);
        Assert.Equal("cps가 ", session.Line.Text);
    }

    [Fact]
    public void MixedWordsGluedTogether()
    {
        var session = NewSession();
        session.Learned["cps"] = InputMode.English;
        var time = 0.0;
        Assert.Equal("cps가 ", Type("cpsrk ", session, InputMode.Korean, ref time).First().Choices[0].Plan.Insert);
        time += 0.2;
        session.KeyPressed(TypingSession.Key.Backspace, InputMode.Korean, true, time);
        Assert.Equal("cps를 ", Type("cpsfmf ", session, InputMode.Korean, ref time).First().Choices[0].Plan.Insert);
        Assert.Equal("cps", TypingSession.WordEnding("- cps가첸", "")?.Keys);
        Assert.Equal("xhdgo", TypingSession.WordEnding("통해 API를통해", "")?.Keys);
        Assert.Equal("tkrhkfmf", TypingSession.WordEnding("사과를", "")?.Keys);
    }

    [Fact]
    public void EnglishIsNotChatJamo()
    {
        Assert.Equal("command를 ", Pack.Judge("commandfmf", " ", InputMode.Korean).Plan?.Insert);
        Assert.Null(Pack.Judge("gg", " ", InputMode.Korean).Plan);
        Assert.Null(Pack.Judge("mm", " ", InputMode.Korean).Plan);
    }

    [Theory]
    [InlineData("commitgoTdjdy", "commit했어요")]
    [InlineData("deployehoTtmqslek", "deploy됐습니다")]
    [InlineData("pushgowntpdy", "push해주세요")]
    [InlineData("useremfdl", "user들이")]
    [InlineData("adminsla", "admin님")]
    [InlineData("apidPdy", "api예요")]
    [InlineData("videofh", "video로")]
    public void EveryKindOfKoreanTailAfterEnglish(string keys, string meant)
    {
        foreach (var screen in new[] { InputMode.English, InputMode.Korean })
        {
            var plan = Pack.Judge(keys, " ", screen, true).Plan!;
            var shown = (screen == InputMode.Korean ? TypingSession.Reading(keys, InputMode.Korean) : keys) + " ";
            Assert.Equal(meant + " ", shown[..^plan.DeleteCount] + plan.Insert);
        }
    }

    [Fact]
    public void SlipsAndKoreanWordsAreNoEnglishWithATail()
    {
        Assert.Null(Pack.Judge("atkgkqslek", " ", InputMode.Korean, true).Plan);
        Assert.Equal("침해 ", Pack.Judge("clago", " ", InputMode.English, true).Plan?.Insert);
    }

    [Fact]
    public void KoreanWithAParticleIsNotSplitBySwitch()
    {
        var session = NewSession();
        session.Automatic = false;
        var time = 0.0;
        Assert.Empty(Type("tkrhkfmf", session, InputMode.English, ref time));
        var inserts = new[] { Press(session, InputMode.English, ref time).Insert, Press(session, InputMode.Korean, ref time).Insert };
        Assert.Equal(["사과를", "tkrhkfmf"], inserts);
    }
}
