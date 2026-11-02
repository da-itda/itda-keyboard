namespace KeyboardItda.Engine;

public enum InputMode
{
    Korean,
    English,
}

/// <summary>What to do on screen: delete <see cref="DeleteCount"/> characters before the caret
/// (they should read <see cref="ExpectedOnScreen"/>), type <see cref="Insert"/>, and leave the
/// input mode on <see cref="Target"/>.</summary>
public sealed record ReplacementPlan(int DeleteCount, string ExpectedOnScreen, string Insert, InputMode Target);

/// <summary>
/// The manual conversion key: flip the word just typed to the other language. Only the
/// letters after the last <c>-</c>, <c>_</c> or <c>.</c> change (<c>keyboard-</c> stays). When the
/// flipped reading would leave lone jamo and the end reads as a particle, only the particle
/// becomes Korean (<c>itdark</c> → <c>itda가</c>, <c>몌ㅑ를</c> → <c>API를</c>, spec 5.2.1).
/// </summary>
public static class ManualConversion
{
    private static bool IsSeparator(char c) => c is '-' or '_' or '.';

    /// <param name="word">The key buffer as US-typed text.</param>
    /// <param name="trailing">What was typed after the word (a space), kept as it is.</param>
    /// <param name="screen">The input mode the word was typed in, so what the screen shows.</param>
    /// <param name="splitParticle">Split off a particle even though the whole reads as Korean
    /// (slackeh, 님차도); the decision engine knows when the head is English.</param>
    /// <param name="tailKeys">On an English screen, turn only this many keys at the end to Korean
    /// (claudezhemrk → claude코드가); the decision engine found where.</param>
    /// <param name="headKeys">When split, where: the decision engine chose the head (video+로, not vid+대로).</param>
    public static ReplacementPlan? Plan(string word, string trailing, InputMode screen,
                                        bool splitParticle = false, int? tailKeys = null, int? headKeys = null)
    {
        if (ConvertiblePiece(word, trailing) is not var (piece, moved) || KeyStroke.Keys(piece) is not { } keys) return null;
        trailing = moved;

        var korean = TwoSetKorean.Compose(keys);
        // A capital off the seven double-jamo keys was typed for English (DNAdml → DNA의).
        var englishCapital = piece.Any(c => char.IsUpper(c) && !"QWERTOP".Contains(c));
        JosaSplit? split = splitParticle || korean.Any(Text.IsLoneJamo) || englishCapital
            // Where the engine chose, or before the longest particle (the other tails are the
            // engine's call: 했어요 also ends Korean typed with a slip).
            ? JosaSplitter.Candidates(piece, particlesOnly: headKeys is null).Where(c => headKeys is null || c.Head.Length == headKeys)
                .Cast<JosaSplit?>().FirstOrDefault()
            : null;

        if (screen == InputMode.English && tailKeys is { } tail && tail < piece.Length
            && KeyStroke.Keys(Text.Suffix(piece, tail)) is { } tailStrokes)
        {
            return new ReplacementPlan(tail + trailing.Length, Text.Suffix(piece, tail) + trailing,
                                       TwoSetKorean.Compose(tailStrokes) + trailing, InputMode.Korean);
        }
        if (screen == InputMode.English)
        {
            if (split is { } found)
            {
                var particleKeys = piece.Length - found.Head.Length;
                return new ReplacementPlan(particleKeys + trailing.Length, Text.Suffix(piece, particleKeys) + trailing,
                                           found.Josa + trailing, InputMode.Korean);
            }
            return new ReplacementPlan(piece.Length + trailing.Length, piece + trailing, korean + trailing, InputMode.Korean);
        }
        // A syllable can straddle the particle boundary on screen (`ㅁ가를`), so the whole
        // piece is retyped either way.
        return new ReplacementPlan(korean.Length + trailing.Length, korean + trailing,
                                   (split is { } s ? s.Head + s.Josa : piece) + trailing,
                                   split is null ? InputMode.English : InputMode.Korean);
    }

    /// <summary>The word as English up to <paramref name="headKeys"/> keys and Korean after them
    /// (cpsrk or 첸가 is cps가), the whole piece retyped from either screen. Null when there is no
    /// Korean part or no English one.</summary>
    public static ReplacementPlan? MixedPlan(string word, string trailing, InputMode screen, int headKeys)
    {
        if (ConvertiblePiece(word, trailing) is not var (piece, moved) || headKeys <= 0 || headKeys >= piece.Length
            || KeyStroke.Keys(piece) is not { } keys || KeyStroke.Keys(piece[headKeys..]) is not { } tail)
            return null;
        var shown = screen == InputMode.English ? piece : TwoSetKorean.Compose(keys);
        return new ReplacementPlan(shown.Length + moved.Length, shown + moved,
                                   piece[..headKeys] + TwoSetKorean.Compose(tail) + moved, InputMode.Korean);
    }

    /// <summary>The letters a conversion may change, and the trailing text with any separators
    /// the word ended in (<c>dkssud.</c> is the word <c>dkssud</c> before a full stop). Digits part
    /// pieces too: in <c>17qnxj</c> only <c>qnxj</c> (부터) can change. Null when the word holds
    /// anything but letters, digits and <c>-</c>, <c>_</c>, <c>.</c>, or ends in a digit.</summary>
    public static (string Piece, string Trailing)? ConvertiblePiece(string word, string trailing)
    {
        while (word.Length > 0 && IsSeparator(word[^1]))
        {
            trailing = word[^1] + trailing;
            word = word[..^1];
        }
        if (!word.All(c => (Text.IsAscii(c) && (char.IsLetter(c) || char.IsDigit(c))) || IsSeparator(c) || c is '#' or '+'))
            return null;
        var piece = Text.SplitKeepingEmpty(word, IsPieceBreak)[^1];
        return piece.Length == 0 ? null : (piece, trailing);
    }

    /// <summary>Whether the piece of <paramref name="word"/> that converts comes straight after a digit (<c>5rjs</c>).</summary>
    public static bool PieceFollowsDigit(string word, string trailing)
    {
        if (ConvertiblePiece(word, trailing) is not var (piece, moved)) return false;
        var core = Text.DropLast(word, moved.Length - trailing.Length);
        var before = Text.DropLast(core, piece.Length);
        return before.Length > 0 && char.IsDigit(before[^1]);
    }

    internal static bool IsPieceBreak(char c) => IsSeparator(c) || Text.IsAsciiDigit(c) || c is '#' or '+';

    /// <summary>What a fix by hand teaches (spec 1.2, "fixed once, never again"): the word's keys
    /// and the language the person meant. After a particle split it is the English part, so
    /// <c>ghostty에서</c> teaches <c>ghostty</c> and every later particle after it splits too.</summary>
    public static (string Keys, InputMode Meant)? Lesson(string word, string trailing, ReplacementPlan plan)
    {
        if (ConvertiblePiece(word, trailing) is not var (piece, moved)) return null;
        var inserted = Text.DropLast(plan.Insert, moved.Length);
        if (JosaSplitter.Candidates(piece).Where(c => inserted == c.Josa || inserted == c.Head + c.Josa).Cast<JosaSplit?>().FirstOrDefault() is { } split)
            return (split.Head.ToLowerInvariant(), InputMode.English);
        return (piece.ToLowerInvariant(), plan.Target);
    }

    internal static bool IsLoneJamo(char c) => Text.IsLoneJamo(c);
}
