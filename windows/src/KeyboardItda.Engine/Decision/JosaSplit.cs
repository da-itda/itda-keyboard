namespace KeyboardItda.Engine;

/// <summary>
/// An English word with a Korean particle typed straight after it while the wrong input
/// mode was on: <c>keyboard-itda가</c> typed in English mode is <c>keyboard-itdark</c>, and
/// <c>API를</c> typed in Korean mode is <c>APIfmf</c> in the key buffer (<c>몌ㅑ를</c> on screen).
/// Neither whole-word reading is right; only the tail is Korean. Spec 5.2.1.
/// </summary>
/// <param name="Head">The buffer text kept as English, including any <c>keyboard-</c> part before the last separator.</param>
public readonly record struct JosaSplit(string Head, string Josa)
{
    /// <summary>What the word should read once fixed.</summary>
    public string Replacement => Head + Josa;
}

public static class JosaSplitter
{
    /// <summary>Particles worth splitting off. Chosen by how rarely their keys end an English
    /// word: 나 (sk), 요 (dy) and 야 (di) end too many English names and are left out.</summary>
    public static readonly string[] Particles =
    [
        "가", "이", "은", "는", "을", "를", "에", "에서", "에게", "의", "도",
        "로", "으로", "와", "과", "만", "랑", "이랑", "하고", "한테", "께서",
        "부터", "까지", "처럼", "보다", "에는", "에도", "로는", "으로는",
        "이다", "이고", "라고", "이라고", "입니다", "이에요", "예요",
        // Endings that follow a noun as often (condition이었어요, Docs에서는).
        "이었어요", "였어요", "이었다", "였다", "이었고", "인데", "이라서", "이지만", "이죠",
        "이네요", "인가요", "에서는", "에서도", "에게서", "한테서", "으로도", "로도", "까지는",
        "부터는", "마다", "밖에", "조차", "이나", "이라도", "라도", "와는", "과는", "에게는",
        "으로는", "께", "이랑은", "같은", "같이", "라는", "이라는", "란", "이란", "와의", "과의",
        "에서의", "로의", "으로의", "와도", "과도", "만큼", "이며", "이자", "로서", "으로서", "로써",
        "으로써", "에선", "에게도", "한테도", "대로",
    ];

    public static readonly HashSet<string> ParticleSet = new(Particles, StringComparer.Ordinal);
    private static readonly int LongestParticleKeys = Particles.Max(p => TwoSetKorean.Decompose(p)!.Count);

    /// <summary>Every way the end of <paramref name="typed"/> (the key buffer as US-typed text)
    /// reads as a particle, longest particle first. Empty when the word holds a digit,
    /// <c>@</c>, <c>/</c> or other symbols, or when nothing would be left in front of the particle.</summary>
    public static List<JosaSplit> Candidates(string typed)
    {
        var found = new List<JosaSplit>();
        if (SplittablePiece(typed) is not { } lastPiece || KeyStroke.Keys(lastPiece) is not { } keys) return found;
        // Leave at least one key of the piece in front of the particle.
        for (var length = Math.Min(LongestParticleKeys, keys.Count - 1); length >= 1; length--)
        {
            var reading = TwoSetKorean.Compose(keys.Skip(keys.Count - length));
            if (!ParticleSet.Contains(reading)) continue;
            found.Add(new JosaSplit(Text.DropLast(typed, length), reading));
        }
        return found;
    }

    private static bool IsBreak(char c) => c is '-' or '_' or '.' || Text.IsAsciiDigit(c) || c is '#' or '+';

    /// <summary>The letters after the last separator, or null when the word cannot be split.</summary>
    private static string? SplittablePiece(string typed)
    {
        if (!typed.All(c => Text.IsAsciiLetter(c) || IsBreak(c))) return null;
        var piece = Text.SplitKeepingEmpty(typed, IsBreak)[^1];
        return piece.Length == 0 ? null : piece;
    }
}
