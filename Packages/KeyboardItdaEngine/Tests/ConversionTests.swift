import KeyboardItdaEngine
import Testing

@Suite("Word buffer")
struct WordBufferTests {
    /// The cases Ghostty gets wrong: Backspace on a syllable of one jamo (it leaves the jamo).
    @Test func knowsWhenOnlyOneJamoIsBeingComposed() {
        func composingOne(_ keys: String) -> Bool {
            var buffer = WordBuffer()
            for key in keys {
                if key == "⌫" { buffer.backspace(korean: true) } else { buffer.type(key, korean: true) }
            }
            return buffer.composingOneJamo
        }
        #expect(composingOne("l"))        // ㅣ
        #expect(composingOne("rk⌫"))      // 가 → ㄱ
        #expect(composingOne("lo"))       // ㅣㅐ: ㅐ alone
        #expect(composingOne("dks⌫⌫"))    // 안 → 아 → ㅇ
        #expect(!composingOne("rk"))      // 가
        #expect(!composingOne("dks"))     // 안
        #expect(!composingOne("rk⌫⌫"))    // nothing left
    }

    @Test func targetsTheWordBeingTyped() {
        var buffer = WordBuffer()
        "dkssud".forEach { buffer.type($0) }
        #expect(buffer.target(now: 0, window: 3).map { ($0.word, $0.trailing) }! == ("dkssud", ""))
    }

    @Test func targetsTheEndedWordWithinTheWindow() {
        var buffer = WordBuffer()
        "dkssud".forEach { buffer.type($0) }
        buffer.boundary(" ", at: 10)
        #expect(buffer.target(now: 12, window: 3).map { ($0.word, $0.trailing) }! == ("dkssud", " "))
        #expect(buffer.target(now: 13.5, window: 3) == nil)
    }

    @Test func secondBoundaryLeavesNothing() {
        var buffer = WordBuffer()
        "dkssud".forEach { buffer.type($0) }
        buffer.boundary(" ", at: 0)
        buffer.boundary(" ", at: 0)
        #expect(buffer.target(now: 0, window: 3) == nil)
    }

    @Test func typingStartsANewWord() {
        var buffer = WordBuffer()
        "ab".forEach { buffer.type($0) }
        buffer.boundary(" ", at: 0)
        buffer.type("c")
        #expect(buffer.target(now: 0, window: 3).map { ($0.word, $0.trailing) }! == ("c", ""))
    }

    @Test func backspaceRemovesOneKeyThenForgets() {
        var buffer = WordBuffer()
        "abc".forEach { buffer.type($0) }
        buffer.backspace()
        #expect(buffer.current == "ab")
        buffer.boundary(" ", at: 0)
        buffer.backspace()
        #expect(buffer.target(now: 0, window: 3) == nil)
    }
}

@Suite("Manual conversion")
struct ManualConversionTests {
    private func plan(_ word: String, _ screen: InputMode, trailing: String = "") -> ReplacementPlan? {
        ManualConversion.plan(word: word, trailing: trailing, screen: screen)
    }

    @Test func englishScreenBecomesKorean() {
        #expect(plan("dkssud", .english) == ReplacementPlan(
            deleteCount: 6, expectedOnScreen: "dkssud", insert: "안녕", target: .korean))
    }

    @Test func koreanScreenBecomesEnglish() {
        #expect(plan("figma", .korean, trailing: " ") == ReplacementPlan(
            deleteCount: 3, expectedOnScreen: "랴흠 ", insert: "figma ", target: .english))
    }

    @Test func deletesCharactersNotKeys() {
        // Spec 6.2: `hello` in Korean mode is five keys but four characters.
        #expect(plan("hello", .korean)?.deleteCount == 4)
    }

    @Test func onlyTheParticleChangesAfterAnEnglishName() {
        #expect(plan("keyboard-itdark", .english, trailing: " ") == ReplacementPlan(
            deleteCount: 3, expectedOnScreen: "rk ", insert: "가 ", target: .korean))
    }

    @Test func englishNameTypedInKoreanModeKeepsItsParticle() {
        #expect(plan("APIfmf", .korean) == ReplacementPlan(
            deleteCount: 3, expectedOnScreen: "몌ㅑ를", insert: "API를", target: .korean))
    }

    @Test func wholeWordFlipsWhenItReadsAsKorean() {
        // 안녕가 is all whole syllables, so the whole word is Korean.
        #expect(plan("dkssudrk", .english)?.insert == "안녕가")
    }

    @Test func trailingFullStopIsKept() {
        #expect(plan("dkssud.", .english, trailing: " ") == ReplacementPlan(
            deleteCount: 8, expectedOnScreen: "dkssud. ", insert: "안녕. ", target: .korean))
    }

    @Test func onlyTheLastPieceFlips() {
        #expect(plan("abc-dkssud", .english)?.insert == "안녕")
    }

    @Test(arguments: ["figma2", "me@site", "a/b", "", "--"])
    func refusesWhatItMustNotTouch(word: String) {
        #expect(plan(word, .english) == nil)
        #expect(plan(word, .korean) == nil)
    }

    @Test func fixingAWordTeachesItsKeys() {
        let flip = plan("figma", .korean, trailing: " ")!
        #expect(ManualConversion.lesson(word: "figma", trailing: " ", plan: flip)! == ("figma", .english))
        let korean = plan("dkssud", .english)!
        #expect(ManualConversion.lesson(word: "dkssud", trailing: "", plan: korean)! == ("dkssud", .korean))
    }

    @Test func fixingAParticleTeachesTheName() {
        let split = plan("ghosttydptj", .english, trailing: " ")!
        #expect(split.insert == "에서 ")
        #expect(ManualConversion.lesson(word: "ghosttydptj", trailing: " ", plan: split)! == ("ghostty", .english))
        let korean = plan("APIfmf", .korean)!
        #expect(ManualConversion.lesson(word: "APIfmf", trailing: "", plan: korean)! == ("api", .english))
    }
}
