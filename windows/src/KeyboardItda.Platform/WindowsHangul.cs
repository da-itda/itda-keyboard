using KeyboardItda.Engine;

namespace KeyboardItda.Platform;

/// <summary>
/// Where the Microsoft Korean IME shows keys differently from the Mac's 2-set, which the
/// engine follows: two consonants typed with no vowel become one letter (ㄴ+ㅈ → ㄵ, measured
/// on the PC for all eleven: ㄳ ㄵ ㄶ ㄺ ㄻ ㄼ ㄽ ㄾ ㄿ ㅀ ㅄ; ㄹ+ㅂ+ㅅ → ㄼㅅ). Everything else
/// (syllables, final clusters, vowel pairs, ㄱㄱ, ㄴㄱ) reads the same.
/// </summary>
public static class WindowsHangul
{
    private static readonly Dictionary<(char, char), char> Joined = new()
    {
        [('ㄱ', 'ㅅ')] = 'ㄳ', [('ㄴ', 'ㅈ')] = 'ㄵ', [('ㄴ', 'ㅎ')] = 'ㄶ', [('ㄹ', 'ㄱ')] = 'ㄺ', [('ㄹ', 'ㅁ')] = 'ㄻ',
        [('ㄹ', 'ㅂ')] = 'ㄼ', [('ㄹ', 'ㅅ')] = 'ㄽ', [('ㄹ', 'ㅌ')] = 'ㄾ', [('ㄹ', 'ㅍ')] = 'ㄿ', [('ㄹ', 'ㅎ')] = 'ㅀ',
        [('ㅂ', 'ㅅ')] = 'ㅄ',
    };

    private static readonly Dictionary<char, string> Split = Joined.ToDictionary(p => p.Value, p => $"{p.Key.Item1}{p.Key.Item2}");

    /// <summary>The engine's Korean reading as this IME shows it: lone consonant pairs joined,
    /// from the left (ㄹㅂㅅ → ㄼㅅ).</summary>
    public static string Shown(string reading)
    {
        if (reading.Length < 2) return reading;
        var result = new System.Text.StringBuilder(reading.Length);
        for (var index = 0; index < reading.Length; index++)
        {
            if (index + 1 < reading.Length && Joined.TryGetValue((reading[index], reading[index + 1]), out var joined))
            {
                result.Append(joined);
                index++;
            }
            else
            {
                result.Append(reading[index]);
            }
        }
        return result.ToString();
    }

    /// <summary>Screen text as the engine reads it: a joined lone pair back into its two letters.</summary>
    public static string Spread(string screen)
    {
        if (!screen.Any(Split.ContainsKey)) return screen;
        return string.Concat(screen.Select(c => Split.TryGetValue(c, out var pair) ? pair : c.ToString()));
    }

    /// <summary>A plan for a word typed in Korean mode, as this IME has it on screen: what is
    /// expected there, and one Backspace fewer for each joined pair.</summary>
    public static ReplacementPlan OnScreen(ReplacementPlan plan)
    {
        var shown = Shown(plan.ExpectedOnScreen);
        var fewer = plan.ExpectedOnScreen.Length - shown.Length;
        return fewer == 0 ? plan : plan with { ExpectedOnScreen = shown, DeleteCount = plan.DeleteCount - fewer };
    }
}
