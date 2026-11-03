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

    /// <summary>More of what Korean puts straight after an English word, beyond the particles: the
    /// copula, 하다 and 되다 forms, noun suffixes. Taken only after an English head for sure
    /// (<see cref="Decider"/>): their keys also end Korean words typed with a slip (ㅁ사합니다).</summary>
    public static readonly string[] BuiltInTails =
    [
        // The copula on a noun (API야, Docker일까요).
        "이야", "이면", "일까요", "이니까", "인지", "이거나", "이든", "이겠죠", "이잖아요",
        // 하다 and 되다 on an English verb or noun, as Korean writers use them: commit했어요,
        // deploy됐습니다, push해 주세요.
        "하다", "해", "해요", "했다", "했어", "했어요", "했습니다", "합니다", "해서", "하면", "하는", "한", "할",
        "해야", "해도", "해줘", "해주세요", "해봐", "했는데", "하니까", "할게요", "할까요", "했고", "하려면", "하려고",
        "하기", "했던", "하게", "하면서", "하지", "하지만", "했지만", "하세요", "해야지", "하자", "할지", "했나요",
        "되다", "돼", "돼요", "됐다", "됐어", "됐어요", "됐습니다", "됩니다", "되는", "된", "될", "되면", "돼서",
        "되고", "되어", "되었다", "되었습니다", "되지", "되게", "됐는데", "되나요", "됐나요",
        // Suffixes on a noun, alone and with a particle (user들이, admin님께, global화된).
        "들", "님", "적", "적인", "적으로", "화", "화된", "용", "별", "상", "씩",
        "들이", "들을", "들은", "들도", "들의", "들에게", "들한테", "님이", "님께", "님은", "님을", "님의",
        "용으로", "별로", "상으로",
    ];
    /// <summary>The other tails the engine splits: the built-in ones and the language pack's
    /// (<c>tails.tsv</c>, made from Korean morphology and real text by Tools/langdata/make_tails.py).</summary>
    public static string[] MoreTails { get; private set; } = BuiltInTails;
    /// <summary>Particles, then the other tails.</summary>
    public static string[] Tails { get; private set; } = Particles.Concat(BuiltInTails).Distinct().ToArray();

    public static readonly HashSet<string> ParticleSet = new(Particles, StringComparer.Ordinal);
    private static HashSet<string> TailSet = new(Tails, StringComparer.Ordinal);
    public static bool IsTail(string josa) => TailSet.Contains(josa);
    public static bool IsMoreTail(string josa) => TailSet.Contains(josa) && !ParticleSet.Contains(josa);
    private static int LongestTailKeys = Tails.Max(p => TwoSetKorean.Decompose(p)!.Count);

    /// <summary>Takes the language pack's tails (<c>tails.tsv</c>: tail, kind, source; # comments),
    /// once, when the pack is loaded.</summary>
    public static void UseTails(string text)
    {
        var forms = text.Split('\n', StringSplitOptions.RemoveEmptyEntries)
            .Where(l => !l.StartsWith('#') && !l.StartsWith("tail\t", StringComparison.Ordinal))
            .Select(l => l.Split('\t')[0].TrimEnd('\r'))
            .Where(f => f.Length > 0 && TwoSetKorean.Decompose(f) is not null);
        MoreTails = BuiltInTails.Concat(forms).Distinct().ToArray();
        Tails = Particles.Concat(MoreTails).Distinct().ToArray();
        TailSet = new HashSet<string>(Tails, StringComparer.Ordinal);
        LongestTailKeys = Tails.Max(p => TwoSetKorean.Decompose(p)!.Count);
    }

    /// <summary>Every way the end of <paramref name="typed"/> (the key buffer as US-typed text)
    /// reads as a particle (or, unless <paramref name="particlesOnly"/>, another tail), longest
    /// first. Empty when the word holds a digit, <c>@</c>, <c>/</c> or other symbols, or when
    /// nothing would be left in front of the particle.</summary>
    public static List<JosaSplit> Candidates(string typed, bool particlesOnly = false)
    {
        var found = new List<JosaSplit>();
        if (SplittablePiece(typed) is not { } lastPiece || KeyStroke.Keys(lastPiece) is not { } keys) return found;
        // Leave at least one key of the piece in front of the particle.
        for (var length = Math.Min(LongestTailKeys, keys.Count - 1); length >= 1; length--)
        {
            var reading = TwoSetKorean.Compose(keys.Skip(keys.Count - length));
            if (!(particlesOnly ? ParticleSet : TailSet).Contains(reading)) continue;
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
