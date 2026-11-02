using System.Text;

namespace KeyboardItda.Engine;

/// <summary>Chat on purpose in Korean: ㅋㅋ, ㅠㅠ, ㅡㅡ, ㅇㅋ and their faces. A role every language has (its own
/// emoticons and shorthand); docs/language-framework.md §2.</summary>
public sealed partial class Decider
{
    internal static readonly HashSet<string> ChatPairs = new(["ㅇㅋ", "ㄱㅅ", "ㅈㅅ", "ㅊㅋ", "ㅇㅈ", "ㅎㅇ", "ㅂㅇ", "ㅅㄱ", "ㅁㅊ", "ㄹㅇ",
                                                              "ㅈㄹ", "ㄱㄷ", "ㄴㄴ", "ㅇㅇ"], StringComparer.Ordinal);

    /// <summary>Consonants typed as chat (ㅋㅋㅋ, ㅇㅋ, ㄱㅅ): one consonant again and again, or a
    /// shorthand pair and its last consonant repeated.</summary>
    internal static bool IsChatShorthand(string keys)
    {
        if (keys.Length == 0 || !keys.All(IsConsonantKey)) return false;
        if (keys.All(c => c == keys[0])) return true;
        if (keys.Length < 2 || KeyStroke.Keys(keys[..2]) is not { } strokes) return false;
        return ChatPairs.Contains(TwoSetKorean.Compose(strokes)) && keys[2..].All(c => c == keys[1]);
    }

    /// <summary>Jamo that chat repeats on their own: ㅋㅋ, ㅎㅎ, ㅠㅠ, ㅜㅜ, ㅡㅡ, ㅉㅉ, ㅇㅇ, ㄷㄷ.</summary>
    private const string ChatJamo = "ㅋㅎㅠㅜㅡㅉㅇㄷ";

    /// <summary>Keys typed in Korean mode that read as chat: a run of one chat jamo twice or more,
    /// or a face (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ), alone or beside whole syllables. Lone jamo anywhere else is no chat.</summary>
    public static bool IsKoreanChat(string typed)
    {
        // The screen, as two-set Korean shows the keys; other characters as they are.
        var shown = new StringBuilder();
        var run = new StringBuilder();
        void Flush()
        {
            if (run.Length > 0 && KeyStroke.Keys(run.ToString()) is { } keys) shown.Append(TwoSetKorean.Compose(keys));
            run.Clear();
        }
        foreach (var character in typed)
        {
            if (Text.IsAsciiLetter(character)) run.Append(character);
            else { Flush(); shown.Append(character); }
        }
        Flush();
        var text = shown.ToString();
        var found = false;
        var index = 0;
        var left = new List<char>();
        while (index < text.Length)
        {
            var character = text[index];
            if (!ChatJamo.Contains(character))
            {
                left.Add(character);
                index += 1;
                continue;
            }
            var end = index;
            while (end + 1 < text.Length && text[end + 1] == character) end += 1;
            // A face: jamo, a mark or none, jamo (ㅡ.ㅡ, ㅠ_ㅠ, ㅠㅜ).
            var face = end == index && index + 2 < text.Length && ".,_^".Contains(text[index + 1]) && ChatJamo.Contains(text[index + 2]);
            var pair = end == index && index + 1 < text.Length && "ㅠㅜ".Contains(character) && "ㅠㅜ".Contains(text[index + 1]);
            if (end > index || face || pair)
            {
                found = true;
                index = face ? index + 3 : pair ? index + 2 : end + 1;
            }
            else
            {
                left.Add(character);
                index += 1;
            }
        }
        return found && !left.Any(Text.IsLoneJamo);
    }

    /// <summary>One chat jamo key over and over in lower case, as typed in English mode: zz (ㅋㅋ),
    /// ggg (ㅎㅎㅎ), bbb (ㅠㅠㅠ), nnn (ㅜㅜㅜ). Twice only for ㅋ.</summary>
    internal static bool IsChatRun(string typed)
    {
        if (typed.Length == 0 || !"zgbn".Contains(typed[0]) || typed.Length < (typed[0] == 'z' ? 2 : 3)) return false;
        return typed.All(c => c == typed[0]);
    }

    /// <summary>Polite and plain sentence endings of speech, rare in the encyclopedia text.</summary>
    private static readonly string[] ConversationalEndings = ["요", "죠", "니다", "니까"];
}
