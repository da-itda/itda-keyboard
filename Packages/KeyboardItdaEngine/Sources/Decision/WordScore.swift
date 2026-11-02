/// One score for "this word was meant in the other language" (PLAN: 판단 방식 재설계 2단계).
///
/// The signals the rules weigh one at a time — the keys' look in both languages, how
/// common each reading is, broken jamo, capitals, the word before, a particle after an
/// English head, and the rules' own verdict — added up with weights a logistic regression
/// learned from typed examples (`langpack gen`, `langpack score`). It lets the word before
/// settle what the word alone cannot: `to` after English words in Korean mode is no 새.
///
/// Loaded from the pack's `score.tsv`: one `name<TAB>weight` line per signal in
/// `signalNames` order, `threshold<TAB>p` and `keep_below<TAB>p`.
public struct WordScore: Sendable, Equatable {
    public static let signalNames = [
        "상수", "키 모양(다른 언어 쪽)", "보이는 단어 빈도", "다른 언어 단어 빈도", "보이는 단어 없음", "다른 언어 단어 없음",
        "영문 화면·한글 읽기 깨짐", "한글 화면·자모 깨짐", "한글 화면·영어 대문자", "영문 화면·영어 대문자",
        "앞 단어 다른 언어", "앞 단어 같은 언어", "1/키 수", "2키 이하", "숫자 뒤", "기호·숫자 낀 단어",
        "영어+조사로 나뉨", "영문 화면", "지금 엔진이 바꿈",
    ]

    public let weights: [Double]
    /// Converted from this probability up.
    public let threshold: Double
    /// A word the rules converted is left as typed only below this: the rules know words
    /// the examples lack (program names, commands: pnpm, figma typed in Korean mode).
    public let keepBelow: Double

    public init(weights: [Double], threshold: Double, keepBelow: Double) {
        self.weights = weights
        self.threshold = threshold
        self.keepBelow = min(keepBelow, threshold)
    }

    /// Nil unless every signal has its weight.
    public init?(parsing text: String) {
        var byName: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let value = Double(parts[1]) else { continue }
            byName[String(parts[0])] = value
        }
        let weights = Self.signalNames.compactMap { byName[$0] }
        guard weights.count == Self.signalNames.count, let threshold = byName["threshold"] else { return nil }
        self.init(weights: weights, threshold: threshold, keepBelow: byName["keep_below"] ?? threshold)
    }

    public var text: String {
        zip(Self.signalNames, weights).map { "\($0.0)\t\($0.1)" }.joined(separator: "\n") + "\nthreshold\t\(threshold)\nkeep_below\t\(keepBelow)\n"
    }

    /// - Parameter offset: log odds added for the place, from the person's own fixes.
    public func probability(_ signals: [Double], offset: Double = 0) -> Double {
        let z = zip(weights, signals).reduce(offset) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-z))
    }
}

extension Decider {
    /// The signals for one word, each leaning toward "meant in the other language" when
    /// positive, given the rules' verdict on it; nil when the word has no letters.
    public func signals(word: String, trailing: String, screen: InputMode, previousWasKorean previous: Bool?,
                        ruleConverts: Bool) -> [Double]? {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return nil }
        let korean = TwoSetKorean.compose(keys)
        let englishCount = englishWords.count(String(piece).lowercased())
        let koreanCount = koreanCount(korean)
        let typedEnglish = screen == .english
        let own = typedEnglish ? englishCount : koreanCount
        let other = typedEnglish ? koreanCount : englishCount
        let margin = self.korean.score(KeyModel.koreanKeys(piece)) - english.score(KeyModel.englishKeys(piece))
        let broken = korean.contains(where: ManualConversion.isLoneJamo)
        let capital = piece.contains { $0.isUppercase && !"QWERTOP".contains($0) }
        // `previous` is whether the word before was Korean; Korean is the other language
        // on an English screen.
        let otherIsKorean = typedEnglish
        // The particles the score learned from, not the other tails added since.
        let split = JosaSplitter.candidates(typed: String(piece), particlesOnly: true).first
        let splitKnown = split.map { englishWords.count($0.head.lowercased()) > 0 } ?? false
        return [
            1,
            typedEnglish ? margin : -margin,
            log(1 + own),
            log(1 + other),
            own == 0 ? 1 : 0,
            other == 0 ? 1 : 0,
            typedEnglish && broken ? 1 : 0,
            !typedEnglish && broken ? 1 : 0,
            !typedEnglish && capital ? 1 : 0,
            typedEnglish && capital ? 1 : 0,
            previous.map { $0 == otherIsKorean ? 1 : 0 } ?? 0,
            previous.map { $0 != otherIsKorean ? 1 : 0 } ?? 0,
            1 / Double(keys.count),
            keys.count <= 2 ? 1 : 0,
            ManualConversion.pieceFollowsDigit(word: word, trailing: trailing) ? 1 : 0,
            piece.count != word.count ? 1 : 0,
            splitKnown ? 1 : 0,
            typedEnglish ? 1 : 0,
            ruleConverts ? 1 : 0,
        ]
    }
}

/// Foundation-free e^x.
func exp(_ value: Double) -> Double {
    // e^x = 2^k · e^r with r in [−ln2/2, ln2/2], then the series for e^r.
    guard value < 709 else { return .infinity }
    guard value > -745 else { return 0 }
    let ln2 = 0.6931471805599453
    let k = (value / ln2).rounded()
    let r = value - k * ln2
    var term = 1.0, sum = 1.0, n = 1.0
    while abs(term) > 1e-17 {
        term *= r / n
        sum += term
        n += 1
    }
    var result = sum
    var power = Int(k)
    while power > 0 { result *= 2; power -= 1 }
    while power < 0 { result /= 2; power += 1 }
    return result
}
