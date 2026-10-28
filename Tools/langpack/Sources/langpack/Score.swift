import Foundation
import KeyboardItdaEngine

/// `langpack score <train-pack> <examples.tsv> <check-pack> <validation.tsv> [--cost c]`
///
/// The redesign's second step (PLAN: 판단 방식 재설계 2단계): one score instead of rules.
/// Each word typed in one mode becomes a handful of signals the rules use one by one —
/// the keys' look in both languages, how common each reading is, broken jamo, capitals,
/// the word before, a particle after an English head — and a logistic regression learns
/// from `langpack gen`'s examples how likely the word was meant in the other language.
///
/// The bar is the engine as it is: the threshold is set on the training examples so the
/// model converts words typed right no more often than the engine does there, then both
/// are measured on the validation examples (other articles, other English words, a pack
/// that never saw them). With `--cost c` the threshold instead minimises c × wrong
/// conversions + missed fixes on the training examples.
enum Score {
    struct Example {
        var features: [Double]
        var needsFix: Bool
        /// The word comes out as meant when converted with `plan`, or as typed.
        var rightIfConverted: Bool
        var baselineConverts: Bool
        var baselineRight: Bool
        var habit: String
        var hidden: Bool
        /// Keys, then what was meant, for reading the words the two disagree on.
        var label: String
    }

    static let names = [
        "상수", "키 모양(다른 언어 쪽)", "보이는 단어 빈도", "다른 언어 단어 빈도", "보이는 단어 없음", "다른 언어 단어 없음",
        "영문 화면·한글 읽기 깨짐", "한글 화면·자모 깨짐", "한글 화면·영어 대문자", "영문 화면·영어 대문자",
        "앞 단어 다른 언어", "앞 단어 같은 언어", "1/키 수", "2키 이하", "숫자 뒤", "기호·숫자 낀 단어",
        "영어+조사로 나뉨", "영문 화면", "지금 엔진이 바꿈",
    ]

    static func isLoneJamo(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3131...0x318E).contains(value)
    }

    /// The signals for one word, each leaning toward "meant in the other language" when
    /// positive; nil when the word has no letters to judge.
    static func features(keys word: String, trailing: String, screen: InputMode, previous: Bool?,
                         decider: Decider, withBaseline: Bool) -> (features: [Double], verdict: Decider.Verdict)? {
        let verdict = decider.verdict(word: word, trailing: trailing, screen: screen, previousWasKorean: previous)
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return nil }
        let english = String(piece).lowercased()
        let korean = TwoSetKorean.compose(keys)
        let englishCount = decider.englishWords.count(english)
        let koreanCount = decider.koreanCount(korean)
        let typedEnglish = screen == .english
        let own = typedEnglish ? englishCount : koreanCount
        let other = typedEnglish ? koreanCount : englishCount
        let margin = decider.korean.score(KeyModel.koreanKeys(piece)) - decider.english.score(KeyModel.englishKeys(piece))
        let broken = korean.contains(where: isLoneJamo)
        let capital = piece.contains { $0.isUppercase && !"QWERTOP".contains($0) }
        // `previous` is whether the word before was Korean; Korean is the other language
        // on an English screen.
        let otherIsKorean = typedEnglish
        let split = JosaSplitter.candidates(typed: String(piece)).first
        let splitKnown = split.map { decider.englishWords.count($0.head.lowercased()) > 0 } ?? false
        var features: [Double] = [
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
        ]
        if withBaseline { features.append(verdict.plan == nil ? 0 : 1) }
        return (features, verdict)
    }

    static func load(_ path: String, decider: Decider, withBaseline: Bool) throws -> [Example] {
        var examples: [Example] = []
        let text = try String(contentsOfFile: path, encoding: .utf8)
        for line in text.split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 17, f[6] == "0" else { continue }
            let screen: InputMode = f[5] == "ko" ? .korean : .english
            let trailing = f[7] == "SP" ? " " : f[7]
            let previous: Bool? = f[11] == "-" ? nil : f[11] == "ko"
            guard let (features, verdict) = Self.features(keys: f[4], trailing: trailing, screen: screen, previous: previous,
                                                          decider: decider, withBaseline: withBaseline)
            else { continue }
            let meant = f[8], shown = f[9]
            // Converting: the engine's own plan when it has one (it knows particles and
            // tails), else the whole word flipped.
            let plan = verdict.plan ?? ManualConversion.plan(word: f[4], trailing: trailing, screen: screen)
            let before = shown + trailing
            let converted = plan.map { String(before.dropLast(min($0.deleteCount, before.count))) + $0.insert } ?? before
            examples.append(Example(features: features, needsFix: f[10] == "1",
                                    rightIfConverted: converted == meant + trailing,
                                    baselineConverts: verdict.plan != nil, baselineRight: f[14] == "1",
                                    habit: f[2], hidden: f[12] == "1",
                                    label: "\(f[4]) (\(f[9]) → \(meant)) 앞:\(f[11])"))
        }
        return examples
    }

    /// Logistic regression by Newton's method, a little L2 so rare signals stay finite.
    static func fit(_ examples: [Example], iterations: Int = 12, l2: Double = 1) -> [Double] {
        let n = examples[0].features.count
        var weights = [Double](repeating: 0, count: n)
        for iteration in 0..<iterations {
            var gradient = [Double](repeating: 0, count: n)
            var hessian = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
            var loss = 0.0
            for example in examples {
                let x = example.features
                let p = sigmoid(dot(weights, x))
                let y: Double = example.needsFix ? 1 : 0
                loss -= y * log(max(p, 1e-12)) + (1 - y) * log(max(1 - p, 1e-12))
                let w = max(p * (1 - p), 1e-9)
                for i in 0..<n where x[i] != 0 {
                    gradient[i] += (p - y) * x[i]
                    for j in i..<n where x[j] != 0 { hessian[i][j] += w * x[i] * x[j] }
                }
            }
            for i in 0..<n {
                gradient[i] += l2 * weights[i]
                hessian[i][i] += l2
                for j in 0..<i { hessian[i][j] = hessian[j][i] }
            }
            let step = solve(hessian, gradient)
            for i in 0..<n { weights[i] -= step[i] }
            FileHandle.standardError.write("  반복 \(iteration + 1): 손실 \(String(format: "%.1f", loss))\n".data(using: .utf8)!)
        }
        return weights
    }

    static func sigmoid(_ z: Double) -> Double { 1 / (1 + exp(-z)) }
    static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    /// Gaussian elimination with partial pivoting.
    static func solve(_ matrix: [[Double]], _ vector: [Double]) -> [Double] {
        var a = matrix, b = vector
        let n = b.count
        for column in 0..<n {
            let pivot = (column..<n).max { abs(a[$0][column]) < abs(a[$1][column]) }!
            a.swapAt(column, pivot); b.swapAt(column, pivot)
            for row in (column + 1)..<n {
                let factor = a[row][column] / a[column][column]
                guard factor != 0 else { continue }
                for k in column..<n { a[row][k] -= factor * a[column][k] }
                b[row] -= factor * b[column]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            x[row] = (b[row] - ((row + 1)..<n).reduce(0) { $0 + a[row][$1] * x[$1] }) / a[row][row]
        }
        return x
    }

    struct Outcome {
        var fix = 0, fixed = 0, keep = 0, wronglyConverted = 0
        mutating func add(_ example: Example, converts: Bool) {
            if example.needsFix {
                fix += 1
                if converts && example.rightIfConverted { fixed += 1 }
            } else {
                keep += 1
                if converts && !example.rightIfConverted { wronglyConverted += 1 }
            }
        }
        var line: String {
            String(format: "고칠 단어 고침 %.2f%% (%d/%d), 맞는 단어 잘못 바꿈 %.3f%% (%d/%d)",
                   Double(fixed) / Double(max(fix, 1)) * 100, fixed, fix,
                   Double(wronglyConverted) / Double(max(keep, 1)) * 100, wronglyConverted, keep)
        }
    }

    static func main(arguments: [String]) throws {
        let withBaseline = arguments.contains("--with-baseline")
        let cost = arguments.firstIndex(of: "--cost").flatMap { Double(arguments[$0 + 1]) }
        let trainDecider = try loadDecider(URL(fileURLWithPath: arguments[2]))
        let train = try load(arguments[3], decider: trainDecider, withBaseline: withBaseline)
        let checkDecider = try loadDecider(URL(fileURLWithPath: arguments[4]))
        let check = try load(arguments[5], decider: checkDecider, withBaseline: withBaseline)
        print("학습 \(train.count)단어, 검증 \(check.count)단어 (한 모드로 친 단어)\(withBaseline ? ", 지금 엔진 판정도 신호로" : "")")

        let weights = fit(train)
        print("가중치 (+는 다른 언어 쪽):")
        for (name, weight) in zip(names, weights) { print(String(format: "  %@ %+.3f", name, weight)) }

        // The threshold, on the training examples only.
        let trainScores = train.map { sigmoid(dot(weights, $0.features)) }
        var baselineTrain = Outcome()
        for example in train { baselineTrain.add(example, converts: example.baselineConverts) }
        let candidates = stride(from: 0.30, through: 0.995, by: 0.005).map { $0 }
        func outcome(_ examples: [Example], _ scores: [Double], _ threshold: Double) -> Outcome {
            var result = Outcome()
            for (example, score) in zip(examples, scores) { result.add(example, converts: score >= threshold) }
            return result
        }
        let threshold: Double
        if let cost {
            threshold = candidates.min { a, b in
                let x = outcome(train, trainScores, a), y = outcome(train, trainScores, b)
                return cost * Double(x.wronglyConverted) + Double(x.fix - x.fixed) < cost * Double(y.wronglyConverted) + Double(y.fix - y.fixed)
            }!
        } else {
            threshold = candidates.first { outcome(train, trainScores, $0).wronglyConverted <= baselineTrain.wronglyConverted } ?? 0.995
        }
        print(String(format: "기준값 %.3f (%@)", threshold, cost.map { "잘못 바꿈 비용 \($0)배" } ?? "학습 자료에서 잘못 바꿈이 지금 엔진 이하"))
        print("학습:  지금 엔진  \(baselineTrain.line)")
        print("       새 점수    \(outcome(train, trainScores, threshold).line)")

        let checkScores = check.map { sigmoid(dot(weights, $0.features)) }
        var baselineCheck = Outcome(), modelCheck = Outcome()
        var byHabit: [String: (Outcome, Outcome)] = [:]
        var hidden = (Outcome(), Outcome())
        for (example, score) in zip(check, checkScores) {
            baselineCheck.add(example, converts: example.baselineConverts)
            modelCheck.add(example, converts: score >= threshold)
            var pair = byHabit[example.habit] ?? (Outcome(), Outcome())
            pair.0.add(example, converts: example.baselineConverts)
            pair.1.add(example, converts: score >= threshold)
            byHabit[example.habit] = pair
            if example.hidden {
                hidden.0.add(example, converts: example.baselineConverts)
                hidden.1.add(example, converts: score >= threshold)
            }
        }
        print("검증:  지금 엔진  \(baselineCheck.line)")
        print("       새 점수    \(modelCheck.line)")
        for habit in Simulation.Policy.allCases {
            guard let pair = byHabit[habit.rawValue] else { continue }
            print("  \(habit.rawValue)\n    지금 엔진  \(pair.0.line)\n    새 점수    \(pair.1.line)")
        }
        if let count = arguments.firstIndex(of: "--diff").flatMap({ Int(arguments[$0 + 1]) }) {
            func listed(_ title: String, _ test: (Example, Bool) -> Bool) {
                let words = zip(check, checkScores).filter { test($0.0, $0.1 >= threshold) }
                var seen: [String: Int] = [:]
                for (example, _) in words { seen[example.label, default: 0] += 1 }
                print("-- \(title): \(words.count)")
                for (label, times) in seen.sorted(by: { $0.value > $1.value }).prefix(count) { print("   \(label) ×\(times)") }
            }
            listed("새 점수만 맞게 고침") { $0.needsFix && $0.rightIfConverted && $1 && !$0.baselineConverts }
            listed("지금 엔진만 맞게 고침") { $0.needsFix && $0.rightIfConverted && !$1 && $0.baselineConverts }
            listed("새 점수가 잘못 바꿈") { !$0.needsFix && $1 && !$0.rightIfConverted }
            listed("지금 엔진이 잘못 바꿈") { example, _ in !example.needsFix && example.baselineConverts }
        }
        if hidden.0.fix + hidden.0.keep > 0 {
            print("  팩에 없는 단어\n    지금 엔진  \(hidden.0.line)\n    새 점수    \(hidden.1.line)")
        }
    }
}
