using System.Globalization;

namespace KeyboardItda.Engine;

/// <summary>
/// How likely a run of keys is to be one language typed on purpose: a character n-gram
/// model over the keys themselves, not over letters or jamo. Korean typed on a QWERTY
/// keyboard has its own key rhythm (<c>dkssud</c>), so both languages are scored in the same
/// alphabet and the two readings of a word compare directly. Witten-Bell smoothing lets
/// unseen words still score by their pieces.
/// </summary>
public sealed class KeyModel
{
    public const int Order = 4;
    private const char Start = '^';
    private const char End = '$';

    private readonly Dictionary<string, double> counts;
    /// <summary>Per context: total count of what followed it, and how many different keys did.</summary>
    private readonly Dictionary<string, double> totals = new(StringComparer.Ordinal);
    private readonly Dictionary<string, double> continuations = new(StringComparer.Ordinal);
    private readonly double unigramTotal;
    /// <summary>Keys a model can predict: the letters plus the end of a word.</summary>
    private readonly double alphabetSize;

    public KeyModel(Dictionary<string, double> counts)
    {
        this.counts = counts;
        var symbols = new HashSet<char>();
        foreach (var (gram, count) in counts)
        {
            if (gram.Length == 1)
            {
                unigramTotal += count;
                symbols.Add(gram[0]);
            }
            else
            {
                var context = gram[..^1];
                totals[context] = totals.GetValueOrDefault(context) + count;
                continuations[context] = continuations.GetValueOrDefault(context) + 1;
            }
        }
        alphabetSize = Math.Max(symbols.Count, 1);
    }

    /// <summary>Reads <c>gram&lt;TAB&gt;count</c> lines, as the langpack tool writes them.</summary>
    public static KeyModel Parse(string text)
    {
        var counts = new Dictionary<string, double>(StringComparer.Ordinal);
        foreach (var line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var tab = line.IndexOf('\t');
            if (tab < 0 || !double.TryParse(line.AsSpan(tab + 1), NumberStyles.Float, CultureInfo.InvariantCulture, out var count))
                continue;
            counts[line[..tab]] = count;
        }
        return new KeyModel(counts);
    }

    /// <summary>Natural-log probability of the whole key run, end of word included.</summary>
    public double LogProbability(string keys) => Walk(keys + End);

    /// <summary>Natural-log probability that a word starts with these keys: no end of word,
    /// so a word being typed is scored by what it is so far.</summary>
    public double LogPrefixProbability(string keys) => Walk(keys);

    private double Walk(string keys)
    {
        var history = new string(Start, Order - 1);
        var total = 0.0;
        foreach (var key in keys)
        {
            total += EngineMath.Log(Probability(key, history));
            history = history[1..] + key;
        }
        return total;
    }

    /// <summary>Average per key, so words of different lengths compare.</summary>
    public double Score(string keys) => LogProbability(keys) / (keys.Length + 1);

    private double Probability(char key, string history)
    {
        // Shorter contexts first, each one interpolated with the one below it.
        var estimate = (counts.GetValueOrDefault(key.ToString()) + 1) / (unigramTotal + alphabetSize);
        var context = "";
        for (var i = history.Length - 1; i >= 0; i--)
        {
            context = history[i] + context;
            if (!totals.TryGetValue(context, out var total) || !continuations.TryGetValue(context, out var types)) break;
            var seen = counts.GetValueOrDefault(context + key);
            estimate = (seen + types * estimate) / (total + types);
        }
        return estimate;
    }

    /// <summary>English is case-blind: Shift only capitalises.</summary>
    public static string EnglishKeys(string typed) => typed.ToLowerInvariant();

    /// <summary>In two-set Korean Shift matters only on the seven double-jamo keys.</summary>
    public static string KoreanKeys(string typed) =>
        new(typed.Select(c => "QWERTOP".Contains(c) ? c : char.ToLowerInvariant(c)).ToArray());
}

/// <summary>The Swift engine's own natural log and e^x (it runs without Foundation), ported as
/// they are so scores agree with the Mac's to the last bit wherever the inputs do.</summary>
public static class EngineMath
{
    public static double Log(double value)
    {
        // ln(x) = 2·atanh((x−1)/(x+1)) after scaling x into [1, 2) by powers of two.
        if (!(value > 0)) return double.NegativeInfinity;
        var exponent = 0;
        var mantissa = value;
        while (mantissa >= 2) { mantissa /= 2; exponent += 1; }
        while (mantissa < 1) { mantissa *= 2; exponent -= 1; }
        var y = (mantissa - 1) / (mantissa + 1);
        var y2 = y * y;
        var term = y;
        var sum = 0.0;
        var n = 1.0;
        while (true)
        {
            var next = term / n;
            if (Math.Abs(next) < 1e-17) break;
            sum += next;
            term *= y2;
            n += 2;
        }
        return 2 * sum + exponent * 0.6931471805599453;
    }

    public static double Exp(double value)
    {
        // e^x = 2^k · e^r with r in [−ln2/2, ln2/2], then the series for e^r.
        if (!(value < 709)) return double.PositiveInfinity;
        if (!(value > -745)) return 0;
        const double ln2 = 0.6931471805599453;
        var k = Math.Round(value / ln2, MidpointRounding.AwayFromZero);
        var r = value - k * ln2;
        double term = 1.0, sum = 1.0, n = 1.0;
        while (Math.Abs(term) > 1e-17)
        {
            term *= r / n;
            sum += term;
            n += 1;
        }
        var result = sum;
        var power = (int)k;
        while (power > 0) { result *= 2; power -= 1; }
        while (power < 0) { result /= 2; power += 1; }
        return result;
    }
}
