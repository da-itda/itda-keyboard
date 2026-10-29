using System.Text;

namespace KeyboardItda.Engine;

/// <summary>Korean two-set (두벌식) layout: keys → Hangul as an IME composes them, and back.</summary>
public static class TwoSetKorean
{
    private static readonly Dictionary<char, char> Plain = new()
    {
        ['q'] = 'ㅂ', ['w'] = 'ㅈ', ['e'] = 'ㄷ', ['r'] = 'ㄱ', ['t'] = 'ㅅ',
        ['y'] = 'ㅛ', ['u'] = 'ㅕ', ['i'] = 'ㅑ', ['o'] = 'ㅐ', ['p'] = 'ㅔ',
        ['a'] = 'ㅁ', ['s'] = 'ㄴ', ['d'] = 'ㅇ', ['f'] = 'ㄹ', ['g'] = 'ㅎ',
        ['h'] = 'ㅗ', ['j'] = 'ㅓ', ['k'] = 'ㅏ', ['l'] = 'ㅣ',
        ['z'] = 'ㅋ', ['x'] = 'ㅌ', ['c'] = 'ㅊ', ['v'] = 'ㅍ', ['b'] = 'ㅠ', ['n'] = 'ㅜ', ['m'] = 'ㅡ',
    };

    /// <summary>Shift changes only these seven keys; on the rest it types the plain jamo.</summary>
    private static readonly Dictionary<char, char> Shifted = new()
    {
        ['q'] = 'ㅃ', ['w'] = 'ㅉ', ['e'] = 'ㄸ', ['r'] = 'ㄲ', ['t'] = 'ㅆ', ['o'] = 'ㅒ', ['p'] = 'ㅖ',
    };

    private static readonly Dictionary<char, KeyStroke> KeyForJamo = BuildKeyForJamo();

    private static Dictionary<char, KeyStroke> BuildKeyForJamo()
    {
        var table = new Dictionary<char, KeyStroke>();
        foreach (var (letter, jamo) in Plain) table[jamo] = new KeyStroke(letter, false);
        foreach (var (letter, jamo) in Shifted) table[jamo] = new KeyStroke(letter, true);
        return table;
    }

    public static char Jamo(KeyStroke key) =>
        key.Shift && Shifted.TryGetValue(key.Letter, out var jamo) ? jamo : Plain[key.Letter];

    /// <summary>The text a two-set IME leaves on screen for these keys.</summary>
    public static string Compose(IEnumerable<KeyStroke> keys)
    {
        var composer = new Composer();
        foreach (var key in keys) composer.Feed(Jamo(key));
        return composer.Finish();
    }

    /// <summary>The keys that type <paramref name="text"/> in two-set Korean; null if it holds
    /// anything but Hangul. <c>Compose(Decompose(s)) == s</c> for any run of complete syllables.</summary>
    public static List<KeyStroke>? Decompose(string text)
    {
        var keys = new List<KeyStroke>();
        foreach (var character in text)
        {
            if (Hangul.Parts(character) is var (initial, medial, final))
            {
                keys.AddRange(KeysFor(initial)!);
                keys.AddRange(KeysFor(medial)!);
                if (final is { } f) keys.AddRange(KeysFor(f)!);
            }
            else if (KeysFor(character) is { } jamoKeys)
            {
                keys.AddRange(jamoKeys);
            }
            else
            {
                return null;
            }
        }
        return keys;
    }

    private static List<KeyStroke>? KeysFor(char jamo)
    {
        if (KeyForJamo.TryGetValue(jamo, out var key)) return [key];
        if (Hangul.CompoundMedials.TryGetValue(jamo, out var pair) || Hangul.CompoundFinals.TryGetValue(jamo, out pair))
            return [KeyForJamo[pair.First], KeyForJamo[pair.Second]];
        return null;
    }

    /// <summary>The syllable being built, one jamo at a time, the way a two-set IME does it.</summary>
    private sealed class Composer
    {
        private readonly StringBuilder output = new();
        private char? initial;
        private char? medial;
        private char? final;

        public void Feed(char jamo)
        {
            if (Hangul.IsVowel(jamo)) FeedVowel(jamo); else FeedConsonant(jamo);
        }

        public string Finish()
        {
            Flush();
            return output.ToString();
        }

        private void FeedConsonant(char consonant)
        {
            if (final is { } current)
            {
                // ㄹ then ㄱ makes ㄺ; anything else starts the next syllable.
                if (Hangul.JoinFinal.TryGetValue(current, out var row) && row.TryGetValue(consonant, out var cluster))
                {
                    final = cluster;
                    return;
                }
            }
            else if (initial is not null && medial is not null && Hangul.CanBeFinal(consonant))
            {
                final = consonant;
                return;
            }
            Flush();
            initial = consonant;
        }

        private void FeedVowel(char vowel)
        {
            if (final is { } current)
            {
                // A vowel takes the last consonant of the final as its own initial:
                // 갈 + ㄱ + ㅏ is 갈가, and 가 + ㄴ + ㅏ is 가나.
                char moved;
                if (Hangul.CompoundFinals.TryGetValue(current, out var pair))
                {
                    final = pair.First;
                    moved = pair.Second;
                }
                else
                {
                    final = null;
                    moved = current;
                }
                Flush();
                initial = moved;
                medial = vowel;
            }
            else if (medial is { } currentMedial)
            {
                if (Hangul.JoinMedial.TryGetValue(currentMedial, out var row) && row.TryGetValue(vowel, out var compound))
                {
                    medial = compound;
                }
                else
                {
                    Flush();
                    medial = vowel;
                }
            }
            else
            {
                medial = vowel;
            }
        }

        private void Flush()
        {
            if (initial is { } i && medial is { } m) output.Append(Hangul.Syllable(i, m, final));
            else if (initial is { } onlyInitial) output.Append(onlyInitial);
            else if (medial is { } onlyMedial) output.Append(onlyMedial);
            initial = null;
            medial = null;
            final = null;
        }
    }
}
