namespace KeyboardItda.Engine.Tests;

/// <summary>
/// Prints the session's keys, words and conversions for one sentence (the habit "mode right"),
/// to compare with what the Windows app did with it. Does nothing unless TRACE_SENTENCE is set:
/// <c>TRACE_SENTENCE='rm -rf node_modules' dotnet test --filter TraceOneSentence --logger "console;verbosity=detailed"</c>.
/// </summary>
public class TraceTests(Xunit.Abstractions.ITestOutputHelper output)
{
    [Fact]
    public void TraceOneSentence()
    {
        var sentence = Environment.GetEnvironmentVariable("TRACE_SENTENCE");
        if (sentence is null) return;
        var decider = LanguagePack.Load(Path.Combine(AppContext.BaseDirectory, "LangPacks", "ko-en"));
        var outcome = Simulation.Run(sentence, Simulation.Policy.Correct, decider, false, output.WriteLine);
        output.WriteLine($"{outcome.Typed} / {outcome.Conversions}");
    }
}
