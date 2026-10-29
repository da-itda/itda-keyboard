using System.Text.Json;
using System.Text.Json.Serialization;

namespace KeyboardItda.Engine;

/// <summary>The kind of field the person types in, as far as the language goes.</summary>
public enum FieldKind
{
    Text,
    /// <summary>A browser's address bar: mostly addresses and English searches.</summary>
    Address,
    Search,
    Terminal,
}

/// <summary>
/// What the person's own fixes say about each place they type: per app and kind of field,
/// how many words they put into English and into Korean, and how often the automatic
/// decision there was missed or wrong. It leans the decisions there at once, and stays on
/// this computer. Saved as the same JSON the Mac writes (<c>counts</c>, <c>corrections</c>).
/// </summary>
public sealed class Adaptation
{
    /// <summary>Per place (<c>slot</c>): words meant in English, words meant in Korean.</summary>
    [JsonPropertyName("counts")]
    public Dictionary<string, int[]> Counts { get; init; } = new(StringComparer.Ordinal);
    /// <summary>Per place and input mode (<c>slot|en</c>, <c>slot|ko</c>): missed, wrong.</summary>
    [JsonPropertyName("corrections")]
    public Dictionary<string, int[]> Corrections { get; init; } = new(StringComparer.Ordinal);

    public static string Slot(string app, FieldKind kind) => $"{app}|{kind.ToString().ToLowerInvariant()}";

    public void Record(string slot, InputMode meant)
    {
        var pair = Counts.TryGetValue(slot, out var existing) ? existing : [0, 0];
        pair[meant == InputMode.English ? 0 : 1] += 1;
        Counts[slot] = pair;
    }

    private static string Key(string slot, InputMode screen) => $"{slot}|{(screen == InputMode.English ? "en" : "ko")}";

    public void Record(string slot, TypingSession.Correction correction)
    {
        var (index, step) = correction.Kind switch
        {
            TypingSession.CorrectionKind.Missed => (0, 1),
            TypingSession.CorrectionKind.Wrong => (1, 1),
            _ => (0, -1),
        };
        var key = Key(slot, correction.Screen);
        var pair = Corrections.TryGetValue(key, out var existing) ? existing : [0, 0];
        pair[index] = Math.Max(0, pair[index] + step);
        Corrections[key] = pair;
    }

    /// <summary>How much likelier English is in that place, as log odds: where the field leans
    /// by its kind (an address bar, e^1), plus half the log ratio of the person's own fixes
    /// there, kept within ±2.</summary>
    public double EnglishBias(string slot, FieldKind kind)
    {
        var prior = kind == FieldKind.Address ? 1.0 : 0;
        if (!Counts.TryGetValue(slot, out var pair)) return prior;
        var personal = 0.5 * EngineMath.Log((pair[0] + 1.0) / (pair[1] + 1.0));
        return prior + Math.Min(2, Math.Max(-2, personal));
    }

    /// <summary>How far the score leans toward converting words typed in <paramref name="screen"/>
    /// mode here, as log odds, within ±1.5.</summary>
    public double ScoreOffset(string slot, InputMode screen)
    {
        if (!Corrections.TryGetValue(Key(slot, screen), out var pair)) return 0;
        return Math.Min(1.5, Math.Max(-1.5, 0.5 * EngineMath.Log((pair[0] + 1.0) / (pair[1] + 1.0))));
    }

    public string ToJson() => JsonSerializer.Serialize(this);

    /// <summary>What an older version saved, without <c>corrections</c>, still reads.</summary>
    public static Adaptation FromJson(string json) => JsonSerializer.Deserialize<Adaptation>(json) ?? new Adaptation();
}
