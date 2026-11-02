using System.Text;

namespace KeyboardItda.Engine;

/// <summary>How two-set Korean reads keys and the shape a slip in Korean leaves (ㅁ사합니다). The script role of
/// docs/language-framework.md §2.</summary>
public sealed partial class Decider
{
    /// <summary>Keys that type a consonant in two-set Korean.</summary>
    internal static bool IsConsonantKey(char key) => !"yuiophjklbnm".Contains(char.ToLowerInvariant(key));

    /// <summary>A head that reads, in Korean, as one consonant left over and whole syllables after it.</summary>
    internal static bool ReadsAsSlippedKorean(string head)
    {
        if (KeyStroke.Keys(head) is not { } keys) return false;
        var reading = TwoSetKorean.Compose(keys);
        if (reading.Length < 2 || !Text.IsLoneJamo(reading[0]) || Text.IsVowelJamo(reading[0])) return false;
        return !reading.Skip(1).Any(Text.IsLoneJamo);
    }
}
