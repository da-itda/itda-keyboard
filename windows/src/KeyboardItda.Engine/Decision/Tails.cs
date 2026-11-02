using System.Text;

namespace KeyboardItda.Engine;

/// <summary>English with Korean after it (cps가, commit했어요): where to split, and what the switch offers. The
/// word-structure role of docs/language-framework.md §2; the tails themselves are language data
/// (JosaSplit.cs, LangPacks/ko-en/tails.tsv).</summary>
public sealed partial class Decider
{
    /// <summary>Whether the word is English for sure (<see cref="EnglishEvidence"/>), alone or before a
    /// particle, and reads as syllables too: ㅋㅋ, ㅠㅜ or mm alone stay faces.</summary>
    private bool ReadsAsEnglish(string word, string trailing)
    {
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys
            || TwoSetKorean.Compose(keys).All(Text.IsLoneJamo))
            return false;
        return (piece.Length >= 4 && EnglishEvidence(piece) == Evidence.Known)
            || JosaSplitter.Candidates(piece).Any(c => c.Head.Length >= 3 && EnglishEvidence(c.Head) == Evidence.Known);
    }

    /// <summary>Where to split an English word from the Korean after it: before the tail whose head is
    /// English for sure, the commonest such head first (video로, not vid대로); else before the longest
    /// tail. The other tails (했어요, 들) take a head English for sure, of three keys or more, a whole
    /// that is no Korean word (clago is 침해, not cla해) nor a listed English one, and a head that does not read as the start of
    /// a Korean word slipped (ㅁ사합니다 for 감사합니다).</summary>
    internal JosaSplit? PreferredSplit(string piece, bool afterDigit = false)
    {
        var wholeIsKorean = (KeyStroke.Keys(piece) is { } strokes && KoreanCount(TwoSetKorean.Compose(strokes)) >= Limits.CommonKorean)
                            || EnglishWords.Count(piece.ToLowerInvariant()) >= Limits.KnownEnglish;  // or English (domingo is no domin해)
        // A name before 님 (채ㅗ쇼ㅛ님이: a user name and 님이) need only look English, where the keys read as no Korean.
        var broken = KeyStroke.Keys(piece) is { } all && TwoSetKorean.Compose(all).Any(Text.IsLoneJamo);
        var candidates = JosaSplitter.Candidates(piece).Where(split =>
        {
            if (!JosaSplitter.IsMoreTail(split.Josa)) return true;
            // After a number only the particles: 4년제, 3개월 are Korean counters.
            if (afterDigit) return false;
            var evidence = EnglishEvidence(split.Head);
            // An abbreviation in capitals is English however short (PC용, II형, CEO인).
            var capitals = split.Head.Any(IsEnglishCapital);
            return !wholeIsKorean && split.Head.Length >= (capitals ? 2 : 3) && (capitals || !ReadsAsSlippedKorean(split.Head))
                   && (evidence == Evidence.Known || (broken && evidence == Evidence.Pattern && split.Josa.StartsWith('님')));
        }).ToList();
        // A common word before a shorter acronym-like piece, then the longer head (gdp는, not g에는; video로,
        // not vid대로); a tie keeps the longer tail, as the candidates come (Schreibmax라는, not Schreibmaxfk는).
        (bool Listed, int Length) Rank(JosaSplit split)
        {
            var form = split.Head.ToLowerInvariant();
            // Common, not merely listed: ndm (65) is no reason to take n으로 for ndm로.
            var listed = EnglishWords.Count(form) >= Limits.CommonEnglish
                         || (Learned.TryGetValue(form, out var meant) && meant == InputMode.English) || FixedEnglish.Contains(form);
            return (listed, listed ? split.Head.Length : 0);
        }
        var known = candidates.Where(c => EnglishEvidence(c.Head) == Evidence.Known).ToList();
        if (known.Count > 0)
        {
            var best = known[0];
            foreach (var c in known.Skip(1))
            {
                var (l, n) = Rank(c);
                var (lb, nb) = Rank(best);
                if ((l && !lb) || (l == lb && n > nb)) best = c;
            }
            return best;
        }
        return candidates.Count > 0 ? candidates[0] : null;
    }

    /// <summary>The keys of a word the person taught as English, when the rest is a particle after
    /// it (cps taught, cpsrk is cps가).</summary>
    private int? TaughtEnglishHead(string piece) =>
        JosaSplitter.Candidates(piece)
            .Where(c => c.Head.Length >= 2 && Learned.TryGetValue(c.Head.ToLowerInvariant(), out var meant) && meant == InputMode.English)
            .Select(c => (int?)c.Head.Length)
            .FirstOrDefault();

    /// <summary>Where the switch splits <paramref name="piece"/> into English and a Korean particle
    /// (cpsrk is cps가), and whether that is the likelier fix: taught so, or English for sure before
    /// the particle (taught, a program's name, a listed word, capitals). One whose head only looks
    /// English, or that is no Korean word either (cps, 첸), is offered after the whole word flipped;
    /// a head that reads as a Korean word is never split (tkrhkfmf is 사과를).</summary>
    public (int HeadKeys, bool First)? ParticleSplit(string piece)
    {
        var form = piece.ToLowerInvariant();
        if (LearnedMixed.TryGetValue(form, out var taught)) return (taught, true);
        if (Learned.ContainsKey(form) || DictionaryParticleLike.Contains(form)) return null;
        JosaSplit? split = PreferredSplit(piece) is { Head.Length: >= 2 } preferred ? preferred
            : JosaSplitter.Candidates(piece).Where(c => c.Head.Length >= 2).Cast<JosaSplit?>().FirstOrDefault();
        if (split is not { } chosen) return null;
        switch (EnglishEvidence(chosen.Head))
        {
            case Evidence.Known: return (chosen.Head.Length, true);
            case Evidence.Pattern: return (chosen.Head.Length, false);
            default:
                if (KeyStroke.Keys(chosen.Head) is not { } keys || KoreanWords.Count(TwoSetKorean.Compose(keys)) >= Limits.CommonKorean)
                    return null;
                return (chosen.Head.Length, false);
        }
    }
}
