using System.Text;

namespace KeyboardItda.Engine;

/// <summary>How two-set Korean reads keys and the shape a slip in Korean leaves (ㅁ사합니다). The script role of
/// docs/language-framework.md §2.</summary>
public sealed partial class Decider
{
    /// <summary>Keys that type a consonant in two-set Korean.</summary>
    internal static bool IsConsonantKey(char key) => !"yuiophjklbnm".Contains(char.ToLowerInvariant(key));

    /// <summary>Shift held a moment long while typing Korean: every capital on a key Shift does nothing to in
    /// two-set Korean starts a syllable (a consonant key with a vowel key after it), so the screen shows what it
    /// would without Shift (느김을 typed Smrladmf, 드릴꼐요 emflfRPDy). An abbreviation has a consonant or
    /// nothing after it (DNA의 is DNAdml, PC로 PCfh).</summary>
    internal static bool OnlyStrayShift(string word)
    {
        var any = false;
        for (var index = 0; index < word.Length; index++)
        {
            if (!IsEnglishCapital(word[index])) continue;
            if (!IsConsonantKey(word[index]) || index + 1 >= word.Length || !char.IsLower(word[index + 1])
                || IsConsonantKey(word[index + 1]))
                return false;
            any = true;
        }
        return any;
    }

    /// <summary>Keys on a Korean screen that start no Korean word, but would start a common one with a key the
    /// person missed put back: gon (해ㅜ) for gown… (해주세요). A slip, not English; the word's end judges it
    /// whole. Never a missed first key: 해 for ㅐ would make every English word that reads as a lone vowel (you,
    /// pro) a Korean slip.</summary>
    public bool MissedKeyOfKorean(string word)
    {
        var keys = KoreanListKeys(word);
        if (keys.Length < 2 || !keys.All(c => c < 128 && char.IsLetter(c)) || KoreanStarts.AnyWordStartingWith(keys))
            return false;
        for (var index = 1; index < keys.Length; index++)
            foreach (var key in "qwertyuiopasdfghjklzxcvbnmQWERTOP")
                if (CommonKoreanStarts.AnyWordStartingWith(keys.Insert(index, key.ToString()))) return true;
        return false;
    }

    /// <summary>US keyboard keys next to each key, for a slip onto a neighbour.</summary>
    internal static readonly Dictionary<char, string> NeighbourKeys = new()
    {
        ['q'] = "wa", ['w'] = "qes", ['e'] = "wrds", ['r'] = "etfd", ['t'] = "rygf", ['y'] = "tuhg", ['u'] = "yijh",
        ['i'] = "uokj", ['o'] = "iplk", ['p'] = "ol", ['a'] = "qswz", ['s'] = "awedxz", ['d'] = "serfcx",
        ['f'] = "drtgvc", ['g'] = "ftyhbv", ['h'] = "gyujnb", ['j'] = "huikmn", ['k'] = "jiolm", ['l'] = "kop",
        ['z'] = "asx", ['x'] = "zsdc", ['c'] = "xdfv", ['v'] = "cfgb", ['b'] = "vghn", ['n'] = "bhjm", ['m'] = "njk",
    };

    /// <summary>The common Korean word one slip away from <paramref name="piece"/>, if there is one: a key left
    /// out, one more pressed, two the wrong way round, a neighbour pressed instead, Shift on a double-consonant
    /// key or off it. A slip typing Korean in Korean mode leaves broken jamo (ㄷ해ㅏㄴ for 대한) that may read
    /// as English keys (egoks); left as typed, it is the person's own typo to fix, not English to undo.</summary>
    public string? KoreanSlip(string piece)
    {
        var keys = KoreanListKeys(piece).ToCharArray();
        if (keys.Length < 2 || !keys.All(Text.IsAsciiLetter)) return null;
        string? Word(List<char> candidate)
        {
            if (KeyStroke.Keys(new string(candidate.ToArray())) is not { } strokes) return null;
            var reading = TwoSetKorean.Compose(strokes);
            return !reading.Any(Text.IsLoneJamo) && IsKoreanWord(reading) ? reading : null;
        }
        for (var index = 0; index < keys.Length; index++)
        {
            var dropped = keys.ToList();
            dropped.RemoveAt(index);
            if (Word(dropped) is { } d) return d;
            if (index + 1 < keys.Length && keys[index] != keys[index + 1])
            {
                var swapped = keys.ToList();
                (swapped[index], swapped[index + 1]) = (swapped[index + 1], swapped[index]);
                if (Word(swapped) is { } s) return s;
            }
            var lower = char.ToLowerInvariant(keys[index]);
            var replacements = (NeighbourKeys.GetValueOrDefault(lower) ?? "").ToList();
            if ("qwertop".Contains(lower)) replacements.Add(char.IsUpper(keys[index]) ? lower : char.ToUpperInvariant(lower));
            foreach (var other in replacements)
            {
                var replaced = keys.ToList();
                replaced[index] = other;
                if (Word(replaced) is { } r) return r;
            }
        }
        for (var index = 0; index <= keys.Length; index++)
        {
            for (var letter = 'a'; letter <= 'z'; letter++)
            {
                var inserted = keys.ToList();
                inserted.Insert(index, letter);
                if (Word(inserted) is { } i) return i;
            }
        }
        return null;
    }

    /// <summary>A Korean word common enough for <see cref="KoreanSlip"/>, or one with a particle or ending
    /// after it (명이라고: 명 and 이라고), as Korean writes most words.</summary>
    internal bool IsKoreanWord(string reading)
    {
        if (KoreanCount(reading) >= Limits.SlipKorean) return true;
        for (var length = 1; length <= Math.Min(4, Math.Max(reading.Length - 1, 1)); length++)
        {
            if (reading.Length <= length) continue;
            // One syllable and one more is too little to go on (체에 is no word for cpp).
            if (length < 2 && reading.Length - length < 2) continue;
            if (JosaSplitter.IsTail(reading[^length..]) && KoreanCount(reading[..^length]) >= Limits.SlipKorean) return true;
        }
        return false;
    }

    /// <summary>A head that reads, in Korean, as one consonant left over and whole syllables after it.</summary>
    internal static bool ReadsAsSlippedKorean(string head)
    {
        if (KeyStroke.Keys(head) is not { } keys) return false;
        var reading = TwoSetKorean.Compose(keys);
        if (reading.Length < 2 || !Text.IsLoneJamo(reading[0]) || Text.IsVowelJamo(reading[0])) return false;
        return !reading.Skip(1).Any(Text.IsLoneJamo);
    }
}
