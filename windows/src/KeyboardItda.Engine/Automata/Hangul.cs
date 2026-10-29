namespace KeyboardItda.Engine;

/// <summary>
/// Unicode tables for modern Hangul. Jamo are held as compatibility jamo (ㄱ, ㅏ, U+3131…),
/// which is also what an IME shows for a jamo that did not join a syllable.
/// </summary>
internal static class Hangul
{
    internal const string Initials = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ";
    internal const string Medials = "ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ";
    /// <summary>Index 0 is "no final consonant".</summary>
    internal static readonly char?[] Finals =
        new char?[] { null }.Concat("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ".Select(c => (char?)c)).ToArray();

    private const int SyllableBase = 0xAC00;
    private const int SyllableCount = 19 * 21 * 28;

    /// <summary>Vowels that two-set Korean builds from two keys (ㅗ + ㅏ = ㅘ).</summary>
    internal static readonly Dictionary<char, (char First, char Second)> CompoundMedials = new()
    {
        ['ㅘ'] = ('ㅗ', 'ㅏ'), ['ㅙ'] = ('ㅗ', 'ㅐ'), ['ㅚ'] = ('ㅗ', 'ㅣ'),
        ['ㅝ'] = ('ㅜ', 'ㅓ'), ['ㅞ'] = ('ㅜ', 'ㅔ'), ['ㅟ'] = ('ㅜ', 'ㅣ'),
        ['ㅢ'] = ('ㅡ', 'ㅣ'),
    };

    /// <summary>Final clusters built from two consonant keys (ㄹ + ㄱ = ㄺ). ㄲ and ㅆ are not
    /// here: they come from one shifted key.</summary>
    internal static readonly Dictionary<char, (char First, char Second)> CompoundFinals = new()
    {
        ['ㄳ'] = ('ㄱ', 'ㅅ'), ['ㄵ'] = ('ㄴ', 'ㅈ'), ['ㄶ'] = ('ㄴ', 'ㅎ'),
        ['ㄺ'] = ('ㄹ', 'ㄱ'), ['ㄻ'] = ('ㄹ', 'ㅁ'), ['ㄼ'] = ('ㄹ', 'ㅂ'), ['ㄽ'] = ('ㄹ', 'ㅅ'),
        ['ㄾ'] = ('ㄹ', 'ㅌ'), ['ㄿ'] = ('ㄹ', 'ㅍ'), ['ㅀ'] = ('ㄹ', 'ㅎ'),
        ['ㅄ'] = ('ㅂ', 'ㅅ'),
    };

    internal static readonly Dictionary<char, Dictionary<char, char>> JoinMedial = JoinTable(CompoundMedials);
    internal static readonly Dictionary<char, Dictionary<char, char>> JoinFinal = JoinTable(CompoundFinals);

    private static Dictionary<char, Dictionary<char, char>> JoinTable(Dictionary<char, (char First, char Second)> compounds)
    {
        var table = new Dictionary<char, Dictionary<char, char>>();
        foreach (var (compound, (first, second)) in compounds)
        {
            if (!table.TryGetValue(first, out var row)) table[first] = row = new Dictionary<char, char>();
            row[second] = compound;
        }
        return table;
    }

    internal static bool IsVowel(char jamo) => Medials.Contains(jamo);

    internal static bool CanBeFinal(char jamo) => Array.IndexOf(Finals, jamo) >= 0;

    internal static char Syllable(char initial, char medial, char? final)
    {
        var i = Initials.IndexOf(initial);
        var m = Medials.IndexOf(medial);
        var f = Array.IndexOf(Finals, final);
        return (char)(SyllableBase + (i * 21 + m) * 28 + f);
    }

    /// <summary>Splits a precomposed syllable (가–힣); null for anything else.</summary>
    internal static (char Initial, char Medial, char? Final)? Parts(char character)
    {
        int value = character;
        if (value < SyllableBase || value >= SyllableBase + SyllableCount) return null;
        var offset = value - SyllableBase;
        return (Initials[offset / (21 * 28)], Medials[offset / 28 % 21], Finals[offset % 28]);
    }
}
