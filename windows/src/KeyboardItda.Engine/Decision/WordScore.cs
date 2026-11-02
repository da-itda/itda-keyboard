using System.Globalization;

namespace KeyboardItda.Engine;

/// <summary>
/// One score for "this word was meant in the other language": the signals the rules weigh
/// one at a time — the keys' look in both languages, how common each reading is, broken
/// jamo, capitals, the word before, a particle after an English head, and the rules' own
/// verdict — added up with weights a logistic regression learned from typed examples.
/// Loaded from the pack's <c>score.tsv</c>.
/// </summary>
public sealed class WordScore
{
    public static readonly string[] SignalNames =
    [
        "상수", "키 모양(다른 언어 쪽)", "보이는 단어 빈도", "다른 언어 단어 빈도", "보이는 단어 없음", "다른 언어 단어 없음",
        "영문 화면·한글 읽기 깨짐", "한글 화면·자모 깨짐", "한글 화면·영어 대문자", "영문 화면·영어 대문자",
        "앞 단어 다른 언어", "앞 단어 같은 언어", "1/키 수", "2키 이하", "숫자 뒤", "기호·숫자 낀 단어",
        "영어+조사로 나뉨", "영문 화면", "지금 엔진이 바꿈",
    ];

    public double[] Weights { get; }
    /// <summary>Converted from this probability up.</summary>
    public double Threshold { get; }
    /// <summary>A word the rules converted is left as typed only below this.</summary>
    public double KeepBelow { get; }

    public WordScore(double[] weights, double threshold, double keepBelow)
    {
        Weights = weights;
        Threshold = threshold;
        KeepBelow = Math.Min(keepBelow, threshold);
    }

    /// <summary>Null unless every signal has its weight.</summary>
    public static WordScore? Parse(string text)
    {
        var byName = new Dictionary<string, double>(StringComparer.Ordinal);
        foreach (var line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = line.Split('\t', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length != 2 || !double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var value)) continue;
            byName[parts[0]] = value;
        }
        var weights = SignalNames.Where(byName.ContainsKey).Select(name => byName[name]).ToArray();
        if (weights.Length != SignalNames.Length || !byName.TryGetValue("threshold", out var threshold)) return null;
        return new WordScore(weights, threshold, byName.TryGetValue("keep_below", out var keep) ? keep : threshold);
    }

    /// <param name="offset">Log odds added for the place, from the person's own fixes.</param>
    public double Probability(double[] signals, double offset = 0)
    {
        var z = offset;
        for (var i = 0; i < Math.Min(Weights.Length, signals.Length); i++) z += Weights[i] * signals[i];
        return 1 / (1 + EngineMath.Exp(-z));
    }
}

public sealed partial class Decider
{
    /// <summary>The signals for one word, each leaning toward "meant in the other language"
    /// when positive, given the rules' verdict on it; null when the word has no letters.</summary>
    public double[]? Signals(string word, string trailing, InputMode screen, bool? previousWasKorean, bool ruleConverts)
    {
        if (ManualConversion.ConvertiblePiece(word, trailing) is not var (piece, _) || KeyStroke.Keys(piece) is not { } keys) return null;
        var koreanReading = TwoSetKorean.Compose(keys);
        var englishCount = EnglishWords.Count(piece.ToLowerInvariant());
        var koreanCount = KoreanCount(koreanReading);
        var typedEnglish = screen == InputMode.English;
        var own = typedEnglish ? englishCount : koreanCount;
        var other = typedEnglish ? koreanCount : englishCount;
        var margin = Korean.Score(KeyModel.KoreanKeys(piece)) - English.Score(KeyModel.EnglishKeys(piece));
        var broken = koreanReading.Any(Text.IsLoneJamo);
        var capital = piece.Any(c => char.IsUpper(c) && !"QWERTOP".Contains(c));
        // `previousWasKorean` is whether the word before was Korean; Korean is the other
        // language on an English screen.
        var otherIsKorean = typedEnglish;
        // The particles the score learned from, not the other tails added since.
        var split = JosaSplitter.Candidates(piece, particlesOnly: true);
        var splitKnown = split.Count > 0 && EnglishWords.Count(split[0].Head.ToLowerInvariant()) > 0;
        return
        [
            1,
            typedEnglish ? margin : -margin,
            EngineMath.Log(1 + own),
            EngineMath.Log(1 + other),
            own == 0 ? 1 : 0,
            other == 0 ? 1 : 0,
            typedEnglish && broken ? 1 : 0,
            !typedEnglish && broken ? 1 : 0,
            !typedEnglish && capital ? 1 : 0,
            typedEnglish && capital ? 1 : 0,
            previousWasKorean is { } p1 ? (p1 == otherIsKorean ? 1 : 0) : 0,
            previousWasKorean is { } p2 ? (p2 != otherIsKorean ? 1 : 0) : 0,
            1.0 / keys.Count,
            keys.Count <= 2 ? 1 : 0,
            ManualConversion.PieceFollowsDigit(word, trailing) ? 1 : 0,
            piece.Length != word.Length ? 1 : 0,
            splitKnown ? 1 : 0,
            typedEnglish ? 1 : 0,
            ruleConverts ? 1 : 0,
        ];
    }
}
