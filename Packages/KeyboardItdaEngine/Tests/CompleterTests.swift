import Testing
@testable import KeyboardItdaEngine

@Suite struct CompleterTests {
    let words = Lexicon(counts: ["있습니다": 900, "있습니까": 50, "있었다": 40, "감사합니다": 500,
                                 "감사": 300, "가능": 100, "하는데": 200])

    @Test func offersTheLikelyWordFromTheThirdKey() {
        let completer = Completer(words: words, minimumCount: 0)
        // 있 = dlT; 있스 = dlTtm.
        #expect(completer.complete("dl", after: nil) == nil)
        #expect(completer.complete("dlTtm", after: nil)?.word == "있습니다")
        #expect(completer.complete("dlTtm", after: nil)?.keys == "dlTtmqslek")
    }

    @Test func offersNothingWhenTheWordIsUnsureOrDone() {
        let completer = Completer(words: words, minimumCount: 0)
        // 감사 alone or 감사합니다: neither is likely enough.
        #expect(completer.complete("rkatk", after: nil) == nil)
        #expect(completer.complete("dlTtmqslek", after: nil) == nil)
        #expect(completer.complete("xyz", after: nil) == nil)
    }

    @Test func thePersonsOwnWordsWinOverTheLanguage() {
        var completer = Completer(words: words, minimumCount: 0)
        for _ in 0..<20 { completer.learn("있습니까", after: nil) }
        #expect(completer.complete("dlTtm", after: nil)?.word == "있습니까")
    }

    @Test func theWordBeforeLeansTheOffer() {
        var completer = Completer(words: words, minimumCount: 0)
        for _ in 0..<6 { completer.learn("감사합니다", after: "정말") }
        for _ in 0..<6 { completer.learn("감사", after: "오늘") }
        #expect(completer.complete("rkatk", after: "정말")?.word == "감사합니다")
        #expect(completer.complete("rkatk", after: "오늘") == nil)
    }

    @Test func onlyKoreanWordsAreLearned() {
        var completer = Completer(words: words, minimumCount: 0)
        completer.learn("hello", after: nil)
        completer.learn("가", after: nil)
        #expect(completer.personal.counts.isEmpty)
    }
}
