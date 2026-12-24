import Foundation
import KeyboardItdaEngine
import Testing

/// Decisions on the shipped language pack (LangPacks/ko-en). Accuracy over many words is
/// measured by `Tools/langpack eval`; these pin the cases the product is about.
@Suite("Decider on the ko-en pack")
struct DeciderTests {
    nonisolated(unsafe) static let decider: Decider? = {
        // Tests/ → KeyboardItdaEngine/ → Packages/ → repository root.
        let root = String(#filePath).split(separator: "/").dropLast(4).joined(separator: "/")
        func read(_ name: String) -> String? {
            try? String(contentsOfFile: "/\(root)/LangPacks/ko-en/\(name)", encoding: .utf8)
        }
        guard let ko = read("ko.ngram"), let en = read("en.ngram"),
              let koWords = read("ko.words"), let enWords = read("en.words")
        else { return nil }
        var decider = Decider(korean: KeyModel(parsing: ko), english: KeyModel(parsing: en),
                              koreanWords: Lexicon(parsing: koWords), englishWords: Lexicon(parsing: enWords))
        decider.dictionaryParticleLike = Set((read("en.dict") ?? "").split(separator: "\n").map(String.init))
        if let tails = read("tails.tsv") { JosaSplitter.useTails(parsing: tails) }
        decider.wordScore = read("score.tsv").flatMap(WordScore.init(parsing:))
        return decider
    }()

    @Test(arguments: ["zzzz", "zzzek", "roRnfwoazz", "skTek..zz", "rkaehd.bb", "m.m", "b_b", "bn",
                      "gkqtlek...mm", "dlTdjTsmsep...bb", "WW"])
    func chatInKoreanModeStays(typed: String) throws {
        #expect(try fixed(typed, .korean) == nil)
    }

    /// Lone jamo that are no chat still convert: ㅕㄹ연까지 is no chat.
    @Test func brokenWordsAreNoChat() {
        #expect(!Decider.isKoreanChat("ufdusRkwl"))
        #expect(!Decider.isKoreanChat("dpddird"))
        #expect(Decider.isKoreanChat("zz"))
    }

    @Test func theScoreLoads() throws {
        let decider = try #require(Self.decider)
        let score = try #require(decider.wordScore)
        #expect(score.weights.count == WordScore.signalNames.count)
        #expect(score.keepBelow <= score.threshold)
    }

    /// The word before settles what the word alone cannot: `to` typed in Korean mode is
    /// 새 to the rules, English after English words.
    @Test func theWordBeforeDecides() throws {
        let decider = try #require(Self.decider)
        #expect(decider.verdict(word: "to", trailing: " ", screen: .korean, previousWasKorean: false).plan?.insert == "to ")
        #expect(decider.verdict(word: "to", trailing: " ", screen: .korean, previousWasKorean: true).plan == nil)
        #expect(decider.ruleVerdict(word: "to", trailing: " ", screen: .korean, previousWasKorean: false).plan == nil)
    }

    /// The score stays off what it never learned: short English typed in English mode
    /// (ep, not 데), Shift held by mistake in a common Korean word (dltSms is 잇는).
    @Test func theScoreLeavesWhatItDidNotLearn() throws {
        let decider = try #require(Self.decider)
        #expect(decider.verdict(word: "ep", trailing: " ", screen: .english, previousWasKorean: true).plan == nil)
        #expect(decider.verdict(word: "dltSms", trailing: " ", screen: .korean, previousWasKorean: true).plan == nil)
    }

    private func fixed(_ word: String, _ screen: InputMode, after previous: Bool? = true,
                       learned: [String: InputMode] = [:]) throws -> String? {
        var decider = try #require(Self.decider)
        decider.learned = learned
        return decider.verdict(word: word, trailing: " ", screen: screen, previousWasKorean: previous).plan?.insert
    }

    @Test(arguments: [("dkssudgktpdy", "안녕하세요 "), ("apsbqk", "메뉴바 "), ("zlqhem", "키보드 "),
                      ("gksrmf", "한글 "), ("dkdlzhsdml", "아이콘의 ")])
    func koreanTypedInEnglishModeComesBack(typed: String, expected: String) throws {
        #expect(try fixed(typed, .english) == expected)
    }

    @Test(arguments: [("figma", "figma "), ("hello", "hello "), ("notion", "notion "), ("of", "of ")])
    func englishTypedInKoreanModeComesBack(typed: String, expected: String) throws {
        #expect(try fixed(typed, .korean, after: false) == expected)
    }

    @Test(arguments: ["the", "quick", "brown", "keyboard", "work", "park", "dark", "york", "is", "of", "to"])
    func englishTypedOnPurposeStays(typed: String) throws {
        #expect(try fixed(typed, .english) == nil)
    }

    @Test(arguments: ["dkssud", "gksrmf", "zz", "gg", "dd", "rr"])
    func koreanTypedOnPurposeStays(typed: String) throws {
        // ㅋㅋ, ㅎㅎ, ㅇㅇ, ㄱㄱ are chat, not English typed by mistake.
        #expect(try fixed(typed, .korean, after: true) == nil)
    }

    @Test(arguments: [("Can", "Can "), ("Please", "Please "), ("The", "The ")])
    func capitalisedEnglishTypedInKoreanModeIsOneWord(typed: String, expected: String) throws {
        // A sentence's first word, not an abbreviation and the rest (C무).
        #expect(try fixed(typed, .korean, after: nil) == expected)
    }

    @Test func particleAfterAnEnglishWord() throws {
        // Only the particle is retyped: delete `fmf `, type `를 `.
        #expect(try fixed("Pythonfmf", .english) == "를 ")
        #expect(try fixed("DNAdml", .english) == "의 ")
    }

    @Test func dictionaryWordsAreNeverSplit() throws {
        // york, dark, network end in 가's keys but are words; York가 is not one.
        #expect(try fixed("york", .english, after: true) == nil)
        #expect(try fixed("network", .english, after: true) == nil)
        #expect(try fixed("Yorkrk", .english, after: false) == "가 ")
    }

    @Test func listedNameSplitsAfterEnglishToo() throws {
        // Claude Code로, Google Docs로: the word before is English.
        #expect(try fixed("Codefh", .english, after: false) == "로 ")
        #expect(try fixed("Docsfh", .english, after: false) == "로 ")
    }

    @Test func shortKoreanWordsInEnglishMode() throws {
        #expect(try fixed("sp", .english, after: true) == "네 ")
        #expect(try fixed("rm", .english, after: nil) == "그 ")
        #expect(try fixed("dl", .english, after: true) == "이 ")
        // Not inside an English sentence unless it is a particle, and never an English word.
        #expect(try fixed("sp", .english, after: false) == nil)
        #expect(try fixed("rk", .english, after: false) == "가 ")
        #expect(try fixed("of", .english, after: true) == nil)
    }

    @Test func afterADigit() throws {
        #expect(try fixed("17qnxj", .english, after: true) == "부터 ")
        #expect(try fixed("5rjs", .english, after: true) == "건 ")
        #expect(try fixed("5th", .english, after: true) == nil)
        #expect(try fixed("3pm", .english, after: true) == nil)
    }

    @Test func chatJamoStay() throws {
        #expect(try fixed("zzz", .korean, after: true) == nil)
        #expect(try fixed("gggg", .korean, after: nil) == nil)
    }

    @Test func capitalsInKoreanModeAreEnglish() throws {
        #expect(try fixed("DB", .korean, after: true) == "DB ")
        #expect(try fixed("VS", .korean, after: true) == "VS ")
    }

    @Test func codeAndAddressesInKoreanMode() throws {
        #expect(try fixed("next.js", .korean, after: true) == "next.js ")
        #expect(try fixed("python3", .korean, after: true) == "python3 ")
        #expect(try fixed("node_modules", .korean, after: true) == "node_modules ")
        #expect(try fixed("hello@example.com", .korean, after: true) == "hello@example.com ")
        #expect(try fixed("keyboard-itdark", .korean, after: true) == "keyboard-itda가 ")
        // Korean with a number stays.
        #expect(try fixed("3tl", .korean, after: true) == nil)
    }

    @Test func nameAndKoreanWordTypedTogether() throws {
        #expect(try fixed("claudezhemrk", .english, after: true) == "코드가 ")
        // 택배가 and 경로는 are Korean through and through.
        #expect(try fixed("xorqork", .english, after: nil) == "택배가 ")
        #expect(try fixed("rudfhsms", .english, after: nil) == "경로는 ")
    }

    @Test func jamoWithAVowelAreNeverMeant() throws {
        #expect(try fixed("ok", .korean, after: nil) == "ok ")
        #expect(try fixed("PR", .korean, after: nil) == "PR ")
    }

    @Test func koreanTyposStayKorean() throws {
        // From the person's typing log (2026-10-27): a typo in Korean is no English word.
        #expect(try fixed("atkgkqslek.", .korean, after: true) == nil)  // ㅁ사합니다.
        #expect(try fixed("swl", .korean, after: true) == nil)           // ㄴ지
    }

    @Test func programNamesAreFixedEnglish() throws {
        var decider = try #require(Self.decider)
        let taken = decider.fix(["Ghostty", "KakaoTalk", "rkfk", "obsidian"])
        // rkfk spells 가라: left out.
        #expect(taken == ["ghostty", "kakaotalk", "obsidian"])
        func fixed(_ word: String, _ screen: InputMode, after: Bool?) -> String? {
            decider.verdict(word: word, trailing: " ", screen: screen, previousWasKorean: after).plan?.insert
        }
        // Typed in Korean mode it comes back; in English mode it stays, even inside English.
        #expect(fixed("ghostty", .korean, after: true) == "ghostty ")
        #expect(fixed("kakaotalk", .english, after: true) == nil)
        // With a particle, even after English, and the particle stays Korean.
        #expect(fixed("ghosttyrk", .english, after: false) == "가 ")
        #expect(fixed("obsidiandp", .english, after: nil) == "에 ")
    }

    @Test func conversationalEndings() throws {
        #expect(try fixed("dhody", .english, after: nil) == "왜요 ")
    }

    @Test func unknownNameSplitsUnlessEnglishGoesOn() throws {
        // ghostty에서: no list knows ghostty; its English look is enough after Korean …
        #expect(try fixed("ghosttydptj", .english, after: true) == "에서 ")
        // … and at the start of a message …
        #expect(try fixed("ghosttydptj", .english, after: nil) == "에서 ")
        // … but not inside an English sentence, where only a listed name splits.
        #expect(try fixed("ghosttyrk", .english, after: false) == nil)
    }

    @Test func listedEnglishWordIsNotSplitOnLooksAlone() throws {
        #expect(try fixed("woodwork", .english, after: true) == nil)
        #expect(try fixed("clockwork", .english, after: nil) == nil)
    }

    @Test func particleAfterANameThatAlsoReadsAsKorean() throws {
        // slack도 typed in English mode shows 님차도 in the other reading, nothing broken.
        #expect(try fixed("slackeh", .english, after: true) == "도 ")
        #expect(try fixed("figmafmf", .english, after: true) == "를 ")
        // At the start of a message too.
        #expect(try fixed("slackeh", .english, after: nil) == "도 ")
        // 덱은 typed on purpose stays, though `epr` is listed English.
        #expect(try fixed("eprdms", .korean, after: true) == nil)
        // A whole that is a Korean word converts whole: goeh is 해도, not go도.
        #expect(try fixed("goeh", .english, after: true) == "해도 ")
    }

    @Test func shortCommandsInATerminal() throws {
        var decider = try #require(Self.decider)
        decider.learned = [:]
        func fixed(_ word: String, terminal: Bool) -> String? {
            decider.verdict(word: word, trailing: " ", screen: .korean, previousWasKorean: nil, inTerminal: terminal).plan?.insert
        }
        #expect(fixed("cd", terminal: true) == "cd ")
        #expect(fixed("ls", terminal: true) == "ls ")
        #expect(fixed("cd", terminal: false) == nil)
        // Chat jamo stay, in a terminal too.
        #expect(fixed("tr", terminal: true) == nil)
        #expect(fixed("dd", terminal: true) == nil)
    }

    @Test func learnedWordFollowsThePerson() throws {
        #expect(try fixed("figma", .english, learned: ["figma": .english]) == nil)
        #expect(try fixed("rk", .english, learned: ["rk": .korean]) == "가 ")
    }

    @Test func keysNoKoreanWordStartsWithShowEnglish() throws {
        let decider = try #require(Self.decider)
        // ㅇㄷ냐 (desi…), 챙ㄷ (code): no Korean word starts so, an English one does.
        #expect(decider.cannotBeThisLanguage(word: "desi", screen: .korean))
        #expect(decider.cannotBeThisLanguage(word: "code", screen: .korean))
        // Korean on its way and chat shorthand do not: 안녀, 확, ㅇㅋ, 있는.
        for keys in ["dkssu", "ghkr", "dz", "dlTsm", "rkskek"] {
            #expect(!decider.cannotBeThisLanguage(word: keys, screen: .korean), "\(keys)")
        }
    }

    @Test func noVowelIsNoEnglish() throws {
        // 넵, 는 typed in English mode: no English word is written without a vowel.
        #expect(try fixed("spq", .english, after: nil) == "넵 ")
        #expect(try fixed("sms", .english, after: false) == "는 ")
        // An acronym in capitals and listed words stay.
        #expect(try fixed("SMS", .english, after: false) == nil)
        #expect(try fixed("npm", .english, after: false) == nil)
    }

    @Test func moreKoreanTyposStayKorean() throws {
        // From the log again: a key alone, Shift held a moment long, a letter before a particle: typos, not English.
        #expect(DeciderTests.decider?.verdict(word: "c", trailing: " ", screen: .korean, previousWasKorean: nil,
                                              inTerminal: true).plan == nil)
        #expect(try fixed("RPthr", .korean, after: true) == nil)
        #expect(try fixed("rdmfh", .korean, after: true) == nil)
        #expect(try fixed("rwpfmf", .korean, after: true) == nil)
        #expect(try fixed("dltSms", .korean, after: true) == nil)
        #expect(try fixed("rthe", .korean, after: nil) == nil)
        // A capital that starts a word is a name's: Dick (야차 on screen) is English.
        #expect(try fixed("Dick", .korean, after: true) == "Dick ")
        // QR in Korean mode is ㅃㄲ: an abbreviation all the same.
        #expect(try fixed("QR", .korean, after: true) == "QR ")
        // English with a particle still splits: PR를, keyboard-itda가.
        #expect(try fixed("PRfmf", .korean, after: true) == "PR를 ")
    }

    /// Real use, 2026-11-02 to 11-03: Korean with a slip or Shift held is left as typed, not
    /// made English (whole or in part); English for sure still is.
    @Test func koreanSlipsAreNotEnglish() throws {
        let decider = try #require(Self.decider)
        for (keys, shown) in [("dlRsms", "읶는"), ("dpTsms", "엤는"), ("Smrladmf", "느김을"), ("emflfRPDy", "드릴꼐요"),
                              ("ehlqselk", "됩ㄴ디ㅏ"), ("akseme", "만듣"), ("rudd", "경ㅇ"), ("egoks", "ㄷ해ㅏㄴ"),
                              ("t", "ㅅ"), ("DlTek", "있다")] {
            let verdict = decider.verdict(word: keys, trailing: " ", screen: .korean, previousWasKorean: true)
            #expect(verdict.plan == nil, "\(keys) (\(shown)) → \(verdict.plan?.insert ?? "")")
        }
        let digit = decider.verdict(word: "1audddlfkrh", trailing: " ", screen: .korean, previousWasKorean: true)
        #expect(digit.plan == nil)
        for (keys, meant) in [("apifmf", "api를 "), ("cpsrk", "cps가 "), ("pptfmf", "ppt를 "), ("PCdptj", "PC에서 "),
                              ("DNAdml", "DNA의 "), ("pretendard", "pretendard "), ("Wi-Fi", "Wi-Fi "), ("4mdlek", "4m이다 ")] {
            let verdict = decider.verdict(word: keys, trailing: " ", screen: .korean, previousWasKorean: true)
            let shown = TypingSession.reading(keys, .korean) + " "
            let result = verdict.plan.map { String(shown.dropLast($0.deleteCount)) + $0.insert } ?? shown
            #expect(result == meant, "\(keys) → \(result)")
        }
    }

    /// Real use, 2026-10 to 2026-12: Korean slips that were made English and typed again.
    @Test func koreanWithSeveralSlipsIsLeftAsTyped() throws {
        let decider = try #require(Self.decider)
        for (keys, meant) in [("dksgdmFrkdy", "않을까요, Shift a key early"), ("akFTmadms", "말씀은, Shift held long"),
                              ("whwkdslARptj", "조장님께서"), ("goTrnsdy", "했군요"),
                              ("gotdmf", "했을, not got을"), ("furgkehfhr", "입력하도록, not fur하도록"), ("smwdptj", "늦어서"),
                              ("rfmto", "그래서"), ("djtqskey", "없나요"), ("vysugs", "표현"), ("vlgfy", "필요"), ("ehlasue", "됩니다")] {
            let verdict = decider.verdict(word: keys, trailing: " ", screen: .korean, previousWasKorean: true)
            #expect(verdict.plan == nil, "\(keys) (\(meant)) → \(verdict.plan?.insert ?? "")")
        }
        // English that falls apart into jamo, a name on an English word, a listed head and a particle.
        for (keys, meant) in [("cluade", "cluade "), ("herdr", "herdr "), ("ghostty", "ghostty "), ("jsondmf", "json을 "),
                              ("npmfmf", "npm를 "), ("cpsfmf", "cps를 "), ("formdmf", "form을 "), ("slackeh", "slack도 "),
                              ("iPhone", "iPhone ")] {
            let verdict = decider.verdict(word: keys, trailing: " ", screen: .korean, previousWasKorean: true)
            let shown = TypingSession.reading(keys, .korean) + " "
            let result = verdict.plan.map { String(shown.dropLast($0.deleteCount)) + $0.insert } ?? shown
            #expect(result == meant, "\(keys) → \(result)")
        }
    }
}
