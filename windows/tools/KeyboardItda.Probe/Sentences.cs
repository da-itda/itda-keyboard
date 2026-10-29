using System.Diagnostics;
using System.IO;
using KeyboardItda.Engine;
using KeyboardItda.Platform;

namespace KeyboardItda.Probe;

/// <summary>
/// Real sentences typed into a real field as a person would (keys 35ms apart, the 한/영 key
/// pressed where the habit presses it), with keyboard-itda running: what the field ends up
/// showing must be what the Mac engine says the app makes of them (the <c>typed</c> column
/// of Parity/sessions.tsv, written by <c>langpack parity</c>).
/// </summary>
internal static class Sentences
{
    private static readonly string[] Habits = ["모드 맞게", "모두 영어", "모두 한글", "단어 첫머리만", "영어로만 바꿈"];

    /// <summary>Only sentences containing this; each case this many times; the commit wait.</summary>
    public static string? Only { get; set; }
    public static int Repeat { get; set; } = 1;
    public static int? CommitWait { get; set; }

    private sealed record Case(string Sentence, int Policy, bool Terminal, string Typed);

    public static void Run(Program.Field field, string root, int count)
    {
        var pack = Path.Combine(root, "LangPacks", "ko-en");
        var rows = File.ReadAllLines(Path.Combine(root, "windows", "tests", "KeyboardItda.Engine.Tests", "Parity", "sessions.tsv"))
            .Skip(1).Where(l => l.Length > 0).Select(l => l.Split('\t'))
            .Select(f => new Case(f[0], int.Parse(f[1], System.Globalization.CultureInfo.InvariantCulture), f[2] == "1", f[3]))
            .ToList();
        var terminal = !field.SeesComposition;
        // An even spread over the sentence kinds (short, daily, work, code, commands, links...).
        var sentences = rows.Select(r => r.Sentence).Distinct().ToList();
        var step = Math.Max(1, sentences.Count / count);
        var chosen = sentences.Where((_, index) => index % step == 0).Take(count).ToHashSet();
        var cases = rows.Where(r => r.Terminal == terminal && (Only is null ? chosen.Contains(r.Sentence) : r.Sentence.Contains(Only, StringComparison.Ordinal)))
            .SelectMany(r => Enumerable.Repeat(r, Repeat)).ToList();

        field.Open();
        Program.Settle();
        Program.Check("앞 창", Foreground.Bring(field.Window), Program.Describe(KoreanIme.Front()));
        Program.ownWindow = field.Window;
        InputPoster.Before = Program.Guard;

        using var typist = new Typist(LanguagePack.Load(pack));
        if (CommitWait is { } wait) typist.CommitWaitMs = wait;
        typist.Verbose = Only is not null;
        var log = new List<string>();
        typist.Logged += line => { lock (log) log.Add(line); };

        var right = new int[Habits.Length];
        var total = new int[Habits.Length];
        var shown = 0;
        var watch = Stopwatch.StartNew();
        foreach (var item in cases)
        {
            field.Clear();
            var front = KoreanIme.Front();
            KoreanIme.Switch(front, hangul: item.Policy != 1);
            typist.Reset();
            lock (log) log.Clear();
            Type(item.Sentence, item.Policy, typist);
            Thread.Sleep(350);
            typist.Settle();
            Thread.Sleep(100);
            var got = field.Text().Trim();
            var expected = field.Expected(item.Typed).Trim();
            total[item.Policy]++;
            if (got == expected) { right[item.Policy]++; continue; }
            if (shown++ >= 15) continue;
            Console.WriteLine($"다름  [{Habits[item.Policy]}] {item.Sentence}");
            Console.WriteLine($"        Mac 엔진 {Program.Show(expected)}");
            Console.WriteLine($"        이 PC    {Program.Show(got)}");
            lock (log) foreach (var line in log.Where(l => Only is not null || l.StartsWith("변환", StringComparison.Ordinal) || l.StartsWith("스위치", StringComparison.Ordinal)).Take(Only is null ? 8 : 30))
                Console.WriteLine($"          {line}");
        }
        for (var policy = 0; policy < Habits.Length; policy++)
            if (total[policy] > 0) Program.Note(Habits[policy], $"{right[policy]}/{total[policy]} 같음");
        var all = right.Sum();
        Program.Check("문장 전체", all == total.Sum(), $"{all}/{total.Sum()} 같음, 변환 {typist.Conversions}번, {watch.Elapsed.TotalSeconds:F0}초");
    }

    /// <summary>The keys of <paramref name="sentence"/> and a closing space, with the 한/영 key
    /// pressed as the habit does (the Simulation's policies).</summary>
    private static void Type(string sentence, int policy, Typist typist)
    {
        var wordStart = true;
        foreach (var (character, meant) in KeysOf(sentence + " "))
        {
            if (meant is { } language)
            {
                // The mode as it is now: a conversion switches it, and the habit goes by what
                // the person sees (the Simulation's field.Mode).
                typist.Settle();
                var mode = KoreanIme.Read(KoreanIme.Front())?.Hangul == true ? InputMode.Korean : InputMode.English;
                var switchTo = policy switch
                {
                    0 => language,
                    3 when wordStart => language,
                    4 when language == InputMode.English => InputMode.English,
                    _ => mode,
                };
                if (switchTo != mode)
                {
                    InputPoster.Keys([InputPoster.Hangul], 35, InputPoster.PersonTag);
                }
                wordStart = false;
            }
            if (character == ' ') wordStart = true;
            InputPoster.TypeAsPerson(character.ToString(), 35);
        }
    }

    private static List<(char Key, InputMode? Meant)> KeysOf(string sentence)
    {
        var result = new List<(char, InputMode?)>();
        foreach (var character in sentence)
        {
            if (character >= 0x1100 && TwoSetKorean.Decompose(character.ToString()) is { } strokes)
                foreach (var stroke in strokes) result.Add((stroke.Typed, InputMode.Korean));
            else if (Text.IsAsciiLetter(character)) result.Add((character, InputMode.English));
            else result.Add((character, null));
        }
        return result;
    }
}
