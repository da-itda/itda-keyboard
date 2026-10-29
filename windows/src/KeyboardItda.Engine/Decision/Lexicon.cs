using System.Globalization;

namespace KeyboardItda.Engine;

/// <summary>Words a language is known to use, with how often they occur (per corpus, any scale).</summary>
public sealed class Lexicon
{
    private readonly Dictionary<string, double> counts;

    public Lexicon(Dictionary<string, double> counts) => this.counts = counts;

    /// <summary>Reads <c>word&lt;TAB&gt;count</c> lines.</summary>
    public static Lexicon Parse(string text)
    {
        var counts = new Dictionary<string, double>(StringComparer.Ordinal);
        foreach (var line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var tab = line.IndexOf('\t');
            if (tab < 0 || !double.TryParse(line.AsSpan(tab + 1), NumberStyles.Float, CultureInfo.InvariantCulture, out var count))
                continue;
            counts[line[..tab]] = count;
        }
        return new Lexicon(counts);
    }

    public double Count(string word) => counts.TryGetValue(word, out var count) ? count : 0;

    public int Size => counts.Count;

    /// <summary>Every word, sorted (by code point, as Swift sorts), for looking up by how a word starts.</summary>
    public List<string> SortedWords(double minimumCount = 0)
    {
        var words = counts.Where(pair => pair.Value >= minimumCount).Select(pair => pair.Key).ToList();
        words.Sort(StringComparer.Ordinal);
        return words;
    }
}

/// <summary>Words in order, to tell whether any of them starts a certain way: no English word
/// starts with dk, gk or tj, the keys of 아, 하, 서.</summary>
public sealed class WordStarts
{
    private readonly List<string> words;

    public WordStarts(List<string> words) => this.words = words;

    public bool AnyWordStartingWith(string prefix)
    {
        int low = 0, high = words.Count;
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (string.CompareOrdinal(words[middle], prefix) < 0) low = middle + 1; else high = middle;
        }
        return low < words.Count && words[low].StartsWith(prefix, StringComparison.Ordinal);
    }
}
