import Foundation
import KeyboardItdaEngine
import Testing

/// Decisions on the shipped language pack (LangPacks/ko-en). Accuracy over many words is
/// measured by `Tools/langpack eval`; these pin the cases the product is about.
@Suite("Decider on the ko-en pack")
struct DeciderTests {
    static let decider: Decider? = {
        // Tests/ → KeyboardItdaEngine/ → Packages/ → repository root.
        let root = String(#filePath).split(separator: "/").dropLast(4).joined(separator: "/")
        func read(_ name: String) -> String? {
            try? String(contentsOfFile: "/\(root)/LangPacks/ko-en/\(name)", encoding: .utf8)
        }
        guard let ko = read("ko.ngram"), let en = read("en.ngram"),
              let koWords = read("ko.words"), let enWords = read("en.words")
        else { return nil }
        return Decider(korean: KeyModel(parsing: ko), english: KeyModel(parsing: en),
                       koreanWords: Lexicon(parsing: koWords), englishWords: Lexicon(parsing: enWords))
    }()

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

    @Test(arguments: ["the", "quick", "brown", "keyboard", "work", "park", "dark", "york", "is", "rk", "dl"])
    func englishTypedOnPurposeStays(typed: String) throws {
        #expect(try fixed(typed, .english) == nil)
    }

    @Test(arguments: ["dkssud", "gksrmf", "zz", "gg", "dd", "rr"])
    func koreanTypedOnPurposeStays(typed: String) throws {
        // ㅋㅋ, ㅎㅎ, ㅇㅇ, ㄱㄱ are chat, not English typed by mistake.
        #expect(try fixed(typed, .korean, after: true) == nil)
    }

    @Test func particleAfterAnEnglishWord() throws {
        // Only the particle is retyped: delete `fmf `, type `를 `.
        #expect(try fixed("Pythonfmf", .english) == "를 ")
        #expect(try fixed("DNAdml", .english) == "의 ")
    }

    @Test func particleNeedsKoreanBefore() throws {
        #expect(try fixed("Yorkrk", .english, after: false) == nil)
    }

    @Test func unknownNameSplitsUnlessEnglishGoesOn() throws {
        // ghostty에서: no list knows ghostty; its English look is enough after Korean …
        #expect(try fixed("ghosttydptj", .english, after: true) == "에서 ")
        // … and at the start of a message …
        #expect(try fixed("ghosttydptj", .english, after: nil) == "에서 ")
        // … but not inside an English sentence.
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
        // At the start of a message too, but not after English.
        #expect(try fixed("slackeh", .english, after: nil) == "도 ")
        #expect(try fixed("slackeh", .english, after: false) == nil)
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
}
