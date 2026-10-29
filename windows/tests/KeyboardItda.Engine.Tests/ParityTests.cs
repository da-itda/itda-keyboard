using System.Globalization;
using Xunit.Abstractions;

namespace KeyboardItda.Engine.Tests;

/// <summary>
/// The C# engine answers as the Swift one does: the vectors in Parity/ were written by the
/// Mac's engine (<c>langpack parity</c>) for the same language pack. Scores may differ in the
/// last bits (the order of floating additions over a dictionary is not the same in both),
/// so margins and odds are compared to 1e-6; everything else exactly.
/// </summary>
public class ParityTests(ITestOutputHelper output)
{
    private static readonly string Folder = AppContext.BaseDirectory;
    private static Decider NewDecider() => LanguagePack.Load(Path.Combine(Folder, "LangPacks", "ko-en"));

    private static IEnumerable<string[]> Rows(string name) =>
        File.ReadAllLines(Path.Combine(Folder, "Parity", name)).Skip(1).Where(l => l.Length > 0).Select(l => l.Split('\t'));

    private static InputMode Mode(string text) => text == "ko" ? InputMode.Korean : InputMode.English;
    private static bool? Previous(string text) => text == "-" ? null : text == "ko";
    private static double Number(string text) => double.Parse(text, CultureInfo.InvariantCulture);

    private void Report(string what, List<string> misses, int total)
    {
        output.WriteLine($"{what}: {total - misses.Count}/{total} 같음");
        foreach (var miss in misses.Take(25)) output.WriteLine("  " + miss);
        Assert.True(misses.Count == 0, $"{what}: {misses.Count}/{total} 다름\n" + string.Join("\n", misses.Take(25)));
    }

    [Fact]
    public void VerdictsMatchTheMac()
    {
        var decider = NewDecider();
        var misses = new List<string>();
        var total = 0;
        foreach (var f in Rows("verdicts.tsv"))
        {
            total++;
            var verdict = decider.Judge(f[0], f[1], Mode(f[2]), Previous(f[3]), f[4] == "1", f[5] == "1");
            var plan = verdict.Plan;
            var got = string.Join("|", Decider.Label(verdict.Reason), plan is null ? "0" : "1", plan?.DeleteCount.ToString() ?? "",
                                  plan?.ExpectedOnScreen ?? "", plan?.Insert ?? "", plan is null ? "" : plan.Target == InputMode.Korean ? "ko" : "en");
            var expected = string.Join("|", f[6], f[7], f[8], f[9], f[10], f[11]);
            var marginOff = Math.Abs(verdict.Margin - Number(f[12])) > 1e-6;
            if (got != expected || marginOff)
                misses.Add($"{f[0]}·{f[2]}·앞{f[3]}·터미널{f[4]}·괄호뒤{f[5]}: Mac {expected} {f[12]} / C# {got} {verdict.Margin:F9}");
        }
        Report("판정", misses, total);
    }

    [Fact]
    public void FirstKeysMatchTheMac()
    {
        var decider = NewDecider();
        var misses = new List<string>();
        var total = 0;
        foreach (var f in Rows("prefixes.tsv"))
        {
            total++;
            var screen = Mode(f[1]);
            var odds = decider.EarlyOdds(f[0], screen);
            var got = string.Join("|", decider.EarlyOtherLanguage(f[0], screen) ? 1 : 0,
                                  decider.SurelyOtherLanguage(f[0], screen, Previous(f[2]), false) ? 1 : 0,
                                  decider.CannotBeThisLanguage(f[0], screen) ? 1 : 0,
                                  decider.LooksMistyped(f[0], screen) ? 1 : 0);
            var expected = string.Join("|", f[4], f[5], f[6], f[7]);
            if (got != expected || Math.Abs(odds - Number(f[3])) > 1e-6)
                misses.Add($"{f[0]}·{f[1]}: Mac {expected} {f[3]} / C# {got} {odds:F9}");
        }
        Report("앞부분", misses, total);
    }

    [Fact]
    public void SessionsMatchTheMac()
    {
        var decider = NewDecider();
        var misses = new List<string>();
        var total = 0;
        foreach (var f in Rows("sessions.tsv"))
        {
            total++;
            var outcome = Simulation.Run(f[0], (Simulation.Policy)int.Parse(f[1], CultureInfo.InvariantCulture), decider, f[2] == "1");
            if (outcome.Typed != f[3] || outcome.Fixed != f[4] || outcome.Conversions.ToString(CultureInfo.InvariantCulture) != f[5])
                misses.Add($"[{f[1]}·터미널{f[2]}] {f[0]}\n      Mac {f[3]} / {f[4]} / {f[5]}\n      C#  {outcome.Typed} / {outcome.Fixed} / {outcome.Conversions}");
        }
        Report("문장", misses, total);
    }
}
