using System.Text;

namespace KeyboardItda.Engine;

/// <summary>
/// The word being typed, kept as US-typed text, plus the word a boundary just ended.
/// In Korean mode Backspace is followed as the two-set input method does it: it takes the
/// last jamo of the syllable being composed, and once nothing is being composed, a whole
/// syllable. The syllables before the one being composed are committed then, so a key typed
/// next never joins them: 가 + ㄱ shows 가ㄱ, not 각. <see cref="Breaks"/> records where
/// composition started over, so the word still reads as the screen shows it.
/// </summary>
public sealed class WordBuffer
{
    /// <param name="Trailing">What the boundary typed after the word (one space, a comma …).</param>
    /// <param name="Breaks">Where Korean composition started over inside the word.</param>
    public sealed record Ended(string Word, string Trailing, double At, List<int> Breaks);

    public string Current { get; private set; } = "";
    public Ended? EndedWord { get; private set; }
    /// <summary>Offsets in <see cref="Current"/> where Korean composition started over.</summary>
    public List<int> Breaks { get; private set; } = [];
    /// <summary>A Korean syllable is being composed: Backspace takes its last jamo.</summary>
    private bool composing;

    public WordBuffer Copy() => new()
    {
        Current = Current, EndedWord = EndedWord, Breaks = [.. Breaks], composing = composing,
    };

    /// <param name="korean">The key went to the Korean input method.</param>
    public void Type(char character, bool korean = false)
    {
        var letter = Text.IsAsciiLetter(character);
        // Nothing is being composed after the syllable before went or was committed: the
        // key starts a syllable of its own.
        if (korean && letter && !composing && Current.Length > 0 && Text.IsAsciiLetter(Current[^1]))
            Breaks.Add(Current.Length);
        Current += character;
        composing = korean && letter;
        EndedWord = null;
    }

    /// <summary>Backspace inside the word.</summary>
    /// <param name="korean">The screen shows the word in Korean mode.</param>
    public void Backspace(bool korean = false)
    {
        if (Current.Length == 0) { Reset(); return; }
        if (!korean || !Text.IsAsciiLetter(Current[^1]))
        {
            Current = Current[..^1];
            composing = false;
            TrimBreaks();
            return;
        }
        var syllable = LastSyllableLength();
        if (composing)
        {
            // The jamo typed last goes; the syllables before are committed now.
            var start = Current.Length - syllable;
            Current = Current[..^1];
            if (syllable > 1 && start > RunStart() && !Breaks.Contains(start)) Breaks.Add(start);
            composing = syllable > 1;
        }
        else
        {
            Current = Text.DropLast(Current, syllable);
        }
        TrimBreaks();
    }

    /// <summary>A space or punctuation ended the word. A second boundary in a row leaves
    /// nothing to convert: the person has moved on.</summary>
    public void Boundary(char character, double time)
    {
        EndedWord = Current.Length == 0 ? null : new Ended(Current, character.ToString(), time, Breaks);
        Current = "";
        Breaks = [];
        composing = false;
    }

    public void Reset()
    {
        Current = "";
        EndedWord = null;
        Breaks = [];
        composing = false;
    }

    /// <summary>Starts the word over as <paramref name="keys"/>, already on screen and committed:
    /// what a conversion of the word being typed left there, which the next keys go on from.</summary>
    /// <param name="composingLast">Keys at the end the Korean input method is still composing
    /// (a switch while typing typed them again as keys); the rest is committed.</param>
    public void Restart(string keys, int composingLast = 0)
    {
        Reset();
        Current = keys;
        if (composingLast > 0)
        {
            if (composingLast < keys.Length) Breaks = [keys.Length - composingLast];
            composing = true;
        }
    }

    /// <summary>The word a conversion would act on: the one being typed, else the one a
    /// boundary ended no more than <paramref name="window"/> seconds ago.</summary>
    public (string Word, string Trailing, List<int> Breaks)? Target(double now, double window)
    {
        if (Current.Length > 0) return (Current, "", Breaks);
        if (EndedWord is { } ended && now - ended.At <= window) return (ended.Word, ended.Trailing, ended.Breaks);
        return null;
    }

    /// <summary>The word being typed as a Korean screen shows it.</summary>
    public string KoreanReading => KoreanReadingOf(Current, Breaks);

    /// <summary><paramref name="keys"/> as a Korean screen shows them when composition started over at <paramref name="breaks"/>.</summary>
    public static string KoreanReadingOf(string keys, IReadOnlyCollection<int> breaks)
    {
        var result = new StringBuilder();
        var run = new StringBuilder();
        void Flush()
        {
            if (run.Length > 0 && KeyStroke.Keys(run.ToString()) is { } strokes) result.Append(TwoSetKorean.Compose(strokes));
            run.Clear();
        }
        for (var offset = 0; offset < keys.Length; offset++)
        {
            var character = keys[offset];
            if (breaks.Contains(offset)) Flush();
            if (Text.IsAsciiLetter(character)) run.Append(character);
            else { Flush(); result.Append(character); }
        }
        Flush();
        return result.ToString();
    }

    /// <summary>Keys of the last syllable the letters at the end compose to (3 for 각, 2 for 가 in 가가).</summary>
    private int LastSyllableLength() => LastSyllableLengthOf(Current[RunStart()..]);

    /// <summary>Keys of the last syllable <paramref name="run"/>, all letters, composes to.</summary>
    public static int LastSyllableLengthOf(string run)
    {
        if (KeyStroke.Keys(run) is not { } all) return 1;
        var whole = TwoSetKorean.Compose(all);
        for (var length = 1; length <= all.Count; length++)
        {
            var head = TwoSetKorean.Compose(all.Take(all.Count - length));
            var tail = TwoSetKorean.Compose(all.Skip(all.Count - length));
            if (tail.Length == 1 && head + tail == whole) return length;
        }
        return 1;
    }

    /// <summary>Where the letters at the end that compose together start: after the last break
    /// or anything not a letter.</summary>
    private int RunStart()
    {
        var start = Current.Length;
        for (var i = Current.Length - 1; i >= 0; i--)
        {
            if (!Text.IsAsciiLetter(Current[i]) || Breaks.Contains(start)) break;
            start--;
        }
        return start;
    }

    private void TrimBreaks() => Breaks.RemoveAll(b => b >= Current.Length || b == 0);
}
