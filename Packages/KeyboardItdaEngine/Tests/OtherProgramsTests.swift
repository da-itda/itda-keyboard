import Testing
@testable import KeyboardItdaEngine

@Suite("Living with other programs")
struct OtherProgramsTests {
    @Test(arguments: [("안녕 hello", "a"), ("b", "a"), ("안", "a"), ("aa", "a"), ("ㅋ", "a"), ("\n", " ")] as [(String, Character)])
    func insertedTextIsNotTheKeyItRidesOn(text: String, key: Character) {
        #expect(PostedKey.carriesText(text, on: key))
    }

    @Test(arguments: [("a", "a"), ("A", "a"), ("ㅁ", "a"), ("ㄲ", "R"), ("ㄱ", "R"), ("ㅁ", "A"), (" ", " "), ("₩", "`"), (".", "."), ("", "a")] as [(String, Character)])
    func aPostedKeyIsStillAKey(text: String, key: Character) {
        #expect(!PostedKey.carriesText(text, on: key))
    }

    @Test func anAppThatDoesNotAnswerIsLeftAloneForAWhile() {
        var patience = Patience()
        patience.asked(7, answered: false, at: 0)
        #expect(patience.mayAsk(7, at: 0.1))  // once is no reason
        patience.asked(7, answered: false, at: 0.1)
        #expect(!patience.mayAsk(7, at: 0.5))
        #expect(patience.mayAsk(8, at: 0.5))  // others are asked as before
        #expect(patience.mayAsk(7, at: 1.2))
        patience.asked(7, answered: false, at: 1.2)
        #expect(!patience.mayAsk(7, at: 2.9))
        for i in 0..<20 { patience.asked(7, answered: false, at: 10 + Double(i)) }
        #expect(patience.mayAsk(7, at: 29 + 8.1))  // never given up for good
        patience.asked(7, answered: true, at: 40)
        #expect(patience.mayAsk(7, at: 40))
    }
}
