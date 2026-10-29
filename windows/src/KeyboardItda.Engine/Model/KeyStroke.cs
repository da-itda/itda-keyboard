namespace KeyboardItda.Engine;

/// <summary>
/// One physical letter key, named by what it prints on a US QWERTY layout, plus Shift.
/// The word buffer is kept as "US-typed text" whatever input mode was on: <c>dkssud</c> is
/// the same buffer whether the screen shows <c>dkssud</c> or <c>안녕</c>. Shift is kept per
/// key because it changes the Korean jamo (<c>q</c> is ㅂ, <c>Q</c> is ㅃ).
/// </summary>
public readonly record struct KeyStroke(char Letter, bool Shift)
{
    /// <summary>Reads a typed ASCII letter; uppercase means Shift was held.</summary>
    public static KeyStroke? FromTyped(char typed)
    {
        if (!Text.IsAsciiLetter(typed)) return null;
        return new KeyStroke(char.ToLowerInvariant(typed), char.IsUpper(typed));
    }

    /// <summary>What the key prints on a US layout.</summary>
    public char Typed => Shift ? char.ToUpperInvariant(Letter) : Letter;

    /// <summary>Parses text made only of ASCII letters; null if anything else is present.</summary>
    public static List<KeyStroke>? Keys(string text)
    {
        var keys = new List<KeyStroke>(text.Length);
        foreach (var character in text)
        {
            if (FromTyped(character) is not { } key) return null;
            keys.Add(key);
        }
        return keys;
    }

    /// <summary>The text these keys print on a US layout.</summary>
    public static string TypedText(IEnumerable<KeyStroke> keys) => new(keys.Select(k => k.Typed).ToArray());
}

/// <summary>Character tests as the Swift engine makes them (ASCII where it says so).</summary>
public static class Text
{
    public static bool IsAscii(char c) => c < 128;
    public static bool IsAsciiLetter(char c) => c is >= 'a' and <= 'z' or >= 'A' and <= 'Z';
    public static bool IsAsciiDigit(char c) => c is >= '0' and <= '9';
    public static bool IsLoneJamo(char c) => c is >= 'ㄱ' and <= 'ㆎ';
    public static bool IsVowelJamo(char c) => c is >= 'ㅏ' and <= 'ㅣ';
    public static bool IsHangulSyllable(char c) => c is >= '가' and <= '힣';

    /// <summary>Swift's <c>split(omittingEmptySubsequences: false, whereSeparator:)</c>.</summary>
    public static List<string> SplitKeepingEmpty(string text, Func<char, bool> isSeparator)
    {
        var pieces = new List<string>();
        var start = 0;
        for (var i = 0; i < text.Length; i++)
        {
            if (!isSeparator(text[i])) continue;
            pieces.Add(text[start..i]);
            start = i + 1;
        }
        pieces.Add(text[start..]);
        return pieces;
    }

    public static string DropLast(string text, int count) => text[..Math.Max(0, text.Length - count)];
    public static string Suffix(string text, int count) => text[Math.Max(0, text.Length - count)..];
}
